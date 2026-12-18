import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';

import '../models/chat_message.dart';
import '../models/room.dart';

/// Локальне сховище: профіль, кімнати та повідомлення (message persistence).
abstract class ChatStorage {
  String? get userId;
  String? get username;
  String? get serverUrl;

  Future<void> saveProfile({
    required String userId,
    required String username,
    required String serverUrl,
  });
  Future<void> clearProfile();

  List<ChatMessage> loadMessages();
  Future<void> saveMessage(ChatMessage message);
  Future<void> saveMessages(Iterable<ChatMessage> messages);
  Future<void> deleteMessage(String id);
  Future<void> deleteMessagesOfRoom(String roomId);

  List<Room> loadRooms();
  Future<void> saveRooms(Iterable<Room> rooms);
}

/// Реалізація на Hive — працює на Android, iOS, Windows, web без нативних залежностей.
class HiveChatStorage implements ChatStorage {
  HiveChatStorage._(this._profile, this._messages, this._rooms);

  final Box<String> _profile;
  final Box<String> _messages;
  final Box<String> _rooms;

  static Future<HiveChatStorage> open() async {
    await Hive.initFlutter();
    final profile = await Hive.openBox<String>('profile');
    final messages = await Hive.openBox<String>('messages');
    final rooms = await Hive.openBox<String>('rooms');
    return HiveChatStorage._(profile, messages, rooms);
  }

  @override
  String? get userId => _profile.get('userId');

  @override
  String? get username => _profile.get('username');

  @override
  String? get serverUrl => _profile.get('serverUrl');

  @override
  Future<void> saveProfile({
    required String userId,
    required String username,
    required String serverUrl,
  }) =>
      _profile.putAll({'userId': userId, 'username': username, 'serverUrl': serverUrl});

  @override
  Future<void> clearProfile() async {
    await _profile.clear();
    await _messages.clear();
    await _rooms.clear();
  }

  @override
  List<ChatMessage> loadMessages() {
    final result = <ChatMessage>[];
    for (final raw in _messages.values) {
      try {
        result.add(ChatMessage.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {
        // пошкоджений запис пропускаємо
      }
    }
    return result;
  }

  @override
  Future<void> saveMessage(ChatMessage message) =>
      _messages.put(message.id, jsonEncode(message.toJson()));

  @override
  Future<void> saveMessages(Iterable<ChatMessage> messages) => _messages.putAll({
        for (final m in messages) m.id: jsonEncode(m.toJson()),
      });

  @override
  Future<void> deleteMessage(String id) => _messages.delete(id);

  @override
  Future<void> deleteMessagesOfRoom(String roomId) async {
    final keys = <String>[];
    for (final key in _messages.keys) {
      final raw = _messages.get(key);
      if (raw == null) continue;
      try {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        if (json['roomId'] == roomId) keys.add(key as String);
      } catch (_) {}
    }
    await _messages.deleteAll(keys);
  }

  @override
  List<Room> loadRooms() {
    final result = <Room>[];
    for (final raw in _rooms.values) {
      try {
        result.add(Room.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {}
    }
    return result;
  }

  @override
  Future<void> saveRooms(Iterable<Room> rooms) async {
    await _rooms.clear();
    await _rooms.putAll({for (final r in rooms) r.id: jsonEncode(r.toJson())});
  }
}

/// Сховище в памʼяті — для тестів.
class MemoryChatStorage implements ChatStorage {
  MemoryChatStorage({this.userId, this.username, this.serverUrl});

  @override
  String? userId;
  @override
  String? username;
  @override
  String? serverUrl;

  final Map<String, ChatMessage> _messages = {};
  final Map<String, Room> _rooms = {};

  @override
  Future<void> saveProfile({
    required String userId,
    required String username,
    required String serverUrl,
  }) async {
    this.userId = userId;
    this.username = username;
    this.serverUrl = serverUrl;
  }

  @override
  Future<void> clearProfile() async {
    userId = null;
    username = null;
    serverUrl = null;
    _messages.clear();
    _rooms.clear();
  }

  @override
  List<ChatMessage> loadMessages() => _messages.values.toList();

  @override
  Future<void> saveMessage(ChatMessage message) async => _messages[message.id] = message;

  @override
  Future<void> saveMessages(Iterable<ChatMessage> messages) async {
    for (final m in messages) {
      _messages[m.id] = m;
    }
  }

  @override
  Future<void> deleteMessage(String id) async => _messages.remove(id);

  @override
  Future<void> deleteMessagesOfRoom(String roomId) async =>
      _messages.removeWhere((_, m) => m.roomId == roomId);

  @override
  List<Room> loadRooms() => _rooms.values.toList();

  @override
  Future<void> saveRooms(Iterable<Room> rooms) async {
    _rooms
      ..clear()
      ..addAll({for (final r in rooms) r.id: r});
  }
}
