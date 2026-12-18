# Real-time чат (Flutter + WebSocket)

Чат у реальному часі: кімнати, typing indicator, read receipts, online/offline статус,
зображення, reply, delete, згадки @username, пошук, локальна історія та offline-режим із синхронізацією.

Проєкт складається з двох частин:

- `lib/`, `test/`, `pubspec.yaml` — Flutter-застосунок;
- `server/` — власний WebSocket-сервер (Node.js, **без залежностей**) + HTTP upload зображень.

> Чому власний сервер. Публічний `wss://echo.websocket.org` лише повертає надіслане назад:
> на ньому не працюють кімнати, typing, read receipts і presence. Тому в проєкті є свій сервер.
> Транспорт можна перевірити й на echo-сервері: вкажіть його адресу на екрані входу — зʼєднання
> встановиться, але повний вхід («Онлайн») не завершиться, бо echo не відповідає на `hello`.

## Швидкий старт

### 1. Сервер (потрібен Node.js 18+)

```bash
cd server
node server.js          # слухає ws://localhost:8080
npm test                # тести сервера (Node 22+)
```

Сервер виводить також адреси у локальній мережі (`ws://192.168.x.x:8080`) — їх вводять на телефоні.

### 2. Застосунок

```bash
flutter create . --platforms=windows,web,android
flutter pub get
flutter run -d edge       # або: flutter run -d windows
flutter test
```

Адреса сервера вводиться на екрані входу:

| Де запущено застосунок | Адреса |
|---|---|
| Edge / Windows | `ws://localhost:8080` |
| Android-емулятор | `ws://10.0.2.2:8080` |
| Телефон у тій самій Wi-Fi мережі | `ws://<IP комп'ютера>:8080` |

Щоб перевірити чат наживо, відкрийте **два вікна** (наприклад, Edge і Windows, або два браузери)
і увійдіть під різними іменами.

Для Android-релізу додайте в `android/app/src/main/AndroidManifest.xml`:
`<uses-permission android:name="android.permission.INTERNET"/>` і для HTTP (не HTTPS) сервера
`android:usesCleartextTraffic="true"` у `<application>`.

## Відповідність вимогам

| Вимога | Реалізація |
|---|---|
| Підключення до WebSocket | `WebSocketService` (`web_socket_channel`) |
| Auto-reconnect | Exponential backoff 1→2→4→8→16→30 с, heartbeat ping/pong, повторне підключення при поверненні в застосунок |
| Connection status indicator | `ConnectionDot` в AppBar + `ConnectionBanner` (спроба N, кнопка «Спробувати», кількість повідомлень у черзі) |
| Real-time повідомлення | JSON-протокол поверх WebSocket (нижче) |
| Typing indicator | `typing` події, «alice друкує…» у заголовку, над полем вводу і в списку кімнат |
| Read receipts | `read` події; ✓ відправлено, ✓✓ прочитано + «Прочитано · імʼя» |
| Online/Offline | `presence` події, зелена/сіра цятка, лічильник онлайн у кімнаті |
| Список кімнат, join/leave | `RoomsScreen`, `join` / `leave` |
| Create private/public | Діалог створення; приватні — лише за запрошенням (`invite`), іншим не видно |
| Текст, емодзі | `EmojiPicker` (64 емодзі), вставка в позицію курсора |
| Зображення | HTTP `POST /upload` → повідомлення `kind: image` через WebSocket, перегляд на весь екран |
| Reply / Delete | Довге натискання (або права кнопка миші) на повідомленні; delete лише своїх |
| Notifications | In-app банери (нове повідомлення, згадка) з кнопкою «Відкрити» |
| Badge непрочитаних | На кімнаті, а також загальний у заголовку |
| Message persistence | Hive (працює на Android/iOS/Windows/web) — профіль, кімнати, повідомлення |
| Offline mode з sync | Повідомлення в офлайні зберігаються як `pending` (⏱), після reconnect відправляються; сервер віддає історію, клієнт зливає її без дублікатів |
| Mentions | `@імʼя`: підсвічування, автодоповнення учасників кімнати, сповіщення «вас згадали» |
| Message search | Пошук у локальній базі за текстом/автором: по всіх кімнатах і в межах однієї |

## Протокол WebSocket (JSON)

Клієнт → сервер: `hello`, `create_room`, `join`, `leave`, `invite`, `message`, `typing`, `read`, `delete`, `sync`, `ping`.
Сервер → клієнт: `welcome`, `room`, `left`, `presence`, `history`, `message`, `typing`, `read`, `deleted`, `error`, `pong`.

Повідомлення мають клієнтський UUID: сервер ігнорує дублікати, тому повторна відправка
після reconnect безпечна. Відправник отримує своє повідомлення назад — це підтвердження доставки.

## Структура

```
server/
  server.js      кімнати, presence, typing, read, delete, HTTP upload
  ws.js          мінімальна реалізація WebSocket (RFC 6455) без залежностей
  test.js        інтеграційні тести протоколу (node --test)
lib/
  main.dart                    вхід, AuthGate, in-app сповіщення
  models/                      ChatMessage, Room, ChatUser
  services/
    websocket_service.dart     транспорт, reconnect, heartbeat
    chat_storage.dart          Hive-сховище (+ in-memory для тестів)
    upload_service.dart        HTTP upload
  providers/chat_provider.dart стан: кімнати, повідомлення, typing, presence, outbox, пошук
  screens/                     login, rooms, chat, search
  widgets/                     bubble, input, emoji, typing, banner, avatar, viewer
  utils/                       mentions, format, server_url
test/                          провайдер (через FakeTransport), mentions, format
```

## Обмеження

- **Push-сповіщення** реалізовані як in-app банери. Системні push у фоні/закритому застосунку
  потребують FCM/APNs або `flutter_local_notifications` та налаштування кожної платформи.
- **Зображення** надсилаються лише онлайн (спочатку upload, потім повідомлення); текст працює і офлайн.
- Сервер зберігає дані **в памʼяті** (останні 500 повідомлень на кімнату) і втрачає їх при перезапуску;
  клієнти при цьому зберігають свою локальну історію. Для продакшену потрібна БД та автентифікація.
- Пошук працює по локальній базі, тобто по повідомленнях, які пристрій уже отримав.
