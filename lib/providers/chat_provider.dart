import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/chat_message.dart';
import '../models/chat_user.dart';
import '../models/room.dart';
import '../services/chat_storage.dart';
import '../services/upload_service.dart';
import '../services/websocket_service.dart';
import '../utils/mentions.dart';

enum NoticeKind { message, mention, error }

/// In-app сповіщення (банер): нове повідомлення, згадка або помилка сервера.
class ChatNotice {
  const ChatNotice({
    required this.kind,
    required this.title,
    required this.body,
    this.roomId,
  });

  final NoticeKind kind;
  final String title;
  final String body;
  final String? roomId;
}

/// Увесь стан чату: зʼєднання, кімнати, повідомлення, typing, presence, непрочитані.
class ChatProvider extends ChangeNotifier {
  ChatProvider({
    required this.transport,
    required this.storage,
    UploadService? uploader,
    String Function()? idGenerator,
    int Function()? clock,
  })  : _uploader = uploader ?? UploadService(),
        _newId = idGenerator ?? (() => const Uuid().v4()),
        _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ChatTransport transport;
  final ChatStorage storage;
  final UploadService _uploader;
  final String Function() _newId;
  final int Function() _now;

  static const Duration _typingExpiry = Duration(seconds: 6);
  static const Duration _typingIdle = Duration(seconds: 3);

  // ---------- Стан ----------
  String? userId;
  String? username;
  String? serverUrl;

  ConnectionStatus _status = ConnectionStatus.disconnected;
  bool _welcomed = false;
  String? _activeRoomId;
  bool _started = false;

  final Map<String, Room> _rooms = {};
  final Map<String, ChatUser> _users = {};
  final Map<String, List<ChatMessage>> _messages = {};
  final Map<String, Map<String, String>> _typing = {}; // roomId -> userId -> імʼя
  final Map<String, Timer> _typingExpiryTimers = {};
  final Map<String, Timer> _localTypingTimers = {};
  final Map<String, Set<String>> _unsentReads = {};

  final StreamController<ChatNotice> _notices = StreamController<ChatNotice>.broadcast();
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  StreamSubscription<ConnectionStatus>? _statusSub;

  // ---------- Доступ до стану ----------
  Stream<ChatNotice> get notices => _notices.stream;
  ConnectionStatus get status => _status;
  int get reconnectAttempt => transport.reconnectAttempt;
  bool get isConnected => _status == ConnectionStatus.connected && _welcomed;
  bool get hasSession => userId != null && username != null && serverUrl != null;
  String? get activeRoomId => _activeRoomId;

  Uri get httpBase => UploadService.httpBaseFromWs(serverUrl ?? 'ws://localhost:8080');

  String resolveImageUrl(String path) => UploadService.resolve(httpBase, path);

  /// Кімнати користувача: спочатку з найсвіжішою активністю.
  List<Room> get joinedRooms {
    final me = userId;
    if (me == null) return const [];
    final list = _rooms.values.where((r) => r.isMember(me)).toList();
    list.sort((a, b) {
      final ta = lastMessage(a.id)?.createdAt ?? a.createdAt;
      final tb = lastMessage(b.id)?.createdAt ?? b.createdAt;
      final cmp = tb.compareTo(ta);
      return cmp != 0 ? cmp : a.name.compareTo(b.name);
    });
    return list;
  }

  /// Публічні кімнати, до яких користувач ще не приєднався.
  List<Room> get availableRooms {
    final me = userId;
    final list = _rooms.values.where((r) => !r.isPrivate && (me == null || !r.isMember(me))).toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  Room? roomById(String id) => _rooms[id];

  List<ChatMessage> messagesOf(String roomId) => List.unmodifiable(_messages[roomId] ?? const []);

  ChatMessage? lastMessage(String roomId) {
    final list = _messages[roomId];
    return (list == null || list.isEmpty) ? null : list.last;
  }

  ChatMessage? messageById(String roomId, String messageId) {
    for (final m in _messages[roomId] ?? const <ChatMessage>[]) {
      if (m.id == messageId) return m;
    }
    return null;
  }

  int unreadCount(String roomId) {
    final me = userId;
    if (me == null) return 0;
    return (_messages[roomId] ?? const <ChatMessage>[])
        .where((m) => m.senderId != me && !m.deleted && !m.readBy.contains(me))
        .length;
  }

  /// Сума непрочитаних по кімнатах користувача (badge count).
  int get totalUnread => joinedRooms.fold(0, (sum, r) => sum + unreadCount(r.id));

  List<ChatUser> get users {
    final list = _users.values.toList();
    list.sort((a, b) {
      if (a.online != b.online) return a.online ? -1 : 1;
      return a.username.toLowerCase().compareTo(b.username.toLowerCase());
    });
    return list;
  }

  bool isOnline(String id) => _users[id]?.online ?? (id == userId && isConnected);

  String nameOf(String id) => _users[id]?.username ?? (id == userId ? (username ?? 'Я') : 'Невідомий');

  /// Учасники кімнати (для автодоповнення @mentions).
  List<ChatUser> membersOf(String roomId) {
    final room = _rooms[roomId];
    if (room == null) return const [];
    return room.members
        .map((id) => _users[id])
        .whereType<ChatUser>()
        .where((u) => u.userId != userId)
        .toList();
  }

  int onlineCount(String roomId) {
    final room = _rooms[roomId];
    if (room == null) return 0;
    return room.members.where(isOnline).length;
  }

  List<String> typingNames(String roomId) => (_typing[roomId]?.values.toList() ?? const <String>[]);

  /// Повідомлення прочитане хоча б одним іншим учасником.
  bool isReadByOthers(ChatMessage m) => m.readBy.any((id) => id != userId);

  // ---------- Запуск / вихід ----------

  /// Відновлює збережену сесію та дані з локальної бази. Повертає true, якщо сесія була.
  Future<bool> restore() async {
    userId = storage.userId;
    username = storage.username;
    serverUrl = storage.serverUrl;
    if (!hasSession) return false;

    for (final room in storage.loadRooms()) {
      _rooms[room.id] = room;
    }
    for (final message in storage.loadMessages()) {
      _messages.putIfAbsent(message.roomId, () => []).add(message);
    }
    for (final list in _messages.values) {
      _sortMessages(list);
    }
    notifyListeners();
    _start();
    return true;
  }

  Future<void> login({required String username, required String serverUrl}) async {
    final id = storage.userId ?? _newId();
    userId = id;
    this.username = username.trim();
    this.serverUrl = serverUrl.trim();
    await storage.saveProfile(userId: id, username: this.username!, serverUrl: this.serverUrl!);
    notifyListeners();
    _start();
  }

  Future<void> logout() async {
    transport.disconnect();
    _welcomed = false;
    _activeRoomId = null;
    for (final t in _typingExpiryTimers.values) {
      t.cancel();
    }
    for (final t in _localTypingTimers.values) {
      t.cancel();
    }
    _typingExpiryTimers.clear();
    _localTypingTimers.clear();
    _typing.clear();
    _rooms.clear();
    _users.clear();
    _messages.clear();
    _unsentReads.clear();
    await storage.clearProfile();
    userId = null;
    username = null;
    serverUrl = null;
    notifyListeners();
  }

  void _start() {
    if (!_started) {
      _started = true;
      _eventSub = transport.messages.listen(_handleEvent);
      _statusSub = transport.status.listen(_handleStatus);
    }
    transport.connect(Uri.parse(serverUrl!));
  }

  void reconnectNow() => transport.reconnectNow();

  /// Виклик при поверненні застосунку на передній план.
  void onAppResumed() {
    if (hasSession && _status != ConnectionStatus.connected) transport.reconnectNow();
  }

  void _handleStatus(ConnectionStatus value) {
    _status = value;
    if (value == ConnectionStatus.connected) {
      transport.send({'type': 'hello', 'userId': userId, 'username': username});
    } else {
      _welcomed = false;
      // Після розриву індикатори «друкує…» застаріли
      _typing.clear();
    }
    notifyListeners();
  }

  // ---------- Події сервера ----------
  void _handleEvent(Map<String, dynamic> event) {
    switch (event['type']) {
      case 'welcome':
        _onWelcome(event);
        break;
      case 'room':
        _onRoom(Room.fromJson(event['room'] as Map<String, dynamic>));
        break;
      case 'left':
        _onLeft(event['roomId'] as String);
        break;
      case 'presence':
        final user = ChatUser.fromJson(event);
        _users[user.userId] = user;
        notifyListeners();
        break;
      case 'history':
        _onHistory(event);
        break;
      case 'message':
        _onMessage(ChatMessage.fromJson(event['message'] as Map<String, dynamic>));
        break;
      case 'typing':
        _onTyping(event);
        break;
      case 'read':
        _onRead(event);
        break;
      case 'deleted':
        _onDeleted(event['roomId'] as String, event['messageId'] as String);
        break;
      case 'error':
        _notices.add(ChatNotice(
          kind: NoticeKind.error,
          title: 'Помилка',
          body: (event['message'] as String?) ?? 'Невідома помилка',
        ));
        break;
    }
  }

  void _onWelcome(Map<String, dynamic> event) {
    _welcomed = true;
    _rooms
      ..clear()
      ..addEntries(((event['rooms'] as List<dynamic>?) ?? const [])
          .map((r) => Room.fromJson(r as Map<String, dynamic>))
          .map((r) => MapEntry(r.id, r)));
    for (final raw in (event['users'] as List<dynamic>?) ?? const []) {
      final user = ChatUser.fromJson(raw as Map<String, dynamic>);
      _users[user.userId] = user;
    }
    storage.saveRooms(_rooms.values);
    _flushOutbox();
    _flushUnsentReads();
    notifyListeners();
  }

  void _onRoom(Room room) {
    _rooms[room.id] = room;
    storage.saveRooms(_rooms.values);
    notifyListeners();
  }

  void _onLeft(String roomId) {
    final room = _rooms[roomId];
    final me = userId;
    if (room != null && me != null) {
      if (room.isPrivate) {
        _rooms.remove(roomId);
      } else {
        _rooms[roomId] = room.withoutMember(me);
      }
    }
    _messages.remove(roomId);
    _typing.remove(roomId);
    _unsentReads.remove(roomId);
    if (_activeRoomId == roomId) _activeRoomId = null;
    storage.deleteMessagesOfRoom(roomId);
    storage.saveRooms(_rooms.values);
    notifyListeners();
  }

  void _onHistory(Map<String, dynamic> event) {
    final roomId = event['roomId'] as String;
    final list = ((event['messages'] as List<dynamic>?) ?? const [])
        .map((m) => ChatMessage.fromJson(m as Map<String, dynamic>))
        .toList();
    _mergeMessages(roomId, list);
    if (_activeRoomId == roomId) markRoomRead(roomId);
    notifyListeners();
  }

  void _onMessage(ChatMessage message) {
    final isNew = messageById(message.roomId, message.id) == null;
    _mergeMessages(message.roomId, [message]);

    final me = userId;
    final fromOther = message.senderId != me;
    if (isNew && fromOther && !message.deleted) {
      if (_activeRoomId == message.roomId) {
        markRoomRead(message.roomId);
      } else {
        _notifyAboutMessage(message);
      }
    }
    notifyListeners();
  }

  void _notifyAboutMessage(ChatMessage message) {
    final room = _rooms[message.roomId];
    final isMention = username != null && mentionsUser(message.text, username!);
    final body = message.isImage ? '📷 Зображення' : message.text;
    _notices.add(ChatNotice(
      kind: isMention ? NoticeKind.mention : NoticeKind.message,
      title: isMention
          ? '${message.senderName} згадав(ла) вас у #${room?.name ?? ''}'
          : '#${room?.name ?? ''} · ${message.senderName}',
      body: body,
      roomId: message.roomId,
    ));
  }

  void _onTyping(Map<String, dynamic> event) {
    final roomId = event['roomId'] as String;
    final id = event['userId'] as String;
    if (id == userId) return;
    final key = '$roomId|$id';
    _typingExpiryTimers.remove(key)?.cancel();

    if (event['isTyping'] == true) {
      _typing.putIfAbsent(roomId, () => {})[id] = (event['username'] as String?) ?? nameOf(id);
      _typingExpiryTimers[key] = Timer(_typingExpiry, () {
        _typing[roomId]?.remove(id);
        _typingExpiryTimers.remove(key);
        notifyListeners();
      });
    } else {
      _typing[roomId]?.remove(id);
    }
    notifyListeners();
  }

  void _onRead(Map<String, dynamic> event) {
    final roomId = event['roomId'] as String;
    final readerId = event['userId'] as String;
    final ids = ((event['messageIds'] as List<dynamic>?) ?? const []).cast<String>().toSet();
    final list = _messages[roomId];
    if (list == null) return;

    final changed = <ChatMessage>[];
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      if (ids.contains(m.id) && !m.readBy.contains(readerId)) {
        list[i] = m.copyWith(readBy: [...m.readBy, readerId]);
        changed.add(list[i]);
      }
    }
    if (changed.isNotEmpty) {
      storage.saveMessages(changed);
      notifyListeners();
    }
  }

  void _onDeleted(String roomId, String messageId) {
    final list = _messages[roomId];
    if (list == null) return;
    final index = list.indexWhere((m) => m.id == messageId);
    if (index == -1) return;
    list[index] = list[index].copyWith(deleted: true);
    storage.saveMessage(list[index]);
    notifyListeners();
  }

  // ---------- Злиття повідомлень ----------
  void _sortMessages(List<ChatMessage> list) {
    list.sort((a, b) {
      final cmp = a.createdAt.compareTo(b.createdAt);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });
  }

  /// Upsert за id: readBy обʼєднується, «видалено» має пріоритет, статус стає sent.
  void _mergeMessages(String roomId, List<ChatMessage> incoming) {
    if (incoming.isEmpty) return;
    final list = _messages.putIfAbsent(roomId, () => []);
    final byId = {for (final m in list) m.id: m};
    final changed = <ChatMessage>[];

    for (final m in incoming) {
      final existing = byId[m.id];
      final merged = existing == null
          ? m.copyWith(status: DeliveryStatus.sent)
          : m.copyWith(
              readBy: {...existing.readBy, ...m.readBy}.toList(),
              deleted: existing.deleted || m.deleted,
              status: DeliveryStatus.sent,
            );
      byId[m.id] = merged;
      changed.add(merged);
    }

    list
      ..clear()
      ..addAll(byId.values);
    _sortMessages(list);
    storage.saveMessages(changed);
  }

  // ---------- Прочитано ----------
  void setActiveRoom(String? roomId) {
    _activeRoomId = roomId;
    if (roomId != null) markRoomRead(roomId);
  }

  /// Позначає повідомлення інших користувачів прочитаними (локально + read receipt).
  void markRoomRead(String roomId) {
    final me = userId;
    final list = _messages[roomId];
    if (me == null || list == null) return;

    final changed = <ChatMessage>[];
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      if (m.senderId != me && !m.deleted && !m.readBy.contains(me)) {
        list[i] = m.copyWith(readBy: [...m.readBy, me]);
        changed.add(list[i]);
      }
    }
    if (changed.isEmpty) return;

    storage.saveMessages(changed);
    final ids = changed.map((m) => m.id).toList();
    _unsentReads.putIfAbsent(roomId, () => <String>{}).addAll(ids);
    _sendReads(roomId);
    notifyListeners();
  }

  void _sendReads(String roomId) {
    final ids = _unsentReads[roomId];
    if (ids == null || ids.isEmpty || !_welcomed) return;
    final sent = transport.send({'type': 'read', 'roomId': roomId, 'messageIds': ids.toList()});
    if (sent) _unsentReads.remove(roomId);
  }

  void _flushUnsentReads() {
    for (final roomId in _unsentReads.keys.toList()) {
      _sendReads(roomId);
    }
  }

  // ---------- Typing ----------

  /// Викликається при зміні тексту в полі вводу.
  void notifyTyping(String roomId) {
    final existing = _localTypingTimers[roomId];
    if (existing == null) {
      transport.send({'type': 'typing', 'roomId': roomId, 'isTyping': true});
    }
    existing?.cancel();
    _localTypingTimers[roomId] = Timer(_typingIdle, () => stopTyping(roomId));
  }

  void stopTyping(String roomId) {
    final timer = _localTypingTimers.remove(roomId);
    if (timer == null) return;
    timer.cancel();
    transport.send({'type': 'typing', 'roomId': roomId, 'isTyping': false});
  }

  // ---------- Відправка повідомлень ----------
  String _previewOf(ChatMessage m) {
    if (m.deleted) return 'Повідомлення видалено';
    if (m.isImage) return '📷 Зображення';
    return m.text.length > 80 ? m.text.substring(0, 80) : m.text;
  }

  ChatMessage _createLocal({
    required String roomId,
    required String text,
    required String kind,
    String? imageUrl,
    ChatMessage? replyTo,
  }) {
    return ChatMessage(
      id: _newId(),
      roomId: roomId,
      senderId: userId!,
      senderName: username!,
      createdAt: _now(),
      text: text,
      kind: kind,
      imageUrl: imageUrl,
      replyToId: replyTo?.id,
      replyText: replyTo == null ? null : _previewOf(replyTo),
      replyName: replyTo?.senderName,
      status: DeliveryStatus.pending,
    );
  }

  void _enqueue(ChatMessage message) {
    _messages.putIfAbsent(message.roomId, () => []).add(message);
    _sortMessages(_messages[message.roomId]!);
    storage.saveMessage(message);
    _trySend(message);
    notifyListeners();
  }

  void _trySend(ChatMessage message) {
    if (!_welcomed) return; // залишається pending, піде після reconnect
    transport.send(message.toServerJson());
  }

  /// Відправляє непідтверджені повідомлення (offline → sync).
  void _flushOutbox() {
    final pending = <ChatMessage>[];
    for (final list in _messages.values) {
      pending.addAll(list.where((m) => m.isPending && m.senderId == userId));
    }
    pending.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final m in pending) {
      transport.send(m.toServerJson());
    }
  }

  int get pendingCount => _messages.values
      .expand((list) => list)
      .where((m) => m.isPending && m.senderId == userId)
      .length;

  ChatMessage? sendText(String roomId, String text, {ChatMessage? replyTo}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || !hasSession) return null;
    stopTyping(roomId);
    final message = _createLocal(roomId: roomId, text: trimmed, kind: 'text', replyTo: replyTo);
    _enqueue(message);
    return message;
  }

  /// HTTP upload зображення, потім повідомлення kind=image через WebSocket.
  Future<ChatMessage> sendImage(
    String roomId,
    Uint8List bytes,
    String filename, {
    ChatMessage? replyTo,
  }) async {
    if (!hasSession) throw UploadException('Немає активної сесії');
    final path = await _uploader.uploadImage(base: httpBase, bytes: bytes, filename: filename);
    stopTyping(roomId);
    final message = _createLocal(
      roomId: roomId,
      text: '',
      kind: 'image',
      imageUrl: path,
      replyTo: replyTo,
    );
    _enqueue(message);
    return message;
  }

  /// Видаляє своє повідомлення. Непідтверджене — просто прибирається локально.
  bool deleteMessage(ChatMessage message) {
    if (message.senderId != userId) return false;
    if (message.isPending) {
      _messages[message.roomId]?.removeWhere((m) => m.id == message.id);
      storage.deleteMessage(message.id);
      notifyListeners();
      return true;
    }
    return transport.send({'type': 'delete', 'roomId': message.roomId, 'messageId': message.id});
  }

  // ---------- Кімнати ----------
  bool createRoom(String name, {required bool isPrivate}) =>
      transport.send({'type': 'create_room', 'name': name.trim(), 'isPrivate': isPrivate});

  bool joinRoom(String roomId) => transport.send({'type': 'join', 'roomId': roomId});

  bool leaveRoom(String roomId) => transport.send({'type': 'leave', 'roomId': roomId});

  bool invite(String roomId, String username) =>
      transport.send({'type': 'invite', 'roomId': roomId, 'username': username.trim()});

  // ---------- Пошук ----------
  List<ChatMessage> search(String query, {String? roomId}) {
    final q = query.trim().toLowerCase();
    final me = userId;
    if (q.isEmpty || me == null) return const [];

    final result = <ChatMessage>[];
    for (final entry in _messages.entries) {
      if (roomId != null && entry.key != roomId) continue;
      final room = _rooms[entry.key];
      if (room == null || !room.isMember(me)) continue;
      for (final m in entry.value) {
        if (m.deleted || m.isImage) continue;
        if (m.text.toLowerCase().contains(q) || m.senderName.toLowerCase().contains(q)) {
          result.add(m);
        }
      }
    }
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _statusSub?.cancel();
    for (final t in _typingExpiryTimers.values) {
      t.cancel();
    }
    for (final t in _localTypingTimers.values) {
      t.cancel();
    }
    _notices.close();
    transport.dispose();
    super.dispose();
  }
}
