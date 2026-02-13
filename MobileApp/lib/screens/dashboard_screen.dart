import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fl_chart/fl_chart.dart';
import 'dart:async';

import '../services/mqtt_service.dart';
import '../services/notification_service.dart';
import '../widgets/temperature_chart.dart';
import 'login_screen.dart';
import 'link_device_screen.dart';
import 'settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  final NotificationService _notifications = NotificationService();
  bool _drinkReadyNotified = false;
  bool _hasBeenAboveTarget = false;

  double currentTemp = 0.0;
  double currentWeight = 0.0;
  double targetTemp = 65.0;
  double cupWeightPref = 300.0;
  bool isCupDetected = false;
  double? timeRemaining;
  double? predictionTargetTemp;
  List<FlSpot> temperatureData = [];
  int _dataPointIndex = 0;

  late AnimationController _pulseController;
  late AnimationController _rotateController;
  StreamSubscription? _readingsSub;
  StreamSubscription? _predictionsSub;
  Timer? _countdownTimer;
  Timer? _cupTimeoutTimer;

  @override
  void initState() {
    super.initState();
    _notifications.init();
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
    try { await _mqtt.connect(); } catch (_) {}

    try {
      final prefsResponse = await _mqtt.getPreferences(widget.userId);
      if (prefsResponse['success'] == true && mounted) {
        final prefs = prefsResponse['preferences'] as Map<String, dynamic>;
        setState(() {
          targetTemp = (prefs['target_temp'] as num?)?.toDouble() ?? targetTemp;
          cupWeightPref = (prefs['cup_weight'] as num?)?.toDouble() ?? cupWeightPref;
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
            temperatureData[i] = FlSpot(i.toDouble(), temperatureData[i].y);
          }
          _dataPointIndex = temperatureData.length;
        }
        if (!isCupDetected) {
          isCupDetected = true;
        }
        if (currentTemp > targetTemp) {
          _hasBeenAboveTarget = true;
        }
      });
      // Only notify once the drink has cooled from above target to at/below target
      if (_hasBeenAboveTarget && currentTemp <= targetTemp && currentTemp > 0 && !_drinkReadyNotified) {
        _drinkReadyNotified = true;
        _notifications.showDrinkReady();
        setState(() {
          temperatureData.clear();
          _dataPointIndex = 0;
        });
      }
      _cupTimeoutTimer?.cancel();
      _cupTimeoutTimer = Timer(const Duration(seconds: 60), () {
        if (!mounted) return;
        setState(() {
          isCupDetected = false;
          timeRemaining = null;
          predictionTargetTemp = null;
        });
        _drinkReadyNotified = false;
        _hasBeenAboveTarget = false;
        _stopCountdown();
      });
    });

    _predictionsSub = _mqtt.predictionsStream.listen((data) {
      if (!mounted) return;
      setState(() {
        timeRemaining = (data['time_remaining'] as num?)?.toDouble();
        predictionTargetTemp = (data['target_temp'] as num?)?.toDouble();
      });
      _startCountdown();
    });
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (timeRemaining != null && timeRemaining! > 0) {
        setState(() { timeRemaining = timeRemaining! - 1; });
      } else {
        _countdownTimer?.cancel();
      }
    });
  }

  void _stopCountdown() { _countdownTimer?.cancel(); }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _cupTimeoutTimer?.cancel();
    for (final serial in widget.deviceSerials) {
      _mqtt.unsubscribeFromDevice(serial);
    }
    _readingsSub?.cancel();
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
              hasData ? _getTempColor().withOpacity(0.12) : const Color(0xFFFFEED9),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildAppBar(),
              _buildCupIndicator(),
              const SizedBox(height: 12),
              // State-based content
              if (!isCupDetected)
                _buildNoCupState()
              else if (hasData && _hasBeenAboveTarget && currentTemp <= targetTemp && currentTemp > 0) ...[
                _buildReadyState(),
              ] else ...[
                _buildMonitoringState(hasData, minutes, seconds),
                if (temperatureData.length > 1)
                  Expanded(
                    flex: 5,
                    child: TemperatureChart(
                      temperatureData: temperatureData,
                      targetTemp: targetTemp,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(children: [
            RotationTransition(
              turns: _rotateController,
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)]),
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: const Color(0xFF66BB6A).withOpacity(0.3), blurRadius: 12, offset: const Offset(0, 4))],
                ),
                child: const Icon(Icons.local_cafe, color: Colors.white, size: 24),
              ),
            ),
            const SizedBox(width: 12),
            ShaderMask(
              shaderCallback: (bounds) => LinearGradient(colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)]).createShader(bounds),
              child: Text('MugsHot', style: GoogleFonts.poppins(fontSize: 26, fontWeight: FontWeight.w800, color: Colors.white)),
            ),
          ]),
          Row(children: [
            _iconButton(Icons.add_link_rounded, const Color(0xFF6B4423), 'Link another device', () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => LinkDeviceScreen(userId: widget.userId)));
            }),
            const SizedBox(width: 8),
            _iconButton(Icons.settings_rounded, const Color(0xFF6B4423), 'Settings', () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(
                userId: widget.userId, currentTargetTemp: targetTemp, currentCupWeight: cupWeightPref,
                isCupDetected: isCupDetected, currentSensorWeight: currentWeight,
                onSave: (temp, weight) { setState(() { targetTemp = temp; cupWeightPref = weight; }); },
              )));
            }),
            const SizedBox(width: 8),
            _iconButton(Icons.logout_rounded, const Color(0xFFEF5350), 'Logout', _logout),
          ]),
        ],
      ),
    );
  }

  Widget _iconButton(IconData icon, Color color, String tooltip, VoidCallback onPressed) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: IconButton(icon: Icon(icon, color: color, size: 24), tooltip: tooltip, onPressed: onPressed),
    );
  }

  Widget _buildCupIndicator() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isCupDetected
                ? [const Color(0xFF66BB6A), const Color(0xFF81C784)]
                : [const Color(0xFFBDBDBD), const Color(0xFF9E9E9E)],
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [BoxShadow(color: (isCupDetected ? const Color(0xFF66BB6A) : const Color(0xFFBDBDBD)).withOpacity(0.25), blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
          Icon(isCupDetected ? Icons.coffee_maker_rounded : Icons.coffee_maker_outlined, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Text(isCupDetected ? 'Cup Detected' : 'No Cup Detected', style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white)),
        ]),
      ),
    );
  }

  Widget _buildNoCupState() {
    return Expanded(
      child: Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.coffee_maker_outlined, size: 80, color: const Color(0xFFBDBDBD)),
          const SizedBox(height: 24),
          Text('Waiting to detect cup...', style: GoogleFonts.poppins(fontSize: 22, fontWeight: FontWeight.w600, color: const Color(0xFF6B4423).withOpacity(0.6))),
          const SizedBox(height: 12),
          Text('Place your cup on the coaster', style: GoogleFonts.poppins(fontSize: 15, color: const Color(0xFF6B4423).withOpacity(0.4))),
        ]),
      ),
    );
  }

  Widget _buildReadyState() {
    return Expanded(
      child: Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(
            width: 120, height: 120,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [const Color(0xFF2A9D8F), const Color(0xFF66BB6A)]),
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: const Color(0xFF2A9D8F).withOpacity(0.4), blurRadius: 30, spreadRadius: 5, offset: const Offset(0, 10))],
            ),
            child: const Icon(Icons.check_rounded, color: Colors.white, size: 70),
          ),
          const SizedBox(height: 32),
          ShaderMask(
            shaderCallback: (bounds) => LinearGradient(colors: [const Color(0xFF2A9D8F), const Color(0xFF66BB6A)]).createShader(bounds),
            child: Text('Your Drink\nis Ready!', textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 48, fontWeight: FontWeight.w900, color: Colors.white, height: 1.1)),
          ),
          const SizedBox(height: 16),
          Text('${currentTemp.toStringAsFixed(1)}\u00B0C', style: GoogleFonts.poppins(fontSize: 28, fontWeight: FontWeight.w700, color: const Color(0xFF2A9D8F))),
        ]),
      ),
    );
  }

  Widget _buildMonitoringState(bool hasData, int minutes, int seconds) {
    return Expanded(
      flex: 5,
      child: Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, child) {
              return Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [_getTempColor().withOpacity(0.15), _getTempColor().withOpacity(0.0)]),
                ),
                child: Transform.scale(
                  scale: 1.0 + (_pulseController.value * 0.03),
                  child: Text(
                    hasData ? '${currentTemp.toStringAsFixed(1)}\u00B0C' : 'Waiting...',
                    style: GoogleFonts.poppins(fontSize: hasData ? 76 : 36, fontWeight: FontWeight.w900, color: _getTempColor(), height: 1.0, letterSpacing: -2),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          if (timeRemaining != null && timeRemaining! > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 18),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [const Color(0xFF66BB6A), const Color(0xFF81C784)]),
                borderRadius: BorderRadius.circular(32),
                boxShadow: [BoxShadow(color: const Color(0xFF66BB6A).withOpacity(0.4), blurRadius: 20, offset: const Offset(0, 8))],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.timer_outlined, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 14),
                Text('Ready in $minutes:${seconds.toString().padLeft(2, '0')}', style: GoogleFonts.poppins(fontSize: 21, fontWeight: FontWeight.w700, color: Colors.white)),
              ]),
            ),
          if (!hasData)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text('Waiting for device data...', style: GoogleFonts.poppins(fontSize: 15, color: const Color(0xFF6B4423).withOpacity(0.6))),
            ),
        ]),
      ),
    );
  }
}
