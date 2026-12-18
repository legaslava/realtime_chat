import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/chat_provider.dart';
import 'screens/chat_screen.dart';
import 'screens/login_screen.dart';
import 'screens/rooms_screen.dart';
import 'services/chat_storage.dart';
import 'services/websocket_service.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storage = await HiveChatStorage.open();
  final provider = ChatProvider(transport: WebSocketService(), storage: storage);
  await provider.restore(); // відновлює сесію та історію з локальної бази

  runApp(ChatApp(provider: provider));
}

class ChatApp extends StatelessWidget {
  const ChatApp({super.key, required this.provider});

  final ChatProvider provider;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<ChatProvider>.value(
      value: provider,
      child: MaterialApp(
        title: 'Real-time чат',
        debugShowCheckedModeBanner: false,
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: messengerKey,
        theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
        darkTheme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        builder: (context, child) => NoticeListener(child: child ?? const SizedBox.shrink()),
        home: const AuthGate(),
      ),
    );
  }
}

/// Показує екран входу або список кімнат залежно від наявності сесії.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final hasSession = context.select<ChatProvider, bool>((p) => p.hasSession);
    return hasSession ? const RoomsScreen() : const LoginScreen();
  }
}

/// In-app сповіщення: банер для нових повідомлень, згадок і помилок сервера
/// + повторне підключення, коли застосунок повертається на передній план.
class NoticeListener extends StatefulWidget {
  const NoticeListener({super.key, required this.child});

  final Widget child;

  @override
  State<NoticeListener> createState() => _NoticeListenerState();
}

class _NoticeListenerState extends State<NoticeListener> with WidgetsBindingObserver {
  StreamSubscription<ChatNotice>? _subscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = context.read<ChatProvider>().notices.listen(_show);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) context.read<ChatProvider>().onAppResumed();
  }

  void _show(ChatNotice notice) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    final theme = Theme.of(navigatorKey.currentContext ?? context);
    final isError = notice.kind == NoticeKind.error;
    final isMention = notice.kind == NoticeKind.mention;

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: isError ? theme.colorScheme.error : null,
          duration: const Duration(seconds: 4),
          content: Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline
                    : isMention
                        ? Icons.alternate_email
                        : Icons.notifications_active_outlined,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(notice.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text(notice.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
          action: notice.roomId == null
              ? null
              : SnackBarAction(
                  label: 'Відкрити',
                  onPressed: () => navigatorKey.currentState?.push(
                    MaterialPageRoute(builder: (_) => ChatScreen(roomId: notice.roomId!)),
                  ),
                ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
