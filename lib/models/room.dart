class Room {
  const Room({
    required this.id,
    required this.name,
    required this.isPrivate,
    required this.members,
    this.ownerId,
    this.createdAt = 0,
  });

  final String id;
  final String name;
  final bool isPrivate;
  final String? ownerId;
  final List<String> members;
  final int createdAt;

  bool isMember(String userId) => members.contains(userId);

  factory Room.fromJson(Map<String, dynamic> json) => Room(
        id: json['id'] as String,
        name: json['name'] as String,
        isPrivate: (json['isPrivate'] as bool?) ?? false,
        ownerId: json['ownerId'] as String?,
        members: ((json['members'] as List<dynamic>?) ?? const []).cast<String>(),
        createdAt: ((json['createdAt'] as num?) ?? 0).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'isPrivate': isPrivate,
        'ownerId': ownerId,
        'members': members,
        'createdAt': createdAt,
      };

  Room withoutMember(String userId) => Room(
        id: id,
        name: name,
        isPrivate: isPrivate,
        ownerId: ownerId,
        members: members.where((m) => m != userId).toList(),
        createdAt: createdAt,
      );
}
