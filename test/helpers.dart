import 'dart:async';

import 'package:realtime_chat/models/chat_user.dart';
import 'package:realtime_chat/providers/chat_provider.dart';
import 'package:realtime_chat/services/chat_storage.dart';
import 'package:realtime_chat/services/websocket_service.dart';

/// Підроблений транспорт: тест сам емулює події сервера та зміну статусу.
class FakeTransport implements ChatTransport {
  final StreamController<Map<String, dynamic>> _messages = StreamController.broadcast();
  final StreamController<ConnectionStatus> _status = StreamController.broadcast();

  final List<Map<String, dynamic>> sent = [];
  ConnectionStatus _current = ConnectionStatus.disconnected;
  Uri? connectedTo;
  int reconnectCalls = 0;

  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  @override
  Stream<ConnectionStatus> get status => _status.stream;

  @override
  ConnectionStatus get currentStatus => _current;

  @override
  int get reconnectAttempt => 0;

  @override
  void connect(Uri uri) => connectedTo = uri;

  @override
  void reconnectNow() => reconnectCalls++;

  @override
  void disconnect() => emitStatus(ConnectionStatus.disconnected);

  @override
  bool send(Map<String, dynamic> data) {
    if (_current != ConnectionStatus.connected) return false;
    sent.add(data);
    return true;
  }

  @override
  void dispose() {
    _messages.close();
    _status.close();
  }

  void emitStatus(ConnectionStatus value) {
    _current = value;
    _status.add(value);
  }

  void emit(Map<String, dynamic> event) => _messages.add(event);

  Iterable<Map<String, dynamic>> sentOfType(String type) => sent.where((m) => m['type'] == type);
}

/// Дає streamʼам доставити події.
Future<void> flush() => Future<void>.delayed(Duration.zero);

class Harness {
  Harness(this.provider, this.transport, this.storage);

  final ChatProvider provider;
  final FakeTransport transport;
  final MemoryChatStorage storage;
  final List<ChatNotice> notices = [];

  /// Вхід (або restore), підключення та welcome з кімнатою general (я = id1, bob = u2).
  static Future<Harness> start({
    FakeTransport? transport,
    MemoryChatStorage? storage,
    bool welcome = true,
    bool restore = false,
  }) async {
    final t = transport ?? FakeTransport();
    final s = storage ?? MemoryChatStorage();
    var counter = 0;
    var clock = 1000;
    final provider = ChatProvider(
      transport: t,
      storage: s,
      idGenerator: () => 'id${++counter}',
      clock: () => clock += 10,
    );
    final harness = Harness(provider, t, s);
    provider.notices.listen(harness.notices.add);

    if (restore) {
      await provider.restore(); // відновлення сесії та історії зі сховища
    } else {
      await provider.login(username: 'me', serverUrl: 'ws://localhost:8080');
    }
    t.emitStatus(ConnectionStatus.connected);
    await flush();
    if (welcome) {
      t.emit(welcomeEvent());
      await flush();
    }
    return harness;
  }

  static Map<String, dynamic> welcomeEvent({String me = 'id1'}) => {
        'type': 'welcome',
        'userId': me,
        'rooms': [
          {
            'id': 'general',
            'name': 'general',
            'isPrivate': false,
            'ownerId': null,
            'members': [me, 'u2'],
            'createdAt': 0,
          },
          {
            'id': 'random',
            'name': 'random',
            'isPrivate': false,
            'ownerId': null,
            'members': ['u2'],
            'createdAt': 0,
          },
        ],
        'users': [
          {'userId': me, 'username': 'me', 'online': true, 'lastSeen': 0},
          {'userId': 'u2', 'username': 'bob', 'online': true, 'lastSeen': 0},
        ],
      };

  static Map<String, dynamic> messageEvent({
    String id = 'm1',
    String roomId = 'general',
    String senderId = 'u2',
    String senderName = 'bob',
    String text = 'Привіт',
    int createdAt = 5000,
    List<String> readBy = const [],
  }) =>
      {
        'type': 'message',
        'message': {
          'id': id,
          'roomId': roomId,
          'senderId': senderId,
          'senderName': senderName,
          'text': text,
          'kind': 'text',
          'imageUrl': null,
          'replyToId': null,
          'replyText': null,
          'replyName': null,
          'createdAt': createdAt,
          'readBy': readBy,
          'deleted': false,
        },
      };

  Future<void> emit(Map<String, dynamic> event) async {
    transport.emit(event);
    await flush();
  }
}
