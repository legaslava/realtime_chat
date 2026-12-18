import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../models/chat_user.dart';
import '../providers/chat_provider.dart';
import '../services/upload_service.dart';
import '../utils/mentions.dart';
import '../utils/server_url.dart';
import 'emoji_picker.dart';

/// Поле вводу: текст, емодзі, зображення, відповідь на повідомлення, підказки @mentions.
class MessageInput extends StatefulWidget {
  const MessageInput({
    super.key,
    required this.roomId,
    required this.replyTo,
    required this.onClearReply,
  });

  final String roomId;
  final ChatMessage? replyTo;
  final VoidCallback onClearReply;

  @override
  State<MessageInput> createState() => _MessageInputState();
}

class _MessageInputState extends State<MessageInput> {
  static const int maxLength = 2000;

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _showEmoji = false;
  bool _uploading = false;
  String? _mentionQuery;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    final provider = context.read<ChatProvider>();
    if (text.trim().isEmpty) {
      provider.stopTyping(widget.roomId);
    } else {
      provider.notifyTyping(widget.roomId);
    }
    _updateMention();
  }

  void _updateMention() {
    final cursor = _controller.selection.baseOffset;
    final query = cursor < 0 ? null : activeMentionQuery(_controller.text, cursor);
    if (query != _mentionQuery) setState(() => _mentionQuery = query);
  }

  List<ChatUser> _suggestions() {
    final query = _mentionQuery;
    if (query == null) return const [];
    final members = context.read<ChatProvider>().membersOf(widget.roomId);
    final q = query.toLowerCase();
    return members.where((u) => u.username.toLowerCase().startsWith(q)).take(5).toList();
  }

  void _pickMention(ChatUser user) {
    final result = applyMention(_controller.text, _controller.selection.baseOffset, user.username);
    _controller.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: result.cursor),
    );
    setState(() => _mentionQuery = null);
    _focus.requestFocus();
  }

  void _insertEmoji(String emoji) {
    final text = _controller.text;
    final selection = _controller.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    _controller.value = TextEditingValue(
      text: text.replaceRange(start, end, emoji),
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    _onChanged(_controller.text);
  }

  void _toggleEmoji() {
    setState(() => _showEmoji = !_showEmoji);
    if (_showEmoji) {
      _focus.unfocus();
    } else {
      _focus.requestFocus();
    }
  }

  void _send() {
    final provider = context.read<ChatProvider>();
    final sent = provider.sendText(widget.roomId, _controller.text, replyTo: widget.replyTo);
    if (sent == null) return;
    _controller.clear();
    widget.onClearReply();
    setState(() => _mentionQuery = null);
  }

  Future<void> _pickImage() async {
    final provider = context.read<ChatProvider>();
    final messenger = ScaffoldMessenger.of(context);

    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;

      setState(() => _uploading = true);
      final bytes = await file.readAsBytes();
      await provider.sendImage(
        widget.roomId,
        bytes,
        uploadFilename(file.name),
        replyTo: widget.replyTo,
      );
      widget.onClearReply();
    } on UploadException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Не вдалося вибрати зображення')));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final suggestions = _suggestions();
    final reply = widget.replyTo;

    return Material(
      color: theme.colorScheme.surface,
      elevation: 2,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (suggestions.isNotEmpty)
              Container(
                constraints: const BoxConstraints(maxHeight: 200),
                color: theme.colorScheme.surfaceContainerLow,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final user in suggestions)
                      ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 14,
                          child: Text(user.username[0].toUpperCase()),
                        ),
                        title: Text('@${user.username}'),
                        trailing: Icon(
                          Icons.circle,
                          size: 10,
                          color: user.online ? Colors.green : Colors.grey,
                        ),
                        onTap: () => _pickMention(user),
                      ),
                  ],
                ),
              ),
            if (reply != null)
              Container(
                color: theme.colorScheme.surfaceContainerLow,
                padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                child: Row(
                  children: [
                    Icon(Icons.reply, size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Відповідь для ${reply.senderName}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          Text(
                            reply.isImage ? '📷 Зображення' : reply.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Скасувати відповідь',
                      icon: const Icon(Icons.close),
                      onPressed: widget.onClearReply,
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Емодзі',
                    icon: Icon(_showEmoji ? Icons.keyboard : Icons.emoji_emotions_outlined),
                    onPressed: _toggleEmoji,
                  ),
                  IconButton(
                    tooltip: 'Надіслати зображення',
                    icon: _uploading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.image_outlined),
                    onPressed: _uploading ? null : _pickImage,
                  ),
                  Expanded(
                    // Enter — надіслати, Shift+Enter — новий рядок
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.enter): _send,
                      },
                      child: TextField(
                        controller: _controller,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: maxLength,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: _onChanged,
                        onTap: _updateMention,
                        decoration: InputDecoration(
                          hintText: 'Повідомлення (@ — згадка)',
                          counterText: '',
                          isDense: true,
                          filled: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                      ),
                    ),
                  ),
                  IconButton.filled(
                    tooltip: 'Надіслати',
                    icon: const Icon(Icons.send),
                    onPressed: _send,
                  ),
                ],
              ),
            ),
            if (_showEmoji) EmojiPicker(onSelected: _insertEmoji),
          ],
        ),
      ),
    );
  }
}
