String _two(int n) => n.toString().padLeft(2, '0');

/// Час повідомлення: «14:05».
String formatTime(int millis) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// Заголовок дня: «Сьогодні», «Вчора» або «21.11.2026».
String formatDay(int millis, {DateTime? now}) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  final today = now ?? DateTime.now();
  final a = DateTime(d.year, d.month, d.day);
  final b = DateTime(today.year, today.month, today.day);
  final diff = b.difference(a).inDays;
  if (diff == 0) return 'Сьогодні';
  if (diff == 1) return 'Вчора';
  return '${_two(d.day)}.${_two(d.month)}.${d.year}';
}

bool isSameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a);
  final y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// «alice друкує…», «alice, bob друкують…», «Кілька людей друкують…».
String typingLabel(List<String> names) {
  if (names.isEmpty) return '';
  if (names.length == 1) return '${names.first} друкує…';
  if (names.length == 2) return '${names[0]}, ${names[1]} друкують…';
  return 'Кілька людей друкують…';
}

/// Валідація імені користувача: літери, цифри, «_», 2–20 символів (без пробілів,
/// щоб працювали згадки @username).
String? validateUsername(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return 'Введіть імʼя';
  if (text.length < 2) return 'Мінімум 2 символи';
  if (text.length > 20) return 'Максимум 20 символів';
  if (!RegExp(r'^[\p{L}\p{N}_]+$', unicode: true).hasMatch(text)) {
    return 'Лише літери, цифри та «_» (без пробілів)';
  }
  return null;
}

String? validateRoomName(String? value) {
  final text = (value ?? '').trim();
  if (text.length < 2) return 'Мінімум 2 символи';
  if (text.length > 40) return 'Максимум 40 символів';
  return null;
}
