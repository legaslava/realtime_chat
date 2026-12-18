import 'package:flutter/material.dart';

const List<String> kEmojis = [
  '😀', '😃', '😄', '😁', '😆', '😅', '😂', '🤣',
  '🙂', '😉', '😊', '😇', '🥰', '😍', '🤩', '😘',
  '😋', '😎', '🤓', '🤔', '🤨', '😐', '😴', '🙄',
  '😮', '😢', '😭', '😡', '🤯', '😱', '🥳', '🤗',
  '👍', '👎', '👌', '✌️', '🤞', '👏', '🙌', '🙏',
  '💪', '👀', '🔥', '✨', '💯', '🎉', '❤️', '💔',
  '☀️', '🌙', '⭐', '🌈', '☕', '🍕', '🍔', '🎂',
  '🚀', '💻', '📱', '📷', '🎵', '⚽', '🏆', '✅',
];

/// Панель вибору емодзі під полем вводу.
class EmojiPicker extends StatelessWidget {
  const EmojiPicker({super.key, required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 220,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 48,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
        ),
        itemCount: kEmojis.length,
        itemBuilder: (context, index) {
          final emoji = kEmojis[index];
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onSelected(emoji),
            child: Center(child: Text(emoji, style: const TextStyle(fontSize: 26))),
          );
        },
      ),
    );
  }
}
