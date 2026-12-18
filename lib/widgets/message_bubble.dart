import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../providers/chat_provider.dart';
import '../utils/format.dart';
import '../utils/mentions.dart';
import 'image_viewer.dart';

/// Бульбашка повідомлення: текст зі згадками, зображення, відповідь, статус доставки
/// та read receipt.
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    required this.showSender,
    required this.onLongPress,
  });

  final ChatMessage message;
  final bool isMine;
  final bool showSender;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = context.watch<ChatProvider>();

    final background = isMine ? scheme.primaryContainer : scheme.surfaceContainerHighest;
    final foreground = isMine ? scheme.onPrimaryContainer : scheme.onSurface;
    final maxWidth = math.min(MediaQuery.of(context).size.width * 0.78, 520.0);

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress, // правий клік на desktop/web
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isMine ? 16 : 4),
              bottomRight: Radius.circular(isMine ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showSender && !isMine)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    message.senderName,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              if (message.replyToId != null) _ReplyPreview(message: message, color: foreground),
              _content(context, provider, foreground),
              const SizedBox(height: 2),
              _footer(context, provider, foreground),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, ChatProvider provider, Color foreground) {
    final theme = Theme.of(context);

    if (message.deleted) {
      return Text(
        'Повідомлення видалено',
        style: theme.textTheme.bodyMedium?.copyWith(
          fontStyle: FontStyle.italic,
          color: foreground.withValues(alpha: 0.6),
        ),
      );
    }

    if (message.isImage && message.imageUrl != null) {
      final url = provider.resolveImageUrl(message.imageUrl!);
      return GestureDetector(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => ImageViewerScreen(url: url)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.network(
            url,
            width: 240,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : const SizedBox(
                    width: 240,
                    height: 160,
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
            errorBuilder: (context, error, stack) => const SizedBox(
              width: 240,
              height: 120,
              child: Center(child: Icon(Icons.broken_image, size: 40)),
            ),
          ),
        ),
      );
    }

    final me = provider.username;
    final spans = splitMentions(message.text).map((part) {
      if (!part.isMention) return TextSpan(text: part.text);
      final isMe = me != null && part.text.substring(1).toLowerCase() == me.toLowerCase();
      return TextSpan(
        text: part.text,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
          backgroundColor: isMe ? theme.colorScheme.tertiaryContainer : null,
        ),
      );
    }).toList();

    return Text.rich(
      TextSpan(style: theme.textTheme.bodyMedium?.copyWith(color: foreground), children: spans),
    );
  }

  Widget _footer(BuildContext context, ChatProvider provider, Color foreground) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall?.copyWith(color: foreground.withValues(alpha: 0.65));

    final children = <Widget>[];
    if (isMine && !message.deleted) {
      final readers = message.readBy.where((id) => id != provider.userId).toList();
      if (readers.isNotEmpty) {
        final names = readers.take(2).map(provider.nameOf).join(', ');
        final extra = readers.length > 2 ? ' +${readers.length - 2}' : '';
        children.add(Text('Прочитано · $names$extra', style: small));
        children.add(const SizedBox(width: 6));
      }
    }
    children.add(Text(formatTime(message.createdAt), style: small));

    if (isMine && !message.deleted) {
      children.add(const SizedBox(width: 4));
      final read = provider.isReadByOthers(message);
      children.add(Icon(
        message.isPending
            ? Icons.schedule
            : read
                ? Icons.done_all
                : Icons.done,
        size: 15,
        color: read ? theme.colorScheme.primary : foreground.withValues(alpha: 0.65),
      ));
    }

    return Row(mainAxisSize: MainAxisSize.min, children: children);
  }
}

class _ReplyPreview extends StatelessWidget {
  const _ReplyPreview({required this.message, required this.color});

  final ChatMessage message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: theme.colorScheme.primary, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message.replyName ?? 'Повідомлення',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            message.replyText ?? '…',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: color.withValues(alpha: 0.8)),
          ),
        ],
      ),
    );
  }
}
