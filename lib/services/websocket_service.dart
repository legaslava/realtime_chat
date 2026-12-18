import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/chat_user.dart';

/// Абстракція транспорту: дозволяє підміняти WebSocket у тестах.
abstract class ChatTransport {
  Stream<Map<String, dynamic>> get messages;
  Stream<ConnectionStatus> get status;
  ConnectionStatus get currentStatus;
  int get reconnectAttempt;

  void connect(Uri uri);
  void reconnectNow();
  void disconnect();

  /// Повертає false, якщо повідомлення не вдалося відправити (немає зʼєднання).
  bool send(Map<String, dynamic> data);

  void dispose();
}

/// WebSocket-клієнт з автоматичним перепідключенням (exponential backoff),
/// heartbeat (ping/pong) і потоком статусу зʼєднання.
class WebSocketService implements ChatTransport {
  WebSocketService({
    WebSocketChannel Function(Uri uri)? channelFactory,
    this.heartbeatInterval = const Duration(seconds: 20),
    this.pongTimeout = const Duration(seconds: 10),
    this.maxBackoff = const Duration(seconds: 30),
  }) : _channelFactory = channelFactory ?? WebSocketChannel.connect;

  final WebSocketChannel Function(Uri uri) _channelFactory;
  final Duration heartbeatInterval;
  final Duration pongTimeout;
  final Duration maxBackoff;

  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _status = StreamController<ConnectionStatus>.broadcast();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  Timer? _pongTimer;

  Uri? _uri;
  bool _manualClose = false;
  int _generation = 0;
  int _attempt = 0;
  ConnectionStatus _current = ConnectionStatus.disconnected;

  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  @override
  Stream<ConnectionStatus> get status => _status.stream;

  @override
  ConnectionStatus get currentStatus => _current;

  @override
  int get reconnectAttempt => _attempt;

  void _setStatus(ConnectionStatus value) {
    if (_current == value) return;
    _current = value;
    if (!_status.isClosed) _status.add(value);
  }

  @override
  void connect(Uri uri) {
    _uri = uri;
    _manualClose = false;
    _attempt = 0;
    _open();
  }

  @override
  void reconnectNow() {
    if (_uri == null || _current == ConnectionStatus.connected) return;
    _manualClose = false;
    _reconnectTimer?.cancel();
    _open();
  }

  void _open() {
    _teardown();
    final uri = _uri;
    if (uri == null) return;

    final generation = ++_generation;
    _setStatus(
      _attempt == 0 ? ConnectionStatus.connecting : ConnectionStatus.reconnecting,
    );

    final WebSocketChannel channel;
    try {
      channel = _channelFactory(uri);
    } catch (_) {
      _handleDisconnect(generation);
      return;
    }
    _channel = channel;

    _subscription = channel.stream.listen(
      (dynamic raw) {
        if (generation != _generation) return;
        _onData(raw);
      },
      onError: (Object _) => _handleDisconnect(generation),
      onDone: () => _handleDisconnect(generation),
      cancelOnError: true,
    );

    channel.ready.then((_) {
      if (generation != _generation) return;
      _attempt = 0;
      _setStatus(ConnectionStatus.connected);
      _startHeartbeat(generation);
    }).catchError((Object _) {
      _handleDisconnect(generation);
    });
  }

  void _onData(dynamic raw) {
    // Будь-яке повідомлення від сервера доводить, що зʼєднання живе.
    _pongTimer?.cancel();
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded['type'] != 'pong') {
        _messages.add(decoded);
      }
    } catch (_) {
      // ігноруємо некоректний JSON
    }
  }

  void _startHeartbeat(int generation) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      if (generation != _generation) return;
      if (!send({'type': 'ping'})) return;
      _pongTimer?.cancel();
      _pongTimer = Timer(pongTimeout, () => _handleDisconnect(generation));
    });
  }

  void _handleDisconnect(int generation) {
    if (generation != _generation) return; // застаріле зʼєднання
    _teardown();
    if (_manualClose) {
      _setStatus(ConnectionStatus.disconnected);
      return;
    }
    _setStatus(ConnectionStatus.reconnecting);
    _scheduleReconnect();
  }

  /// Затримка перед спробою: 1, 2, 4, 8, 16 с … до [maxBackoff].
  Duration backoffFor(int attempt) {
    final seconds = math.min(maxBackoff.inSeconds, 1 << math.min(attempt, 10));
    return Duration(seconds: seconds);
  }

  void _scheduleReconnect() {
    if (_reconnectTimer?.isActive ?? false) return;
    final delay = backoffFor(_attempt);
    _attempt++;
    _reconnectTimer = Timer(delay, _open);
  }

  void _teardown() {
    _heartbeatTimer?.cancel();
    _pongTimer?.cancel();
    _subscription?.cancel();
    _subscription = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        channel.sink.close();
      } catch (_) {}
    }
  }

  @override
  bool send(Map<String, dynamic> data) {
    final channel = _channel;
    if (channel == null || _current != ConnectionStatus.connected) return false;
    try {
      channel.sink.add(jsonEncode(data));
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void disconnect() {
    _manualClose = true;
    _reconnectTimer?.cancel();
    _generation++;
    _teardown();
    _setStatus(ConnectionStatus.disconnected);
  }

  @override
  void dispose() {
    disconnect();
    _messages.close();
    _status.close();
  }
}
