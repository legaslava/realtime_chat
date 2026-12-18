import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../providers/chat_provider.dart';
import '../utils/format.dart';
import 'chat_screen.dart';

/// Пошук повідомлень у локальній базі: по всіх кімнатах або в межах однієї ([roomId]).
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.roomId});

  final String? roomId;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _open(ChatMessage message) {
    if (widget.roomId != null) {
      Navigator.of(context).pop(); // уже в цій кімнаті
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatScreen(roomId: message.roomId)),
    );
  }

  /// Підсвічує збіг у тексті.
  Widget _highlight(String text, String query, TextStyle? base, Color color) {
    final lower = text.toLowerCase();
    final q = query.trim().toLowerCase();
    final index = q.isEmpty ? -1 : lower.indexOf(q);
    if (index == -1) return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: base);

    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: text.substring(0, index)),
          TextSpan(
            text: text.substring(index, index + q.length),
            style: TextStyle(fontWeight: FontWeight.bold, backgroundColor: color),
          ),
          TextSpan(text: text.substring(index + q.length)),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final theme = Theme.of(context);
    final results = provider.search(_query, roomId: widget.roomId);
    final room = widget.roomId == null ? null : provider.roomById(widget.roomId!);

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: room == null ? 'Пошук у всіх кімнатах' : 'Пошук у #${room.name}',
            border: InputBorder.none,
          ),
        ),
        actions: [
          if (_query.isNotEmpty)
            IconButton(
              tooltip: 'Очистити',
              icon: const Icon(Icons.close),
              onPressed: () {
                _controller.clear();
                setState(() => _query = '');
              },
            ),
        ],
      ),
      body: _query.trim().isEmpty
          ? const Center(child: Text('Введіть текст або імʼя автора'))
          : results.isEmpty
              ? const Center(child: Text('Нічого не знайдено'))
              : ListView.separated(
                  itemCount: results.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final message = results[index];
                    final roomName = provider.roomById(message.roomId)?.name ?? '';
                    return ListTile(
                      onTap: () => _open(message),
                      title: Text(
                        widget.roomId == null
                            ? '#$roomName · ${message.senderName}'
                            : message.senderName,
                        style: theme.textTheme.labelLarge,
                      ),
                      subtitle: _highlight(
                        message.text,
                        _query,
                        theme.textTheme.bodyMedium,
                        theme.colorScheme.tertiaryContainer,
                      ),
                      trailing: Text(
                        '${formatDay(message.createdAt)}\n${formatTime(message.createdAt)}',
                        textAlign: TextAlign.right,
                        style: theme.textTheme.labelSmall,
                      ),
                    );
                  },
                ),
    );
  }
}
