import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../providers/chat_provider.dart';
import '../utils/format.dart';
import '../widgets/connection_banner.dart';
import '../widgets/message_bubble.dart';
import '../widgets/message_input.dart';
import '../widgets/presence_avatar.dart';
import '../widgets/typing_indicator.dart';
import 'search_screen.dart';

/// Екран кімнати: повідомлення, typing, read receipts, reply, delete.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.roomId});

  final String roomId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final ChatProvider _provider;
  ChatMessage? _replyTo;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ChatProvider>();
    // Кімната стає активною: повідомлення в ній позначаються прочитаними
    // і не показуються як сповіщення.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _provider.setActiveRoom(widget.roomId);
    });
  }

  @override
  void dispose() {
    _provider.stopTyping(widget.roomId);
    if (_provider.activeRoomId == widget.roomId) _provider.setActiveRoom(null);
    super.dispose();
  }

  void _showMessageActions(ChatMessage message) {
    if (message.deleted) return;
    final isMine = message.senderId == _provider.userId;

    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Відповісти'),
              onTap: () {
                Navigator.pop(sheetContext);
                setState(() => _replyTo = message);
              },
            ),
            if (!message.isImage)
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Копіювати'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: message.text));
                  Navigator.pop(sheetContext);
                },
              ),
            if (isMine)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Видалити'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (!_provider.deleteMessage(message)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Немає зʼєднання. Видалити можна лише онлайн.')),
                    );
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showMembers() {
    final room = _provider.roomById(widget.roomId);
    if (room == null) return;
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Учасники · ${room.name}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final id in room.members)
              ListTile(
                leading: PresenceAvatar(name: _provider.nameOf(id), online: _provider.isOnline(id)),
                title: Text(id == _provider.userId ? '${_provider.nameOf(id)} (я)' : _provider.nameOf(id)),
                subtitle: Text(_provider.isOnline(id) ? 'онлайн' : 'офлайн'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _invite() async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Запросити користувача'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Імʼя користувача',
            prefixText: '@',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Скасувати')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Запросити'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (username == null || username.isEmpty || !mounted) return;
    if (!_provider.invite(widget.roomId, username.replaceFirst('@', ''))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Немає зʼєднання з сервером')),
      );
    }
  }

  Future<void> _leave() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Покинути кімнату?'),
        content: const Text('Локальна історія цієї кімнати буде видалена з пристрою.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Скасувати')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Покинути')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!_provider.leaveRoom(widget.roomId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Немає зʼєднання. Покинути кімнату можна лише онлайн.')),
      );
    }
    // Після відповіді сервера (left) екран закриється автоматично.
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final room = provider.roomById(widget.roomId);
    final me = provider.userId;

    if (room == null || me == null || !room.isMember(me)) {
      if (!_closing) {
        _closing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).maybePop();
        });
      }
      return const Scaffold(body: SizedBox.shrink());
    }

    final theme = Theme.of(context);
    final messages = provider.messagesOf(room.id);
    final typing = provider.typingNames(room.id);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(room.isPrivate ? Icons.lock_outline : Icons.tag, size: 18),
                const SizedBox(width: 4),
                Flexible(child: Text(room.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
            Text(
              typing.isNotEmpty
                  ? typingLabel(typing)
                  : '${room.members.length} учасн. · ${provider.onlineCount(room.id)} онлайн',
              style: theme.textTheme.bodySmall?.copyWith(
                color: typing.isNotEmpty ? theme.colorScheme.primary : null,
                fontStyle: typing.isNotEmpty ? FontStyle.italic : null,
              ),
            ),
          ],
        ),
        actions: [
          const Padding(padding: EdgeInsets.only(right: 4), child: Center(child: ConnectionDot())),
          IconButton(
            tooltip: 'Пошук у кімнаті',
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SearchScreen(roomId: room.id)),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'members':
                  _showMembers();
                case 'invite':
                  _invite();
                case 'leave':
                  _leave();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'members', child: Text('Учасники')),
              if (room.isPrivate) const PopupMenuItem(value: 'invite', child: Text('Запросити')),
              const PopupMenuItem(value: 'leave', child: Text('Покинути кімнату')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const ConnectionBanner(),
          Expanded(
            child: messages.isEmpty
                ? const Center(child: Text('Повідомлень ще немає. Напишіть першим!'))
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: messages.length,
                    itemBuilder: (context, i) {
                      final index = messages.length - 1 - i;
                      final message = messages[index];
                      final prev = index > 0 ? messages[index - 1] : null;
                      final newDay = prev == null || !isSameDay(prev.createdAt, message.createdAt);
                      final showSender = prev == null || newDay || prev.senderId != message.senderId;

                      return Column(
                        children: [
                          if (newDay) _DayChip(label: formatDay(message.createdAt)),
                          MessageBubble(
                            message: message,
                            isMine: message.senderId == me,
                            showSender: showSender,
                            onLongPress: () => _showMessageActions(message),
                          ),
                        ],
                      );
                    },
                  ),
          ),
          TypingIndicator(roomId: room.id),
          MessageInput(
            roomId: room.id,
            replyTo: _replyTo,
            onClearReply: () => setState(() => _replyTo = null),
          ),
        ],
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Chip(
        label: Text(label, style: theme.textTheme.labelSmall),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
