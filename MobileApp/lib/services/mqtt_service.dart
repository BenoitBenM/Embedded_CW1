import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'dart:convert';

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
  final _predictionsController = StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get readingsStream => _readingsController.stream;
  Stream<Map<String, dynamic>> get predictionsStream => _predictionsController.stream;

  // Pending auth response completers, keyed by request_id
  final Map<String, Completer<Map<String, dynamic>>> _pendingRequests = {};

  Future<void> connect() async {
    if (_isConnected && _client != null) return;

    final clientId = 'mugshot_${_uuid.v4().substring(0, 8)}';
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

      // Cup detection topic (ignored — cup presence is derived from readings)
      final cupMatch = RegExp(r'mugshot/([^/]+)/cup_detection').firstMatch(topic);
      if (cupMatch != null) {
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
    _client!.subscribe('mugshot/$serial/predictions', MqttQos.atLeastOnce);
  }

  void unsubscribeFromDevice(String serial) {
    if (!_isConnected || _client == null) return;
    _client!.unsubscribe('mugshot/$serial/readings');
    _client!.unsubscribe('mugshot/$serial/predictions');
  }

  void disconnect() {
    _client?.disconnect();
    _isConnected = false;
  }

  void dispose() {
    _readingsController.close();
    _predictionsController.close();
    disconnect();
  }
}
