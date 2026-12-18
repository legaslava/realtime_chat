import 'package:flutter_test/flutter_test.dart';
import 'package:realtime_chat/utils/mentions.dart';

void main() {
  group('splitMentions', () {
    test('виділяє згадки серед звичайного тексту', () {
      final parts = splitMentions('Привіт @alice і @bob_2!');
      expect(parts.map((p) => p.text).toList(), ['Привіт ', '@alice', ' і ', '@bob_2', '!']);
      expect(parts.where((p) => p.isMention).length, 2);
    });

    test('текст без згадок — одна частина', () {
      final parts = splitMentions('просто текст');
      expect(parts.length, 1);
      expect(parts.single.isMention, isFalse);
    });

    test('підтримує кирилицю', () {
      final parts = splitMentions('Дякую @Олексій');
      expect(parts.last.text, '@Олексій');
      expect(parts.last.isMention, isTrue);
    });

    test('одна літера після @ — не згадка', () {
      expect(splitMentions('@a').every((p) => !p.isMention), isTrue);
    });
  });

  group('extractMentions / mentionsUser', () {
    test('імена в нижньому регістрі без дублікатів', () {
      expect(extractMentions('@Alice @alice @Bob'), {'alice', 'bob'});
    });

    test('mentionsUser не залежить від регістру', () {
      expect(mentionsUser('Привіт @ALICE', 'alice'), isTrue);
      expect(mentionsUser('Привіт @alice2', 'alice'), isFalse);
      expect(mentionsUser('без згадок', 'alice'), isFalse);
    });
  });

  group('activeMentionQuery', () {
    test('повертає префікс після @', () {
      expect(activeMentionQuery('Привіт @al', 10), 'al');
      expect(activeMentionQuery('@', 1), '');
      expect(activeMentionQuery('@bob', 4), 'bob');
    });

    test('null, якщо курсор не в згадці', () {
      expect(activeMentionQuery('Привіт', 6), isNull);
      expect(activeMentionQuery('пошта a@b', 9), isNull); // @ не на початку слова
      expect(activeMentionQuery('@bob hello', 10), isNull); // після пробілу згадка закінчилась
    });
  });

  test('applyMention підставляє імʼя та ставить курсор після нього', () {
    final result = applyMention('Привіт @al', 10, 'alice');
    expect(result.text, 'Привіт @alice ');
    expect(result.cursor, result.text.length);
  });

  test('applyMention посеред тексту', () {
    final result = applyMention('hi @b there', 5, 'bob');
    expect(result.text, 'hi @bob  there');
    expect(result.cursor, 8);
  });
}
