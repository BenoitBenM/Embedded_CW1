import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

// ---------------------------------------------------------------------------
// MQTT Service — singleton managing broker connection & auth request/response
// Note: Passwords travel in plaintext over MQTT (no TLS on port 1883).
// For production, use TLS (port 8883).
// ---------------------------------------------------------------------------
class MqttService {
  static final MqttService _instance = MqttService._internal();
  factory MqttService() => _instance;
  MqttService._internal();

  static const String _brokerIp = '45.55.48.229';
  static const int _brokerPort = 1883;
  final _uuid = const Uuid();

  MqttServerClient? _client;
  bool _isConnected = false;

  // Stream controllers for live device data
  final _readingsController = StreamController<Map<String, dynamic>>.broadcast();
  final _cupDetectedController = StreamController<Map<String, dynamic>>.broadcast();
  final _predictionsController = StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get readingsStream => _readingsController.stream;
  Stream<Map<String, dynamic>> get cupDetectedStream => _cupDetectedController.stream;
  Stream<Map<String, dynamic>> get predictionsStream => _predictionsController.stream;

  // Pending auth response completers, keyed by request_id
  final Map<String, Completer<Map<String, dynamic>>> _pendingRequests = {};

  Future<void> connect() async {
    if (_isConnected && _client != null) return;

    final clientId = 'tempmate_${_uuid.v4().substring(0, 8)}';
    _client = MqttServerClient(_brokerIp, clientId)
      ..port = _brokerPort
      ..keepAlivePeriod = 60
      ..autoReconnect = true
      ..logging(on: false)
      ..onDisconnected = _onDisconnected
      ..onConnected = _onConnected;

    final connMessage = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .startClean();
    _client!.connectionMessage = connMessage;

    try {
      await _client!.connect();
    } catch (e) {
      _client?.disconnect();
      rethrow;
    }

    _client!.updates!.listen(_onMessage);
  }

  void _onConnected() {
    _isConnected = true;
  }

  void _onDisconnected() {
    _isConnected = false;
  }

  void _onMessage(List<MqttReceivedMessage<MqttMessage>> messages) {
    for (final msg in messages) {
      final topic = msg.topic;
      final publishMessage = msg.payload as MqttPublishMessage;
      final payload = MqttPublishPayload.bytesToStringAsString(
          publishMessage.payload.message);

      Map<String, dynamic> data;
      try {
        data = json.decode(payload) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }

      // Auth response
      if (topic.startsWith('mugshot/auth/response/')) {
        final requestId = topic.replaceFirst('mugshot/auth/response/', '');
        final completer = _pendingRequests.remove(requestId);
        if (completer != null && !completer.isCompleted) {
          completer.complete(data);
        }
        continue;
      }

      // Device readings
      final readingsMatch = RegExp(r'mugshot/([^/]+)/readings').firstMatch(topic);
      if (readingsMatch != null) {
        _readingsController.add(data);
        continue;
      }

      // Cup detection
      final cupMatch = RegExp(r'mugshot/([^/]+)/cup_detection').firstMatch(topic);
      if (cupMatch != null) {
        _cupDetectedController.add(data);
        continue;
      }

      // Predictions
      final predMatch = RegExp(r'mugshot/([^/]+)/predictions').firstMatch(topic);
      if (predMatch != null) {
        _predictionsController.add(data);
        continue;
      }
    }
  }

  /// Publish a JSON message and wait for a response on the auth response topic.
  Future<Map<String, dynamic>> _authRequest(
      String topic, Map<String, dynamic> payload) async {
    if (!_isConnected || _client == null) {
      await connect();
    }

    final requestId = _uuid.v4();
    payload['request_id'] = requestId;

    final responseTopic = 'mugshot/auth/response/$requestId';

    // Subscribe to response topic first
    _client!.subscribe(responseTopic, MqttQos.atLeastOnce);

    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[requestId] = completer;

    // Publish request
    final builder = MqttClientPayloadBuilder();
    builder.addString(json.encode(payload));
    _client!.publishMessage(topic, MqttQos.atLeastOnce, builder.payload!);

    // Wait for response with timeout
    try {
      final response = await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => {'success': false, 'message': 'Request timed out'},
      );
      return response;
    } finally {
      _pendingRequests.remove(requestId);
      _client!.unsubscribe(responseTopic);
    }
  }

  Future<Map<String, dynamic>> signup(String username, String password) {
    return _authRequest('mugshot/auth/signup', {
      'username': username,
      'password': password,
    });
  }

  Future<Map<String, dynamic>> login(String username, String password) {
    return _authRequest('mugshot/auth/login', {
      'username': username,
      'password': password,
    });
  }

  Future<Map<String, dynamic>> linkDevice(int userId, String deviceSerial) {
    return _authRequest('mugshot/auth/link_device', {
      'user_id': userId,
      'device_serial': deviceSerial,
    });
  }

  Future<Map<String, dynamic>> savePreferences(
      int userId, double targetTemp, double cupWeight, String tempUnit) {
    return _authRequest('mugshot/auth/save_preferences', {
      'user_id': userId,
      'target_temp': targetTemp,
      'cup_weight': cupWeight,
      'temp_unit': tempUnit,
    });
  }

  Future<Map<String, dynamic>> getPreferences(int userId) {
    return _authRequest('mugshot/auth/get_preferences', {
      'user_id': userId,
    });
  }

  void subscribeToDevice(String serial) {
    if (!_isConnected || _client == null) return;
    _client!.subscribe('mugshot/$serial/readings', MqttQos.atLeastOnce);
    _client!.subscribe('mugshot/$serial/cup_detection', MqttQos.atLeastOnce);
    _client!.subscribe('mugshot/$serial/predictions', MqttQos.atLeastOnce);
  }

  void unsubscribeFromDevice(String serial) {
    if (!_isConnected || _client == null) return;
    _client!.unsubscribe('mugshot/$serial/readings');
    _client!.unsubscribe('mugshot/$serial/cup_detection');
    _client!.unsubscribe('mugshot/$serial/predictions');
  }

  void disconnect() {
    _client?.disconnect();
    _isConnected = false;
  }

  void dispose() {
    _readingsController.close();
    _cupDetectedController.close();
    _predictionsController.close();
    disconnect();
  }
}

// ---------------------------------------------------------------------------
// App Entry
// ---------------------------------------------------------------------------
void main() {
  runApp(const TempMateApp());
}

class TempMateApp extends StatelessWidget {
  const TempMateApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TempMate',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primaryColor: const Color(0xFF66BB6A),
        scaffoldBackgroundColor: const Color(0xFFF1F8F4),
        colorScheme: ColorScheme.light(
          primary: const Color(0xFF66BB6A),
          secondary: const Color(0xFF81C784),
          surface: Colors.white,
          error: const Color(0xFFEF5350),
        ),
        textTheme: GoogleFonts.poppinsTextTheme(),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF66BB6A),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            elevation: 2,
          ),
        ),
        cardTheme: CardThemeData(
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          color: Colors.white,
        ),
      ),
      home: const SplashScreen(),
    );
  }
}

// ---------------------------------------------------------------------------
// Splash Screen — checks login state, routes accordingly
// ---------------------------------------------------------------------------
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeIn),
    );

    _scaleAnimation = Tween<double>(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
    );

    _controller.forward();
    _checkLoginState();
  }

  Future<void> _checkLoginState() async {
    await Future.delayed(const Duration(milliseconds: 2000));
    if (!mounted) return;

    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getInt('user_id');
    final serialsJson = prefs.getString('device_serials');

    if (userId != null) {
      // User is logged in — connect MQTT and navigate
      try {
        await MqttService().connect();
      } catch (_) {
        // Will retry on screen
      }

      if (!mounted) return;

      List<String> deviceSerials = [];
      if (serialsJson != null) {
        deviceSerials = (json.decode(serialsJson) as List)
            .map((e) => e.toString())
            .toList();
      }

      if (deviceSerials.isNotEmpty) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => DashboardScreen(
              userId: userId,
              deviceSerials: deviceSerials,
            ),
          ),
        );
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => LinkDeviceScreen(userId: userId),
          ),
        );
      }
    }
    // If not logged in, stay on splash — user taps "Get Started"
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFFFFFBF5),
              const Color(0xFFFFF4E6),
              const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: ScaleTransition(
                scale: _scaleAnimation,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 140,
                      height: 140,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            const Color(0xFF66BB6A),
                            const Color(0xFF81C784),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(35),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF66BB6A).withOpacity(0.5),
                            blurRadius: 30,
                            spreadRadius: 5,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.local_cafe,
                        size: 70,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 40),
                    ShaderMask(
                      shaderCallback: (bounds) => LinearGradient(
                        colors: [
                          const Color(0xFF66BB6A),
                          const Color(0xFF81C784),
                        ],
                      ).createShader(bounds),
                      child: Text(
                        'TempMate',
                        style: GoogleFonts.poppins(
                          fontSize: 56,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Your Perfect Sip, Every Time',
                      style: GoogleFonts.poppins(
                        fontSize: 17,
                        color: const Color(0xFF6B4423),
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 100),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF66BB6A).withOpacity(0.4),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pushReplacement(
                            context,
                            PageRouteBuilder(
                              pageBuilder:
                                  (context, animation, secondaryAnimation) =>
                                      const LoginScreen(),
                              transitionsBuilder: (context, animation,
                                  secondaryAnimation, child) {
                                return FadeTransition(
                                  opacity: animation,
                                  child: child,
                                );
                              },
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 56,
                            vertical: 22,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                          elevation: 0,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Get Started',
                              style: GoogleFonts.poppins(
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Icon(Icons.arrow_forward_rounded, size: 24),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Login Screen
// ---------------------------------------------------------------------------
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() => _errorMessage = 'Please enter username and password');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await MqttService().connect();
      final response = await MqttService().login(username, password);

      if (!mounted) return;

      if (response['success'] == true) {
        final userId = (response['user_id'] as num).toInt();
        final deviceSerials = (response['device_serials'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            [];

        // Persist login state
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('user_id', userId);
        await prefs.setString('username', username);
        await prefs.setString('device_serials', json.encode(deviceSerials));

        if (!mounted) return;

        if (deviceSerials.isNotEmpty) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => DashboardScreen(
                userId: userId,
                deviceSerials: deviceSerials,
              ),
            ),
          );
        } else {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => LinkDeviceScreen(userId: userId),
            ),
          );
        }
      } else {
        setState(
            () => _errorMessage = response['message'] ?? 'Login failed');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Connection error. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Logo
                  Container(
                    width: 100,
                    height: 100,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0xFF66BB6A),
                          const Color(0xFF81C784),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF66BB6A).withOpacity(0.4),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.local_cafe,
                      size: 50,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 28),
                  ShaderMask(
                    shaderCallback: (bounds) => LinearGradient(
                      colors: [
                        const Color(0xFF66BB6A),
                        const Color(0xFF81C784),
                      ],
                    ).createShader(bounds),
                    child: Text(
                      'Welcome Back',
                      style: GoogleFonts.poppins(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Sign in to your TempMate account',
                    style: GoogleFonts.poppins(
                      fontSize: 15,
                      color: const Color(0xFF6B4423),
                    ),
                  ),
                  const SizedBox(height: 40),

                  // Username field
                  Card(
                    elevation: 4,
                    shadowColor: Colors.black.withOpacity(0.08),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          TextField(
                            controller: _usernameController,
                            style: GoogleFonts.poppins(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Username',
                              labelStyle: GoogleFonts.poppins(),
                              prefixIcon: const Icon(Icons.person_outline,
                                  color: Color(0xFF66BB6A)),
                              filled: true,
                              fillColor: const Color(0xFFFFFBF5),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: BorderSide.none,
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(
                                  color: Color(0xFF66BB6A),
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _passwordController,
                            obscureText: true,
                            style: GoogleFonts.poppins(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              labelStyle: GoogleFonts.poppins(),
                              prefixIcon: const Icon(Icons.lock_outline,
                                  color: Color(0xFF66BB6A)),
                              filled: true,
                              fillColor: const Color(0xFFFFFBF5),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: BorderSide.none,
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: const BorderSide(
                                  color: Color(0xFF66BB6A),
                                  width: 2.5,
                                ),
                              ),
                            ),
                            onSubmitted: (_) => _login(),
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (_errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF5350).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline,
                              color: Color(0xFFEF5350), size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: GoogleFonts.poppins(
                                fontSize: 13,
                                color: const Color(0xFFEF5350),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 28),

                  // Login button
                  Container(
                    width: double.infinity,
                    height: 58,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF66BB6A).withOpacity(0.4),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: ElevatedButton(
                      onPressed: _isLoading ? null : _login,
                      style: ElevatedButton.styleFrom(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2.5,
                              ),
                            )
                          : Text(
                              'Sign In',
                              style: GoogleFonts.poppins(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Sign up link
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        "Don't have an account? ",
                        style: GoogleFonts.poppins(
                          fontSize: 14,
                          color: const Color(0xFF6B4423),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const SignUpScreen(),
                            ),
                          );
                        },
                        child: Text(
                          'Create Account',
                          style: GoogleFonts.poppins(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF66BB6A),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sign Up Screen
// ---------------------------------------------------------------------------
class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key});

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _signUp() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() => _errorMessage = 'Please fill in all fields');
      return;
    }
    if (password != confirmPassword) {
      setState(() => _errorMessage = 'Passwords do not match');
      return;
    }
    if (password.length < 6) {
      setState(() => _errorMessage = 'Password must be at least 6 characters');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await MqttService().connect();
      final response = await MqttService().signup(username, password);

      if (!mounted) return;

      if (response['success'] == true) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white),
                const SizedBox(width: 12),
                Text(
                  'Account created! Please sign in.',
                  style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF2A9D8F),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            margin: const EdgeInsets.all(20),
          ),
        );
      } else {
        setState(
            () => _errorMessage = response['message'] ?? 'Sign up failed');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Connection error. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Back button
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: IconButton(
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Color(0xFF6B4423),
                        ),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                    const SizedBox(width: 16),
                    ShaderMask(
                      shaderCallback: (bounds) => LinearGradient(
                        colors: [
                          const Color(0xFF66BB6A),
                          const Color(0xFF81C784),
                        ],
                      ).createShader(bounds),
                      child: Text(
                        'Create Account',
                        style: GoogleFonts.poppins(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Card(
                        elevation: 4,
                        shadowColor: Colors.black.withOpacity(0.08),
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: [
                              TextField(
                                controller: _usernameController,
                                style: GoogleFonts.poppins(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Username',
                                  labelStyle: GoogleFonts.poppins(),
                                  prefixIcon: const Icon(
                                      Icons.person_outline,
                                      color: Color(0xFF66BB6A)),
                                  filled: true,
                                  fillColor: const Color(0xFFFFFBF5),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF66BB6A),
                                      width: 2.5,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              TextField(
                                controller: _passwordController,
                                obscureText: true,
                                style: GoogleFonts.poppins(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Password',
                                  labelStyle: GoogleFonts.poppins(),
                                  prefixIcon: const Icon(Icons.lock_outline,
                                      color: Color(0xFF66BB6A)),
                                  filled: true,
                                  fillColor: const Color(0xFFFFFBF5),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF66BB6A),
                                      width: 2.5,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              TextField(
                                controller: _confirmPasswordController,
                                obscureText: true,
                                style: GoogleFonts.poppins(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Confirm Password',
                                  labelStyle: GoogleFonts.poppins(),
                                  prefixIcon: const Icon(
                                      Icons.lock_outline,
                                      color: Color(0xFF66BB6A)),
                                  filled: true,
                                  fillColor: const Color(0xFFFFFBF5),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF66BB6A),
                                      width: 2.5,
                                    ),
                                  ),
                                ),
                                onSubmitted: (_) => _signUp(),
                              ),
                            ],
                          ),
                        ),
                      ),

                      if (_errorMessage != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF5350).withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline,
                                  color: Color(0xFFEF5350), size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: GoogleFonts.poppins(
                                    fontSize: 13,
                                    color: const Color(0xFFEF5350),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 28),

                      Container(
                        width: double.infinity,
                        height: 58,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  const Color(0xFF66BB6A).withOpacity(0.4),
                              blurRadius: 20,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: ElevatedButton(
                          onPressed: _isLoading ? null : _signUp,
                          style: ElevatedButton.styleFrom(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30),
                            ),
                          ),
                          child: _isLoading
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : Text(
                                  'Create Account',
                                  style: GoogleFonts.poppins(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Link Device Screen
// ---------------------------------------------------------------------------
class LinkDeviceScreen extends StatefulWidget {
  final int userId;

  const LinkDeviceScreen({super.key, required this.userId});

  @override
  State<LinkDeviceScreen> createState() => _LinkDeviceScreenState();
}

class _LinkDeviceScreenState extends State<LinkDeviceScreen> {
  final _serialController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _serialController.dispose();
    super.dispose();
  }

  Future<void> _linkDevice() async {
    final serial = _serialController.text.trim();
    if (serial.isEmpty) {
      setState(() => _errorMessage = 'Please enter the device serial number');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await MqttService().connect();
      final response =
          await MqttService().linkDevice(widget.userId, serial);

      if (!mounted) return;

      if (response['success'] == true) {
        final deviceSerial = response['device_serial'] as String;
        final deviceSerials = [deviceSerial];

        // Update persisted device list
        final prefs = await SharedPreferences.getInstance();
        final existingJson = prefs.getString('device_serials');
        if (existingJson != null) {
          final existing = (json.decode(existingJson) as List)
              .map((e) => e.toString())
              .toList();
          if (!existing.contains(deviceSerial)) existing.add(deviceSerial);
          deviceSerials.clear();
          deviceSerials.addAll(existing);
        }
        await prefs.setString('device_serials', json.encode(deviceSerials));

        if (!mounted) return;

        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => DashboardScreen(
              userId: widget.userId,
              deviceSerials: deviceSerials,
            ),
          ),
        );
      } else {
        setState(() =>
            _errorMessage = response['message'] ?? 'Failed to link device');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Connection error. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Device icon
                  Container(
                    width: 100,
                    height: 100,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0xFF66BB6A),
                          const Color(0xFF81C784),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF66BB6A).withOpacity(0.4),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.devices_rounded,
                      size: 50,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 28),
                  ShaderMask(
                    shaderCallback: (bounds) => LinearGradient(
                      colors: [
                        const Color(0xFF66BB6A),
                        const Color(0xFF81C784),
                      ],
                    ).createShader(bounds),
                    child: Text(
                      'Link Your Device',
                      style: GoogleFonts.poppins(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Enter the serial number printed on your TempMate device',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(
                      fontSize: 15,
                      color: const Color(0xFF6B4423),
                    ),
                  ),
                  const SizedBox(height: 40),

                  Card(
                    elevation: 4,
                    shadowColor: Colors.black.withOpacity(0.08),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: TextField(
                        controller: _serialController,
                        style: GoogleFonts.poppins(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Device Serial Number',
                          labelStyle: GoogleFonts.poppins(),
                          prefixIcon: const Icon(Icons.qr_code_rounded,
                              color: Color(0xFF66BB6A)),
                          filled: true,
                          fillColor: const Color(0xFFFFFBF5),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: const BorderSide(
                              color: Color(0xFF66BB6A),
                              width: 2.5,
                            ),
                          ),
                        ),
                        onSubmitted: (_) => _linkDevice(),
                      ),
                    ),
                  ),

                  if (_errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF5350).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline,
                              color: Color(0xFFEF5350), size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: GoogleFonts.poppins(
                                fontSize: 13,
                                color: const Color(0xFFEF5350),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 28),

                  Container(
                    width: double.infinity,
                    height: 58,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF66BB6A).withOpacity(0.4),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: ElevatedButton(
                      onPressed: _isLoading ? null : _linkDevice,
                      style: ElevatedButton.styleFrom(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2.5,
                              ),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.link_rounded, size: 22),
                                const SizedBox(width: 10),
                                Text(
                                  'Link Device',
                                  style: GoogleFonts.poppins(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dashboard Screen — subscribes to MQTT device topics, shows live data
// ---------------------------------------------------------------------------
class DashboardScreen extends StatefulWidget {
  final int userId;
  final List<String> deviceSerials;

  const DashboardScreen({
    super.key,
    required this.userId,
    required this.deviceSerials,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with TickerProviderStateMixin {
  final MqttService _mqtt = MqttService();

  double currentTemp = 0.0;
  double currentWeight = 0.0;
  double targetTemp = 65.0;
  bool isCupDetected = false;
  double? timeRemaining;
  double? predictionTargetTemp;
  List<FlSpot> temperatureData = [];
  int _dataPointIndex = 0;

  late AnimationController _pulseController;
  late AnimationController _rotateController;
  StreamSubscription? _readingsSub;
  StreamSubscription? _cupSub;
  StreamSubscription? _predictionsSub;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 2000),
      vsync: this,
    )..repeat(reverse: true);

    _rotateController = AnimationController(
      duration: const Duration(seconds: 20),
      vsync: this,
    )..repeat();

    _connectAndSubscribe();
  }

  Future<void> _connectAndSubscribe() async {
    try {
      await _mqtt.connect();
    } catch (_) {}

    // Load saved preferences from DB
    try {
      final prefsResponse = await _mqtt.getPreferences(widget.userId);
      if (prefsResponse['success'] == true && mounted) {
        final prefs = prefsResponse['preferences'] as Map<String, dynamic>;
        setState(() {
          targetTemp = (prefs['target_temp'] as num?)?.toDouble() ?? targetTemp;
          // cup_weight is informational — shown in settings
        });
      }
    } catch (_) {}

    for (final serial in widget.deviceSerials) {
      _mqtt.subscribeToDevice(serial);
    }

    _readingsSub = _mqtt.readingsStream.listen((data) {
      if (!mounted) return;
      setState(() {
        currentTemp = (data['temperature'] as num?)?.toDouble() ?? currentTemp;
        currentWeight = (data['weight'] as num?)?.toDouble() ?? currentWeight;
        temperatureData.add(FlSpot(_dataPointIndex.toDouble(), currentTemp));
        _dataPointIndex++;
        if (temperatureData.length > 30) {
          temperatureData.removeAt(0);
          for (int i = 0; i < temperatureData.length; i++) {
            temperatureData[i] =
                FlSpot(i.toDouble(), temperatureData[i].y);
          }
          _dataPointIndex = temperatureData.length;
        }
      });
    });

    _cupSub = _mqtt.cupDetectedStream.listen((data) {
      if (!mounted) return;
      setState(() {
        isCupDetected = data['cup_detected'] == true;
      });
    });

    _predictionsSub = _mqtt.predictionsStream.listen((data) {
      if (!mounted) return;
      setState(() {
        timeRemaining = (data['time_remaining'] as num?)?.toDouble();
        predictionTargetTemp = (data['target_temp'] as num?)?.toDouble();
      });
    });
  }

  @override
  void dispose() {
    for (final serial in widget.deviceSerials) {
      _mqtt.unsubscribeFromDevice(serial);
    }
    _readingsSub?.cancel();
    _cupSub?.cancel();
    _predictionsSub?.cancel();
    _pulseController.dispose();
    _rotateController.dispose();
    super.dispose();
  }

  Future<void> _logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    _mqtt.disconnect();
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  Color _getTempColor() {
    if (currentTemp > 70) return const Color(0xFF66BB6A);
    if (currentTemp > 60) return const Color(0xFF81C784);
    if (currentTemp > 50) return const Color(0xFF4CAF50);
    if (currentTemp > 40) return const Color(0xFF2A9D8F);
    return const Color(0xFF00897B);
  }

  @override
  Widget build(BuildContext context) {
    final displayTimeRemaining = timeRemaining ?? 0;
    final minutes = (displayTimeRemaining / 60).floor();
    final seconds = (displayTimeRemaining % 60).round();
    final hasData = temperatureData.isNotEmpty;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              hasData
                  ? _getTempColor().withOpacity(0.12)
                  : const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // App Bar
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        RotationTransition(
                          turns: _rotateController,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  const Color(0xFF66BB6A),
                                  const Color(0xFF81C784),
                                ],
                              ),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF66BB6A)
                                      .withOpacity(0.3),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.local_cafe,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ShaderMask(
                          shaderCallback: (bounds) => LinearGradient(
                            colors: [
                              const Color(0xFF66BB6A),
                              const Color(0xFF81C784),
                            ],
                          ).createShader(bounds),
                          child: Text(
                            'TempMate',
                            style: GoogleFonts.poppins(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        // Link device button
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: IconButton(
                            icon: const Icon(
                              Icons.add_link_rounded,
                              color: Color(0xFF6B4423),
                              size: 24,
                            ),
                            tooltip: 'Link another device',
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => LinkDeviceScreen(
                                    userId: widget.userId,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Settings button
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: IconButton(
                            icon: const Icon(
                              Icons.settings_rounded,
                              color: Color(0xFF6B4423),
                              size: 26,
                            ),
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => SettingsScreen(
                                    userId: widget.userId,
                                    currentTargetTemp: targetTemp,
                                    currentCupWeight: currentWeight,
                                    onSave: (temp, weight) {
                                      setState(() {
                                        targetTemp = temp;
                                      });
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Logout button
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: IconButton(
                            icon: const Icon(
                              Icons.logout_rounded,
                              color: Color(0xFFEF5350),
                              size: 24,
                            ),
                            tooltip: 'Logout',
                            onPressed: _logout,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Cup Detection Indicator
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isCupDetected
                          ? [
                              const Color(0xFF66BB6A),
                              const Color(0xFF81C784),
                            ]
                          : [
                              const Color(0xFFBDBDBD),
                              const Color(0xFF9E9E9E),
                            ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: (isCupDetected
                                ? const Color(0xFF66BB6A)
                                : const Color(0xFFBDBDBD))
                            .withOpacity(0.25),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isCupDetected
                            ? Icons.coffee_maker_rounded
                            : Icons.coffee_maker_outlined,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isCupDetected ? 'Cup Detected' : 'No Cup Detected',
                        style: GoogleFonts.poppins(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Temperature + weight display
              Expanded(
                flex: 5,
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Live temperature
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          return Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  _getTempColor().withOpacity(0.15),
                                  _getTempColor().withOpacity(0.0),
                                ],
                              ),
                            ),
                            child: Transform.scale(
                              scale:
                                  1.0 + (_pulseController.value * 0.03),
                              child: Text(
                                hasData
                                    ? '${currentTemp.toStringAsFixed(1)}\u00B0C'
                                    : 'Waiting...',
                                style: GoogleFonts.poppins(
                                  fontSize: hasData ? 76 : 36,
                                  fontWeight: FontWeight.w900,
                                  color: _getTempColor(),
                                  height: 1.0,
                                  letterSpacing: -2,
                                ),
                              ),
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 16),

                      // Weight
                      if (hasData)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.06),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF4E6),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(
                                  Icons.scale_rounded,
                                  color: Color(0xFF6B4423),
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Weight: ${currentWeight.toStringAsFixed(0)}g',
                                style: GoogleFonts.poppins(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF6B4423),
                                ),
                              ),
                            ],
                          ),
                        ),

                      const SizedBox(height: 16),

                      // Prediction timer
                      if (timeRemaining != null && timeRemaining! > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 36,
                            vertical: 18,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                const Color(0xFF66BB6A),
                                const Color(0xFF81C784),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(32),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF66BB6A)
                                    .withOpacity(0.4),
                                blurRadius: 20,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.timer_outlined,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Text(
                                'Ready in $minutes:${seconds.toString().padLeft(2, '0')}',
                                style: GoogleFonts.poppins(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),

                      if (!hasData)
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Text(
                            'Waiting for device data...',
                            style: GoogleFonts.poppins(
                              fontSize: 15,
                              color: const Color(0xFF6B4423).withOpacity(0.6),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Temperature Graph
              if (temperatureData.length > 1)
                Expanded(
                  flex: 5,
                  child: Card(
                    margin: const EdgeInsets.all(20),
                    elevation: 8,
                    shadowColor: Colors.black.withOpacity(0.1),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      const Color(0xFF66BB6A),
                                      const Color(0xFF81C784),
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.show_chart_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Temperature Over Time',
                                style: GoogleFonts.poppins(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF6B4423),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          Expanded(
                            child: LineChart(
                              LineChartData(
                                gridData: FlGridData(
                                  show: true,
                                  drawVerticalLine: false,
                                  horizontalInterval: 10,
                                  getDrawingHorizontalLine: (value) {
                                    return FlLine(
                                      color:
                                          Colors.grey.withOpacity(0.15),
                                      strokeWidth: 1,
                                    );
                                  },
                                ),
                                titlesData: FlTitlesData(
                                  show: true,
                                  rightTitles: AxisTitles(
                                    sideTitles:
                                        SideTitles(showTitles: false),
                                  ),
                                  topTitles: AxisTitles(
                                    sideTitles:
                                        SideTitles(showTitles: false),
                                  ),
                                  bottomTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      reservedSize: 32,
                                      interval: 5,
                                      getTitlesWidget: (value, meta) {
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                              top: 8),
                                          child: Text(
                                            '${value.toInt()}',
                                            style: GoogleFonts.poppins(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: Colors.grey[600],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                  leftTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      interval: 20,
                                      reservedSize: 42,
                                      getTitlesWidget: (value, meta) {
                                        return Text(
                                          '${value.toInt()}\u00B0',
                                          style: GoogleFonts.poppins(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Colors.grey[600],
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                                borderData: FlBorderData(show: false),
                                minX: temperatureData.first.x,
                                maxX: temperatureData.last.x,
                                minY: _chartMinY(),
                                maxY: _chartMaxY(),
                                lineBarsData: [
                                  LineChartBarData(
                                    spots: temperatureData,
                                    isCurved: true,
                                    gradient: LinearGradient(
                                      colors: [
                                        const Color(0xFFE76F51),
                                        const Color(0xFF81C784),
                                        const Color(0xFF2A9D8F),
                                      ],
                                    ),
                                    barWidth: 5,
                                    isStrokeCapRound: true,
                                    dotData: FlDotData(
                                      show: true,
                                      getDotPainter: (spot, percent,
                                          barData, index) {
                                        return FlDotCirclePainter(
                                          radius: 4,
                                          color: Colors.white,
                                          strokeWidth: 3,
                                          strokeColor:
                                              const Color(0xFF66BB6A),
                                        );
                                      },
                                    ),
                                    belowBarData: BarAreaData(
                                      show: true,
                                      gradient: LinearGradient(
                                        colors: [
                                          const Color(0xFFE76F51)
                                              .withOpacity(0.25),
                                          const Color(0xFF81C784)
                                              .withOpacity(0.15),
                                          const Color(0xFF2A9D8F)
                                              .withOpacity(0.05),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                                extraLinesData: ExtraLinesData(
                                  horizontalLines: [
                                    HorizontalLine(
                                      y: targetTemp,
                                      color: const Color(0xFF2A9D8F),
                                      strokeWidth: 3,
                                      dashArray: [8, 4],
                                      label: HorizontalLineLabel(
                                        show: true,
                                        alignment: Alignment.topRight,
                                        padding: const EdgeInsets.only(
                                            right: 8, bottom: 4),
                                        style: GoogleFonts.poppins(
                                          fontSize: 13,
                                          color:
                                              const Color(0xFF2A9D8F),
                                          fontWeight: FontWeight.w700,
                                        ),
                                        labelResolver: (line) =>
                                            'Target',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  double _chartMinY() {
    if (temperatureData.isEmpty) return 0;
    final minTemp =
        temperatureData.map((s) => s.y).reduce((a, b) => a < b ? a : b);
    return (minTemp - 10).clamp(0, double.infinity);
  }

  double _chartMaxY() {
    if (temperatureData.isEmpty) return 100;
    final maxTemp =
        temperatureData.map((s) => s.y).reduce((a, b) => a > b ? a : b);
    return maxTemp + 10;
  }
}

// ---------------------------------------------------------------------------
// Original Observation Screen (kept untouched for reference/demo)
// ---------------------------------------------------------------------------
class ObservationScreen extends StatefulWidget {
  const ObservationScreen({super.key});

  @override
  State<ObservationScreen> createState() => _ObservationScreenState();
}

class _ObservationScreenState extends State<ObservationScreen>
    with TickerProviderStateMixin {
  // Mock data for now
  double currentTemp = 72.5;
  double currentWeight = 350.0;
  double targetTemp = 65.0;
  List<FlSpot> temperatureData = [];
  Timer? _dataTimer;
  late AnimationController _pulseController;
  late AnimationController _rotateController;

  // Cup detection and monitoring states
  bool isCupDetected = true; // Mock: cup is detected
  bool isMonitoring = false;

  @override
  void initState() {
    super.initState();
    // Don't initialize data or start monitoring - wait for user to press start

    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 2000),
      vsync: this,
    )..repeat(reverse: true);

    _rotateController = AnimationController(
      duration: const Duration(seconds: 20),
      vsync: this,
    )..repeat();
  }

  void _initializeMockData() {
    // Start with high temperature and decrease over time
    for (int i = 0; i <= 10; i++) {
      final temp = 85 - (i * 1.5) + Random().nextDouble() * 2;
      temperatureData.add(FlSpot(i.toDouble(), temp));
    }
  }

  void _startDataSimulation() {
    _dataTimer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (mounted) {
        setState(() {
          // Decrease temperature naturally, with a floor at room temp
          currentTemp = currentTemp - 0.5 - Random().nextDouble();
          if (currentTemp < 20) currentTemp = 20; // Room temperature floor

          if (temperatureData.isNotEmpty) {
            final lastX = temperatureData.last.x;
            temperatureData.add(FlSpot(lastX + 1, currentTemp));

            if (temperatureData.length > 20) {
              temperatureData.removeAt(0);
              for (int i = 0; i < temperatureData.length; i++) {
                temperatureData[i] = FlSpot(i.toDouble(), temperatureData[i].y);
              }
            }
          }
        });
      }
    });
  }

  void _startMonitoring() {
    setState(() {
      isMonitoring = true;
      temperatureData.clear(); // Clear any old data
      currentTemp = 85.0; // Reset to initial hot temperature
      // Start with just the first data point
      temperatureData.add(FlSpot(0, currentTemp));
    });
    _startDataSimulation();
  }

  void _resetMonitoring() {
    _dataTimer?.cancel();
    setState(() {
      isMonitoring = false;
      temperatureData.clear();
      currentTemp = 72.5; // Reset to initial temperature
    });
  }

  @override
  void dispose() {
    _dataTimer?.cancel();
    _pulseController.dispose();
    _rotateController.dispose();
    super.dispose();
  }

  Color _getTempColor() {
    if (currentTemp > 70) return const Color(0xFF66BB6A); // Hot - green
    if (currentTemp > 60) return const Color(0xFF81C784); // Warm - light green
    if (currentTemp > 50) return const Color(0xFF4CAF50); // Mild - medium green
    if (currentTemp > 40) return const Color(0xFF2A9D8F); // Cool - teal
    return const Color(0xFF00897B); // Cold - dark teal
  }

  int _getTimeRemaining() {
    if (currentTemp <= targetTemp) return 0;
    final tempDiff = currentTemp - targetTemp;
    return (tempDiff / 0.5 * 3).round();
  }

  @override
  Widget build(BuildContext context) {
    final timeRemaining = _getTimeRemaining();
    final minutes = timeRemaining ~/ 60;
    final seconds = timeRemaining % 60;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              _getTempColor().withOpacity(0.12),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Enhanced App Bar
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        RotationTransition(
                          turns: _rotateController,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  const Color(0xFF66BB6A),
                                  const Color(0xFF81C784),
                                ],
                              ),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF66BB6A).withOpacity(0.3),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.local_cafe,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ShaderMask(
                          shaderCallback: (bounds) => LinearGradient(
                            colors: [
                              const Color(0xFF66BB6A),
                              const Color(0xFF81C784),
                            ],
                          ).createShader(bounds),
                          child: Text(
                            'TempMate',
                            style: GoogleFonts.poppins(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Cup Detection Indicator (Compact)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isCupDetected
                          ? [
                              const Color(0xFF66BB6A),
                              const Color(0xFF81C784),
                            ]
                          : [
                              const Color(0xFFBDBDBD),
                              const Color(0xFF9E9E9E),
                            ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: (isCupDetected
                                ? const Color(0xFF66BB6A)
                                : const Color(0xFFBDBDBD))
                            .withOpacity(0.25),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isCupDetected
                            ? Icons.coffee_maker_rounded
                            : Icons.coffee_maker_outlined,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isCupDetected ? 'Cup Detected \u2713' : 'No Cup Detected',
                        style: GoogleFonts.poppins(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Temperature Display Section
              Expanded(
                flex: 5,
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Large Temperature Display with enhanced glow
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          return Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  _getTempColor().withOpacity(0.15),
                                  _getTempColor().withOpacity(0.0),
                                ],
                              ),
                            ),
                            child: Transform.scale(
                              scale: 1.0 + (_pulseController.value * 0.03),
                              child: Text(
                                '${currentTemp.toStringAsFixed(1)}\u00B0C',
                                style: GoogleFonts.poppins(
                                  fontSize: 76,
                                  fontWeight: FontWeight.w900,
                                  color: _getTempColor(),
                                  height: 1.0,
                                  letterSpacing: -2,
                                ),
                              ),
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 24),

                      // Weight Display with modern design
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.06),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF4E6),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.scale_rounded,
                                color: Color(0xFF6B4423),
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'Weight: ${currentWeight.toStringAsFixed(0)}g',
                              style: GoogleFonts.poppins(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF6B4423),
                              ),
                            ),
                          ],
                        ),
                      ),

                      SizedBox(height: isMonitoring && currentTemp <= targetTemp ? 8 : 24),

                      // Start Button (only show if cup detected and not monitoring)
                      if (isCupDetected && !isMonitoring)
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(30),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF66BB6A).withOpacity(0.4),
                                blurRadius: 20,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: ElevatedButton(
                            onPressed: _startMonitoring,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 48,
                                vertical: 20,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(30),
                              ),
                              elevation: 0,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.play_arrow_rounded, size: 28),
                                const SizedBox(width: 12),
                                Text(
                                  'Start Monitoring',
                                  style: GoogleFonts.poppins(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                      SizedBox(height: isMonitoring ? 12 : 24),

                      // Enhanced Countdown Timer
                      if (isMonitoring && timeRemaining > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 36,
                            vertical: 18,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                const Color(0xFF66BB6A),
                                const Color(0xFF81C784),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(32),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF66BB6A).withOpacity(0.4),
                                blurRadius: 20,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.timer_outlined,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Text(
                                'Ready in $minutes:${seconds.toString().padLeft(2, '0')}',
                                style: GoogleFonts.poppins(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (isMonitoring)
                        GestureDetector(
                          onTap: _resetMonitoring,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 32,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  const Color(0xFF2A9D8F),
                                  const Color(0xFF43A047),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(32),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF2A9D8F).withOpacity(0.4),
                                  blurRadius: 20,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.2),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.check_circle_rounded,
                                        color: Colors.white,
                                        size: 22,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      'Perfect Temperature!',
                                      style: GoogleFonts.poppins(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.refresh_rounded,
                                      color: Colors.white.withOpacity(0.9),
                                      size: 14,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Tap to start new session',
                                      style: GoogleFonts.poppins(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white.withOpacity(0.9),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Enhanced Temperature Graph Section (only show when monitoring)
              if (isMonitoring)
                Expanded(
                  flex: 5,
                  child: Card(
                    margin: const EdgeInsets.all(20),
                    elevation: 8,
                    shadowColor: Colors.black.withOpacity(0.1),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      const Color(0xFF66BB6A),
                                      const Color(0xFF81C784),
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.show_chart_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Temperature Over Time',
                                style: GoogleFonts.poppins(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF6B4423),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          Expanded(
                            child: LineChart(
                            LineChartData(
                              gridData: FlGridData(
                                show: true,
                                drawVerticalLine: false,
                                horizontalInterval: 10,
                                getDrawingHorizontalLine: (value) {
                                  return FlLine(
                                    color: Colors.grey.withOpacity(0.15),
                                    strokeWidth: 1,
                                  );
                                },
                              ),
                              titlesData: FlTitlesData(
                                show: true,
                                rightTitles: AxisTitles(
                                  sideTitles: SideTitles(showTitles: false),
                                ),
                                topTitles: AxisTitles(
                                  sideTitles: SideTitles(showTitles: false),
                                ),
                                bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    reservedSize: 32,
                                    interval: 5,
                                    getTitlesWidget: (value, meta) {
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Text(
                                          '${value.toInt()}m',
                                          style: GoogleFonts.poppins(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Colors.grey[600],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                leftTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    interval: 20,
                                    reservedSize: 42,
                                    getTitlesWidget: (value, meta) {
                                      return Text(
                                        '${value.toInt()}\u00B0',
                                        style: GoogleFonts.poppins(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.grey[600],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              borderData: FlBorderData(show: false),
                              minX: 0,
                              maxX: temperatureData.isNotEmpty
                                  ? max(10, temperatureData.last.x)
                                  : 10,
                              minY: 40,
                              maxY: 100,
                              lineBarsData: [
                                LineChartBarData(
                                  spots: temperatureData,
                                  isCurved: true,
                                  gradient: LinearGradient(
                                    colors: [
                                      const Color(0xFFE76F51),
                                      const Color(0xFF81C784),
                                      const Color(0xFF2A9D8F),
                                    ],
                                  ),
                                  barWidth: 5,
                                  isStrokeCapRound: true,
                                  dotData: FlDotData(
                                    show: true,
                                    getDotPainter: (spot, percent, barData, index) {
                                      return FlDotCirclePainter(
                                        radius: 4,
                                        color: Colors.white,
                                        strokeWidth: 3,
                                        strokeColor: const Color(0xFF66BB6A),
                                      );
                                    },
                                  ),
                                  belowBarData: BarAreaData(
                                    show: true,
                                    gradient: LinearGradient(
                                      colors: [
                                        const Color(0xFFE76F51).withOpacity(0.25),
                                        const Color(0xFF81C784).withOpacity(0.15),
                                        const Color(0xFF2A9D8F).withOpacity(0.05),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                              extraLinesData: ExtraLinesData(
                                horizontalLines: [
                                  HorizontalLine(
                                    y: targetTemp,
                                    color: const Color(0xFF2A9D8F),
                                    strokeWidth: 3,
                                    dashArray: [8, 4],
                                    label: HorizontalLineLabel(
                                      show: true,
                                      alignment: Alignment.topRight,
                                      padding: const EdgeInsets.only(right: 8, bottom: 4),
                                      style: GoogleFonts.poppins(
                                        fontSize: 13,
                                        color: const Color(0xFF2A9D8F),
                                        fontWeight: FontWeight.w700,
                                      ),
                                      labelResolver: (line) => 'Target',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Settings Screen (matching the enhanced design)
// ---------------------------------------------------------------------------
class SettingsScreen extends StatefulWidget {
  final int userId;
  final double currentTargetTemp;
  final double currentCupWeight;
  final Function(double, double) onSave;

  const SettingsScreen({
    super.key,
    required this.userId,
    required this.currentTargetTemp,
    required this.currentCupWeight,
    required this.onSave,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late double targetTemp;
  late double cupWeight;
  final TextEditingController _weightController = TextEditingController();

  @override
  void initState() {
    super.initState();
    targetTemp = widget.currentTargetTemp;
    cupWeight = widget.currentCupWeight;
    _weightController.text = cupWeight.toStringAsFixed(0);
  }

  @override
  void dispose() {
    _weightController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFFFFBF5),
              const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // App Bar
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: IconButton(
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Color(0xFF6B4423),
                        ),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                    const SizedBox(width: 16),
                    ShaderMask(
                      shaderCallback: (bounds) => LinearGradient(
                        colors: [
                          const Color(0xFF66BB6A),
                          const Color(0xFF81C784),
                        ],
                      ).createShader(bounds),
                      child: Text(
                        'Settings',
                        style: GoogleFonts.poppins(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Target Temperature Section
                      Card(
                        elevation: 6,
                        shadowColor: Colors.black.withOpacity(0.1),
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          const Color(0xFF66BB6A),
                                          const Color(0xFF81C784),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.thermostat_rounded,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Text(
                                    'Target Temperature',
                                    style: GoogleFonts.poppins(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF6B4423),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 28),

                              // Quick Select Buttons
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildTempButton(
                                      'Cold',
                                      20,
                                      [const Color(0xFF264653), const Color(0xFF2A9D8F)],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: _buildTempButton(
                                      'Warm',
                                      50,
                                      [const Color(0xFFE9C46A), const Color(0xFF81C784)],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: _buildTempButton(
                                      'Hot',
                                      65,
                                      [const Color(0xFFE76F51), const Color(0xFF66BB6A)],
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 28),

                              // Slider
                              ShaderMask(
                                shaderCallback: (bounds) => LinearGradient(
                                  colors: [
                                    const Color(0xFF66BB6A),
                                    const Color(0xFF81C784),
                                  ],
                                ).createShader(bounds),
                                child: Text(
                                  '${targetTemp.toStringAsFixed(1)}\u00B0C',
                                  style: GoogleFonts.poppins(
                                    fontSize: 40,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 6,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 12,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 24,
                                  ),
                                ),
                                child: Slider(
                                  value: targetTemp,
                                  min: 20,
                                  max: 100,
                                  activeColor: const Color(0xFF66BB6A),
                                  inactiveColor: const Color(0xFF66BB6A).withOpacity(0.2),
                                  onChanged: (value) {
                                    setState(() {
                                      targetTemp = value;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 20),

                      // Cup Weight Section
                      Card(
                        elevation: 6,
                        shadowColor: Colors.black.withOpacity(0.1),
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          const Color(0xFF66BB6A),
                                          const Color(0xFF81C784),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.scale_rounded,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Text(
                                    'Cup Weight',
                                    style: GoogleFonts.poppins(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF6B4423),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              TextField(
                                controller: _weightController,
                                keyboardType: TextInputType.number,
                                style: GoogleFonts.poppins(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Weight (grams)',
                                  labelStyle: GoogleFonts.poppins(),
                                  suffixText: 'g',
                                  filled: true,
                                  fillColor: const Color(0xFFFFFBF5),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF66BB6A),
                                      width: 2.5,
                                    ),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 18,
                                  ),
                                ),
                                onChanged: (value) {
                                  final weight = double.tryParse(value);
                                  if (weight != null) {
                                    cupWeight = weight;
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 40),

                      // Save Button with enhanced design
                      Container(
                        width: double.infinity,
                        height: 60,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF66BB6A).withOpacity(0.4),
                              blurRadius: 20,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: ElevatedButton(
                          onPressed: () async {
                            widget.onSave(targetTemp, cupWeight);
                            Navigator.pop(context);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Row(
                                  children: [
                                    const Icon(Icons.check_circle, color: Colors.white),
                                    const SizedBox(width: 12),
                                    Text(
                                      'Settings saved successfully!',
                                      style: GoogleFonts.poppins(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                backgroundColor: const Color(0xFF2A9D8F),
                                behavior: SnackBarBehavior.floating,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                margin: const EdgeInsets.all(20),
                              ),
                            );
                            // Persist to database via MQTT
                            try {
                              await MqttService().savePreferences(
                                widget.userId, targetTemp, cupWeight, 'C',
                              );
                            } catch (_) {}
                          },
                          style: ElevatedButton.styleFrom(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30),
                            ),
                          ),
                          child: Text(
                            'Save Settings',
                            style: GoogleFonts.poppins(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTempButton(String label, double temp, List<Color> gradientColors) {
    final isSelected = (targetTemp - temp).abs() < 1.0;
    return GestureDetector(
      onTap: () {
        setState(() {
          targetTemp = temp;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradientColors),
          borderRadius: BorderRadius.circular(16),
          border: isSelected
              ? Border.all(color: Colors.white, width: 3.5)
              : null,
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: gradientColors[0].withOpacity(0.5),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : [],
        ),
        child: Column(
          children: [
            Text(
              label,
              style: GoogleFonts.poppins(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${temp.toInt()}\u00B0C',
              style: GoogleFonts.poppins(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Colors.white.withOpacity(0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
