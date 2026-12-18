import 'package:flutter_test/flutter_test.dart';
import 'package:realtime_chat/models/room.dart';
import 'package:realtime_chat/services/upload_service.dart';
import 'package:realtime_chat/services/websocket_service.dart';
import 'package:realtime_chat/utils/format.dart';
import 'package:realtime_chat/utils/server_url.dart';

void main() {
  group('typingLabel', () {
    test('один, двоє, кілька', () {
      expect(typingLabel([]), '');
      expect(typingLabel(['alice']), 'alice друкує…');
      expect(typingLabel(['alice', 'bob']), 'alice, bob друкують…');
      expect(typingLabel(['a', 'b', 'c']), 'Кілька людей друкують…');
    });
  });

  group('validateUsername', () {
    test('коректні імена', () {
      expect(validateUsername('alice'), isNull);
      expect(validateUsername('Олексій_1'), isNull);
    });

    test('некоректні імена', () {
      expect(validateUsername(''), isNotNull);
      expect(validateUsername('a'), isNotNull);
      expect(validateUsername('a' * 21), isNotNull);
      expect(validateUsername('іван петренко'), isNotNull); // пробіл ламає @mentions
      expect(validateUsername('bob!'), isNotNull);
    });
  });

  test('validateRoomName', () {
    expect(validateRoomName('a'), isNotNull);
    expect(validateRoomName('ab'), isNull);
    expect(validateRoomName('a' * 41), isNotNull);
  });

  group('дата й час', () {
    test('formatDay: сьогодні, вчора, дата', () {
      final now = DateTime(2026, 11, 21, 12);
      int ms(DateTime d) => d.millisecondsSinceEpoch;
      expect(formatDay(ms(DateTime(2026, 11, 21, 8)), now: now), 'Сьогодні');
      expect(formatDay(ms(DateTime(2026, 11, 20, 23)), now: now), 'Вчора');
      expect(formatDay(ms(DateTime(2026, 11, 5, 9)), now: now), '05.11.2026');
    });

    test('formatTime додає ведучі нулі', () {
      expect(formatTime(DateTime(2026, 1, 1, 7, 5).millisecondsSinceEpoch), '07:05');
    });

    test('isSameDay', () {
      final a = DateTime(2026, 11, 21, 1).millisecondsSinceEpoch;
      final b = DateTime(2026, 11, 21, 23).millisecondsSinceEpoch;
      final c = DateTime(2026, 11, 22, 1).millisecondsSinceEpoch;
      expect(isSameDay(a, b), isTrue);
      expect(isSameDay(a, c), isFalse);
    });
  });

  group('адреса сервера', () {
    test('validateServerUrl', () {
      expect(validateServerUrl('ws://localhost:8080'), isNull);
      expect(validateServerUrl('wss://example.com/chat'), isNull);
      expect(validateServerUrl(''), isNotNull);
      expect(validateServerUrl('http://localhost'), isNotNull);
      expect(validateServerUrl('localhost:8080'), isNotNull);
    });

    test('httpBaseFromWs: ws→http, wss→https, порт зберігається', () {
      expect(UploadService.httpBaseFromWs('ws://localhost:8080').toString(), 'http://localhost:8080');
      expect(UploadService.httpBaseFromWs('wss://chat.example.com').toString(), 'https://chat.example.com');
    });

    test('resolve: відносний шлях → абсолютна адреса', () {
      final base = Uri.parse('http://localhost:8080');
      expect(UploadService.resolve(base, '/uploads/a.png'), 'http://localhost:8080/uploads/a.png');
      expect(UploadService.resolve(base, 'https://cdn.x/a.png'), 'https://cdn.x/a.png');
    });

    test('uploadFilename підставляє допустиме розширення', () {
      expect(uploadFilename('photo.PNG'), 'photo.PNG');
      expect(uploadFilename('image.heic'), 'photo.jpg');
      expect(uploadFilename('blob'), 'photo.jpg');
    });
  });

  test('WebSocketService.backoffFor: 1, 2, 4, 8, 16, потім не більше 30 с', () {
    final service = WebSocketService();
    final seconds = [for (var i = 0; i < 8; i++) service.backoffFor(i).inSeconds];
    expect(seconds, [1, 2, 4, 8, 16, 30, 30, 30]);
    service.dispose();
  });

  group('Room', () {
    test('JSON туди й назад, isMember, withoutMember', () {
      final room = Room.fromJson({
        'id': 'r1',
        'name': 'dev',
        'isPrivate': true,
        'ownerId': 'u1',
        'members': ['u1', 'u2'],
        'createdAt': 5,
      });
      expect(room.isPrivate, isTrue);
      expect(room.isMember('u2'), isTrue);

      final restored = Room.fromJson(room.toJson());
      expect(restored.members, ['u1', 'u2']);
      expect(room.withoutMember('u2').isMember('u2'), isFalse);
    });
  });
}
