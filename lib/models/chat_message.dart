/// Статус доставки: [pending] — збережено локально, ще не підтверджено сервером.
enum DeliveryStatus { pending, sent }

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.senderName,
    required this.createdAt,
    this.text = '',
    this.kind = 'text',
    this.imageUrl,
    this.replyToId,
    this.replyText,
    this.replyName,
    this.readBy = const [],
    this.deleted = false,
    this.status = DeliveryStatus.sent,
  });

  final String id;
  final String roomId;
  final String senderId;
  final String senderName;
  final int createdAt; // мс з epoch
  final String text;
  final String kind; // 'text' | 'image'
  final String? imageUrl;
  final String? replyToId;
  final String? replyText;
  final String? replyName;
  final List<String> readBy;
  final bool deleted;
  final DeliveryStatus status;

  bool get isImage => kind == 'image';
  bool get isPending => status == DeliveryStatus.pending;

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String,
        roomId: json['roomId'] as String,
        senderId: json['senderId'] as String,
        senderName: (json['senderName'] as String?) ?? '?',
        createdAt: (json['createdAt'] as num).toInt(),
        text: (json['text'] as String?) ?? '',
        kind: (json['kind'] as String?) ?? 'text',
        imageUrl: json['imageUrl'] as String?,
        replyToId: json['replyToId'] as String?,
        replyText: json['replyText'] as String?,
        replyName: json['replyName'] as String?,
        readBy: ((json['readBy'] as List<dynamic>?) ?? const []).cast<String>(),
        deleted: (json['deleted'] as bool?) ?? false,
        status: json['status'] == 'pending' ? DeliveryStatus.pending : DeliveryStatus.sent,
      );

  /// Повний вигляд для локальної бази (разом зі статусом доставки).
  Map<String, dynamic> toJson() => {
        'id': id,
        'roomId': roomId,
        'senderId': senderId,
        'senderName': senderName,
        'createdAt': createdAt,
        'text': text,
        'kind': kind,
        'imageUrl': imageUrl,
        'replyToId': replyToId,
        'replyText': replyText,
        'replyName': replyName,
        'readBy': readBy,
        'deleted': deleted,
        'status': isPending ? 'pending' : 'sent',
      };

  /// Те, що відправляється на сервер при створенні повідомлення.
  Map<String, dynamic> toServerJson() => {
        'type': 'message',
        'roomId': roomId,
        'id': id,
        'text': text,
        'kind': kind,
        'imageUrl': imageUrl,
        'replyToId': replyToId,
      };

  ChatMessage copyWith({
    List<String>? readBy,
    bool? deleted,
    DeliveryStatus? status,
  }) =>
      ChatMessage(
        id: id,
        roomId: roomId,
        senderId: senderId,
        senderName: senderName,
        createdAt: createdAt,
        text: deleted == true ? '' : text,
        kind: kind,
        imageUrl: deleted == true ? null : imageUrl,
        replyToId: replyToId,
        replyText: replyText,
        replyName: replyName,
        readBy: readBy ?? this.readBy,
        deleted: deleted ?? this.deleted,
        status: status ?? this.status,
      );
}
