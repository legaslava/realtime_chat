/// Підтримка згадок @username.
final RegExp _mentionRegExp = RegExp(r'@([\p{L}\p{N}_]{2,20})', unicode: true);

class TextPart {
  const TextPart(this.text, {this.isMention = false});

  final String text;
  final bool isMention;
}

/// Розбиває текст на звичайні фрагменти та згадки (для підсвічування).
List<TextPart> splitMentions(String text) {
  final parts = <TextPart>[];
  var last = 0;
  for (final match in _mentionRegExp.allMatches(text)) {
    if (match.start > last) parts.add(TextPart(text.substring(last, match.start)));
    parts.add(TextPart(match.group(0)!, isMention: true));
    last = match.end;
  }
  if (last < text.length) parts.add(TextPart(text.substring(last)));
  return parts;
}

/// Імена (у нижньому регістрі), згадані в тексті.
Set<String> extractMentions(String text) =>
    _mentionRegExp.allMatches(text).map((m) => m.group(1)!.toLowerCase()).toSet();

bool mentionsUser(String text, String username) =>
    extractMentions(text).contains(username.toLowerCase());

/// Якщо курсор стоїть одразу після «@префікс», повертає префікс (може бути порожнім).
String? activeMentionQuery(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  final before = text.substring(0, cursor);
  final at = before.lastIndexOf('@');
  if (at == -1) return null;
  if (at > 0 && !RegExp(r'\s').hasMatch(before[at - 1])) return null;
  final query = before.substring(at + 1);
  if (RegExp(r'[^\p{L}\p{N}_]', unicode: true).hasMatch(query)) return null;
  return query;
}

class MentionResult {
  const MentionResult(this.text, this.cursor);

  final String text;
  final int cursor;
}

/// Підставляє [username] замість «@префікс» перед курсором.
MentionResult applyMention(String text, int cursor, String username) {
  final before = text.substring(0, cursor);
  final at = before.lastIndexOf('@');
  final insert = '@$username ';
  final newText = text.replaceRange(at, cursor, insert);
  return MentionResult(newText, at + insert.length);
}
