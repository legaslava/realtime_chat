import 'package:flutter_test/flutter_test.dart';
import 'package:realtime_chat/models/chat_message.dart';
import 'package:realtime_chat/models/chat_user.dart';
import 'package:realtime_chat/providers/chat_provider.dart';

import 'helpers.dart';

void main() {
  group('Підключення', () {
    test('login підключається до сервера і надсилає hello після зʼєднання', () async {
      final h = await Harness.start(welcome: false);
      expect(h.transport.connectedTo.toString(), 'ws://localhost:8080');
      final hello = h.transport.sentOfType('hello').single;
      expect(hello['userId'], 'id1');
      expect(hello['username'], 'me');
      expect(h.provider.isConnected, isFalse); // чекаємо welcome
    });

    test('welcome заповнює кімнати та presence', () async {
      final h = await Harness.start();
      expect(h.provider.isConnected, isTrue);
      expect(h.provider.joinedRooms.map((r) => r.id), ['general']);
      expect(h.provider.availableRooms.map((r) => r.id), ['random']);
      expect(h.provider.isOnline('u2'), isTrue);

      await h.emit({'type': 'presence', 'userId': 'u2', 'username': 'bob', 'online': false, 'lastSeen': 1});
      expect(h.provider.isOnline('u2'), isFalse);
    });

    test('розрив зʼєднання змінює статус', () async {
      final h = await Harness.start();
      h.transport.emitStatus(ConnectionStatus.reconnecting);
      await flush();
      expect(h.provider.status, ConnectionStatus.reconnecting);
      expect(h.provider.isConnected, isFalse);
    });

    test('onAppResumed викликає reconnect, якщо зʼєднання немає', () async {
      final h = await Harness.start();
      h.provider.onAppResumed();
      expect(h.transport.reconnectCalls, 0);

      h.transport.emitStatus(ConnectionStatus.disconnected);
      await flush();
      h.provider.onAppResumed();
      expect(h.transport.reconnectCalls, 1);
    });
  });

  group('Повідомлення, непрочитані та read receipts', () {
    test('нове повідомлення збільшує бейдж і показує сповіщення зі згадкою', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(text: 'Привіт @me'));

      expect(h.provider.unreadCount('general'), 1);
      expect(h.provider.totalUnread, 1);
      expect(h.notices.single.kind, NoticeKind.mention);
      expect(h.notices.single.roomId, 'general');
    });

    test('звичайне повідомлення дає сповіщення типу message', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(text: 'без згадок'));
      expect(h.notices.single.kind, NoticeKind.message);
    });

    test('відкрита кімната: прочитано одразу, без сповіщення', () async {
      final h = await Harness.start();
      h.provider.setActiveRoom('general');
      await h.emit(Harness.messageEvent(id: 'm2'));

      expect(h.provider.unreadCount('general'), 0);
      expect(h.notices, isEmpty);
      final read = h.transport.sentOfType('read').single;
      expect(read['roomId'], 'general');
      expect(read['messageIds'], ['m2']);
    });

    test('markRoomRead скидає бейдж і надсилає read receipt', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1'));
      expect(h.provider.unreadCount('general'), 1);

      h.provider.markRoomRead('general');
      expect(h.provider.unreadCount('general'), 0);
      expect(h.transport.sentOfType('read').single['messageIds'], ['m1']);
    });

    test('read-подія від іншого користувача позначає моє повідомлення прочитаним', () async {
      final h = await Harness.start();
      final message = h.provider.sendText('general', 'Привіт')!;
      await h.emit(Harness.messageEvent(id: message.id, senderId: 'id1', senderName: 'me', text: 'Привіт'));
      expect(h.provider.isReadByOthers(h.provider.messagesOf('general').single), isFalse);

      await h.emit({
        'type': 'read',
        'roomId': 'general',
        'userId': 'u2',
        'username': 'bob',
        'messageIds': [message.id],
      });
      expect(h.provider.isReadByOthers(h.provider.messagesOf('general').single), isTrue);
    });

    test('deleted-подія очищає повідомлення', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1', text: 'секрет'));
      await h.emit({'type': 'deleted', 'roomId': 'general', 'messageId': 'm1'});

      final m = h.provider.messagesOf('general').single;
      expect(m.deleted, isTrue);
      expect(m.text, isEmpty);
    });

    test('history зливається без дублікатів, readBy обʼєднується', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1', readBy: ['u2']));
      await h.emit({
        'type': 'history',
        'roomId': 'general',
        'messages': [
          (Harness.messageEvent(id: 'm1', readBy: ['u3'])['message']),
          (Harness.messageEvent(id: 'm0', createdAt: 100)['message']),
        ],
      });

      final list = h.provider.messagesOf('general');
      expect(list.map((m) => m.id), ['m0', 'm1']); // впорядковано за часом
      expect(list.last.readBy.toSet(), {'u2', 'u3'});
    });
  });

  group('Offline-режим та синхронізація', () {
    test('повідомлення без зʼєднання лишається pending і йде після reconnect', () async {
      final h = await Harness.start(welcome: false);
      final message = h.provider.sendText('general', 'офлайн-повідомлення')!;

      expect(message.isPending, isTrue);
      expect(h.provider.pendingCount, 1);
      expect(h.transport.sentOfType('message'), isEmpty);

      // Сервер відповів welcome → черга відправляється
      await h.emit(Harness.welcomeEvent());
      final sent = h.transport.sentOfType('message').single;
      expect(sent['id'], message.id);
      expect(sent['text'], 'офлайн-повідомлення');

      // Підтвердження від сервера (echo) → статус sent
      await h.emit(Harness.messageEvent(
        id: message.id,
        senderId: 'id1',
        senderName: 'me',
        text: 'офлайн-повідомлення',
      ));
      expect(h.provider.pendingCount, 0);
      expect(h.provider.messagesOf('general').single.isPending, isFalse);
    });

    test('повідомлення зберігаються локально і відновлюються після перезапуску', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1', text: 'з сервера'));
      h.provider.sendText('general', 'моє', replyTo: null);

      expect(h.storage.loadMessages().length, 2);
      expect(h.storage.loadRooms().length, 2);

      // «Перезапуск»: нові провайдер і транспорт, те саме сховище
      final restarted = await Harness.start(storage: h.storage, welcome: false, restore: true);
      expect(restarted.provider.hasSession, isTrue);
      expect(restarted.provider.messagesOf('general').length, 2);
      expect(restarted.provider.joinedRooms.map((r) => r.id), ['general']);
    });

    test('після reconnect непідтверджені read receipts відправляються', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1'));

      h.transport.emitStatus(ConnectionStatus.disconnected);
      await flush();
      h.provider.markRoomRead('general'); // офлайн
      expect(h.transport.sentOfType('read'), isEmpty);

      h.transport.emitStatus(ConnectionStatus.connected);
      await flush();
      await h.emit(Harness.welcomeEvent());
      expect(h.transport.sentOfType('read').single['messageIds'], ['m1']);
    });
  });

  group('Відправка, reply, delete', () {
    test('sendText створює pending-повідомлення зі згадкою та reply-превʼю', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1', text: 'оригінал'));
      final original = h.provider.messageById('general', 'm1')!;

      final reply = h.provider.sendText('general', '  @bob відповідь  ', replyTo: original)!;
      expect(reply.text, '@bob відповідь');
      expect(reply.replyToId, 'm1');
      expect(reply.replyName, 'bob');
      expect(reply.replyText, 'оригінал');

      final sent = h.transport.sentOfType('message').single;
      expect(sent['replyToId'], 'm1');
    });

    test('порожнє повідомлення не відправляється', () async {
      final h = await Harness.start();
      expect(h.provider.sendText('general', '   '), isNull);
      expect(h.transport.sentOfType('message'), isEmpty);
    });

    test('deleteMessage: pending видаляється локально, sent — через сервер', () async {
      final h = await Harness.start(welcome: false);
      final pending = h.provider.sendText('general', 'ще не відправлено')!;
      expect(h.provider.deleteMessage(pending), isTrue);
      expect(h.provider.messagesOf('general'), isEmpty);
      expect(h.storage.loadMessages(), isEmpty);

      await h.emit(Harness.welcomeEvent());
      final sent = h.provider.sendText('general', 'відправлено')!;
      await h.emit(Harness.messageEvent(id: sent.id, senderId: 'id1', senderName: 'me', text: 'відправлено'));
      final confirmed = h.provider.messageById('general', sent.id)!;

      expect(h.provider.deleteMessage(confirmed), isTrue);
      expect(h.transport.sentOfType('delete').single['messageId'], sent.id);
    });

    test('чуже повідомлення видалити не можна', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1'));
      expect(h.provider.deleteMessage(h.provider.messageById('general', 'm1')!), isFalse);
      expect(h.transport.sentOfType('delete'), isEmpty);
    });
  });

  group('Typing', () {
    test('typing від іншого показується й зникає', () async {
      final h = await Harness.start();
      await h.emit({'type': 'typing', 'roomId': 'general', 'userId': 'u2', 'username': 'bob', 'isTyping': true});
      expect(h.provider.typingNames('general'), ['bob']);

      await h.emit({'type': 'typing', 'roomId': 'general', 'userId': 'u2', 'username': 'bob', 'isTyping': false});
      expect(h.provider.typingNames('general'), isEmpty);
    });

    test('notifyTyping надсилає typing один раз, stopTyping — завершення', () async {
      final h = await Harness.start();
      h.provider.notifyTyping('general');
      h.provider.notifyTyping('general');
      h.provider.stopTyping('general');

      final events = h.transport.sentOfType('typing').map((m) => m['isTyping']).toList();
      expect(events, [true, false]);
    });
  });

  group('Кімнати', () {
    test('create/join/leave/invite надсилають команди', () async {
      final h = await Harness.start();
      expect(h.provider.createRoom('  нова  ', isPrivate: true), isTrue);
      expect(h.provider.joinRoom('random'), isTrue);
      expect(h.provider.leaveRoom('general'), isTrue);
      expect(h.provider.invite('general', ' bob '), isTrue);

      final create = h.transport.sentOfType('create_room').single;
      expect(create['name'], 'нова');
      expect(create['isPrivate'], isTrue);
      expect(h.transport.sentOfType('join').single['roomId'], 'random');
      expect(h.transport.sentOfType('leave').single['roomId'], 'general');
      expect(h.transport.sentOfType('invite').single['username'], 'bob');
    });

    test('без зʼєднання команди повертають false', () async {
      final h = await Harness.start();
      h.transport.emitStatus(ConnectionStatus.disconnected);
      await flush();
      expect(h.provider.createRoom('x', isPrivate: false), isFalse);
      expect(h.provider.joinRoom('random'), isFalse);
    });

    test('left видаляє локальну історію кімнати', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1'));
      expect(h.storage.loadMessages(), isNotEmpty);

      await h.emit({'type': 'left', 'roomId': 'general'});
      expect(h.provider.joinedRooms, isEmpty);
      expect(h.provider.messagesOf('general'), isEmpty);
      expect(h.storage.loadMessages(), isEmpty);
      expect(h.provider.availableRooms.map((r) => r.id), contains('general'));
    });

    test('приватна кімната зникає зі списку після left', () async {
      final h = await Harness.start();
      await h.emit({
        'type': 'room',
        'room': {
          'id': 'p1',
          'name': 'secret',
          'isPrivate': true,
          'ownerId': 'id1',
          'members': ['id1'],
          'createdAt': 1,
        },
      });
      expect(h.provider.joinedRooms.map((r) => r.id), contains('p1'));

      await h.emit({'type': 'left', 'roomId': 'p1'});
      expect(h.provider.roomById('p1'), isNull);
    });

    test('membersOf повертає учасників без мене (для @mentions)', () async {
      final h = await Harness.start();
      expect(h.provider.membersOf('general').map((ChatUser u) => u.username), ['bob']);
    });
  });

  group('Пошук', () {
    test('шукає за текстом та автором, ігнорує видалені й чужі кімнати', () async {
      final h = await Harness.start();
      await h.emit(Harness.messageEvent(id: 'm1', text: 'Flutter чудовий', createdAt: 100));
      await h.emit(Harness.messageEvent(id: 'm2', text: 'другий FLUTTER', createdAt: 200));
      await h.emit(Harness.messageEvent(id: 'm3', text: 'інше', createdAt: 300));
      await h.emit(Harness.messageEvent(id: 'm4', roomId: 'random', text: 'flutter в чужій кімнаті'));
      await h.emit({'type': 'deleted', 'roomId': 'general', 'messageId': 'm2'});

      final byText = h.provider.search('flutter');
      expect(byText.map((m) => m.id), ['m1']); // m2 видалено, random — не моя кімната

      final byAuthor = h.provider.search('BOB');
      expect(byAuthor.map((m) => m.id), ['m3', 'm1']); // новіші першими

      expect(h.provider.search('  '), isEmpty);
      expect(h.provider.search('flutter', roomId: 'random'), isEmpty);
    });
  });

  test('ChatMessage.pending → sent після echo, статус зберігається в JSON', () {
    const pending = ChatMessage(
      id: 'a',
      roomId: 'r',
      senderId: 's',
      senderName: 'n',
      createdAt: 1,
      text: 't',
      status: DeliveryStatus.pending,
    );
    final restored = ChatMessage.fromJson(pending.toJson());
    expect(restored.isPending, isTrue);
    expect(pending.copyWith(status: DeliveryStatus.sent).isPending, isFalse);
  });
}
