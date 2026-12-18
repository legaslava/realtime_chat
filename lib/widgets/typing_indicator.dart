import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/chat_provider.dart';
import '../utils/format.dart';

/// Рядок «alice друкує…» над полем вводу. Має фіксовану висоту, щоб чат не «стрибав».
class TypingIndicator extends StatelessWidget {
  const TypingIndicator({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context) {
    final names = context.watch<ChatProvider>().typingNames(roomId);
    final theme = Theme.of(context);

    return SizedBox(
      height: 22,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Align(
          alignment: Alignment.centerLeft,
          child: AnimatedOpacity(
            opacity: names.isEmpty ? 0 : 1,
            duration: const Duration(milliseconds: 150),
            child: Text(
              names.isEmpty ? '' : typingLabel(names),
              style: theme.textTheme.bodySmall?.copyWith(
                fontStyle: FontStyle.italic,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
