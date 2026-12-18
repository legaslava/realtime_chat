class ChatUser {
  const ChatUser({
    required this.userId,
    required this.username,
    required this.online,
    this.lastSeen = 0,
  });

  final String userId;
  final String username;
  final bool online;
  final int lastSeen;

  factory ChatUser.fromJson(Map<String, dynamic> json) => ChatUser(
        userId: json['userId'] as String,
        username: json['username'] as String,
        online: (json['online'] as bool?) ?? false,
        lastSeen: ((json['lastSeen'] as num?) ?? 0).toInt(),
      );
}

/// Стан зʼєднання з сервером.
enum ConnectionStatus { connecting, connected, reconnecting, disconnected }
