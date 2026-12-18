import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_user.dart';
import '../providers/chat_provider.dart';

/// Маленький індикатор статусу зʼєднання для AppBar: ● Онлайн / Підключення…
class ConnectionDot extends StatelessWidget {
  const ConnectionDot({super.key});

  @override
  Widget build(BuildContext context) {
    final status = context.select<ChatProvider, ConnectionStatus>((p) => p.status);
    final welcomed = context.select<ChatProvider, bool>((p) => p.isConnected);

    final (Color color, String label) = switch (status) {
      ConnectionStatus.connected when welcomed => (Colors.green, 'Онлайн'),
      ConnectionStatus.connected => (Colors.orange, 'Вхід…'),
      ConnectionStatus.connecting => (Colors.orange, 'Підключення…'),
      ConnectionStatus.reconnecting => (Colors.orange, 'Перепідключення…'),
      ConnectionStatus.disconnected => (Colors.red, 'Офлайн'),
    };

    return Tooltip(
      message: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}

/// Смуга під AppBar, коли зʼєднання немає: пояснює режим offline і дає кнопку «Спробувати».
class ConnectionBanner extends StatelessWidget {
  const ConnectionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    if (provider.isConnected) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final connecting = provider.status == ConnectionStatus.connecting ||
        provider.status == ConnectionStatus.connected;
    final pending = provider.pendingCount;

    String text;
    if (connecting) {
      text = 'Підключення до сервера…';
    } else if (provider.status == ConnectionStatus.reconnecting) {
      text = 'Зʼєднання втрачено. Спроба ${provider.reconnectAttempt}…';
    } else {
      text = 'Немає зʼєднання з сервером';
    }
    if (pending > 0) text += ' · у черзі: $pending';

    return Material(
      color: theme.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            if (connecting || provider.status == ConnectionStatus.reconnecting)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.cloud_off, size: 16, color: theme.colorScheme.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: provider.reconnectNow,
              child: const Text('Спробувати'),
            ),
          ],
        ),
      ),
    );
  }
}
