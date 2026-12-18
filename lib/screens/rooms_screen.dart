import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/room.dart';
import '../providers/chat_provider.dart';
import '../utils/format.dart';
import '../widgets/connection_banner.dart';
import '../widgets/presence_avatar.dart';
import 'chat_screen.dart';
import 'search_screen.dart';

/// Список чат-румів: мої кімнати з бейджами непрочитаних і публічні кімнати для join.
class RoomsScreen extends StatelessWidget {
  const RoomsScreen({super.key});

  void _open(BuildContext context, Room room) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatScreen(roomId: room.id)),
    );
  }

  Future<void> _createRoom(BuildContext context) async {
    final provider = context.read<ChatProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final result = await showDialog<_NewRoom>(
      context: context,
      builder: (_) => const _CreateRoomDialog(),
    );
    if (result == null) return;
    if (!provider.createRoom(result.name, isPrivate: result.isPrivate)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Немає зʼєднання. Створити кімнату можна лише онлайн.')),
      );
    }
  }

  Future<void> _logout(BuildContext context) async {
    final provider = context.read<ChatProvider>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Вийти?'),
        content: const Text('Локальна історія повідомлень на цьому пристрої буде видалена.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Скасувати')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Вийти')),
        ],
      ),
    );
    if (confirmed == true) await provider.logout();
  }

  void _showUsers(BuildContext context) {
    final provider = context.read<ChatProvider>();
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Користувачі', style: TextStyle(fontWeight: FontWeight.bold))),
            for (final user in provider.users)
              ListTile(
                leading: PresenceAvatar(name: user.username, online: user.online),
                title: Text(user.userId == provider.userId ? '${user.username} (я)' : user.username),
                subtitle: Text(user.online ? 'онлайн' : 'офлайн'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final joined = provider.joinedRooms;
    final available = provider.availableRooms;
    final total = provider.totalUnread;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('Чати'),
            const SizedBox(width: 8),
            if (total > 0) Badge(label: Text('$total')),
          ],
        ),
        actions: [
          const Padding(padding: EdgeInsets.only(right: 4), child: Center(child: ConnectionDot())),
          IconButton(
            tooltip: 'Пошук повідомлень',
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SearchScreen()),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'users') _showUsers(context);
              if (value == 'logout') _logout(context);
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'users', child: Text('Користувачі')),
              PopupMenuItem(value: 'logout', child: Text('Вийти (${provider.username ?? ''})')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const ConnectionBanner(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                if (joined.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Ви ще не в жодній кімнаті. Приєднайтесь до публічної або створіть свою.'),
                  ),
                for (final room in joined) _RoomTile(room: room, onTap: () => _open(context, room)),
                if (available.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 20, 16, 4),
                    child: Text('Публічні кімнати', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  for (final room in available)
                    ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.tag)),
                      title: Text(room.name),
                      subtitle: Text('${room.members.length} учасн.'),
                      trailing: OutlinedButton(
                        onPressed: () {
                          if (!provider.joinRoom(room.id)) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Немає зʼєднання з сервером')),
                            );
                          }
                        },
                        child: const Text('Приєднатись'),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _createRoom(context),
        icon: const Icon(Icons.add),
        label: const Text('Нова кімната'),
      ),
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({required this.room, required this.onTap});

  final Room room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final theme = Theme.of(context);
    final last = provider.lastMessage(room.id);
    final unread = provider.unreadCount(room.id);
    final typing = provider.typingNames(room.id);

    String subtitle;
    if (typing.isNotEmpty) {
      subtitle = typingLabel(typing);
    } else if (last == null) {
      subtitle = 'Повідомлень ще немає';
    } else if (last.deleted) {
      subtitle = 'Повідомлення видалено';
    } else {
      final who = last.senderId == provider.userId ? 'Ви' : last.senderName;
      subtitle = '$who: ${last.isImage ? '📷 Зображення' : last.text}';
    }

    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(child: Icon(room.isPrivate ? Icons.lock_outline : Icons.tag)),
      title: Row(
        children: [
          Flexible(
            child: Text(
              room.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: unread > 0 ? FontWeight.bold : FontWeight.normal),
            ),
          ),
          if (room.isPrivate)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Text('приватна', style: TextStyle(fontSize: 11, color: Colors.grey)),
            ),
        ],
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: typing.isNotEmpty
            ? TextStyle(fontStyle: FontStyle.italic, color: theme.colorScheme.primary)
            : null,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (last != null) Text(formatTime(last.createdAt), style: theme.textTheme.labelSmall),
          const SizedBox(height: 4),
          if (unread > 0) Badge(label: Text('$unread')) else const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _NewRoom {
  const _NewRoom(this.name, this.isPrivate);

  final String name;
  final bool isPrivate;
}

class _CreateRoomDialog extends StatefulWidget {
  const _CreateRoomDialog();

  @override
  State<_CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends State<_CreateRoomDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  bool _isPrivate = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Нова кімната'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              autofocus: true,
              maxLength: 40,
              validator: validateRoomName,
              decoration: const InputDecoration(labelText: 'Назва', border: OutlineInputBorder()),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Приватна'),
              subtitle: Text(
                _isPrivate ? 'Лише за запрошенням' : 'Бачать і можуть приєднатись усі',
              ),
              value: _isPrivate,
              onChanged: (value) => setState(() => _isPrivate = value),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Скасувати')),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.pop(context, _NewRoom(_name.text.trim(), _isPrivate));
            }
          },
          child: const Text('Створити'),
        ),
      ],
    );
  }
}
