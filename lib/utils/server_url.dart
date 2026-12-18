import 'package:flutter/foundation.dart';

/// Адреса сервера за замовчуванням залежно від платформи.
/// Android-емулятор бачить комп'ютер за адресою 10.0.2.2.
String defaultServerUrl() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'ws://10.0.2.2:8080';
  }
  return 'ws://localhost:8080';
}

String? validateServerUrl(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return 'Введіть адресу сервера';
  final uri = Uri.tryParse(text);
  if (uri == null || !(uri.scheme == 'ws' || uri.scheme == 'wss') || uri.host.isEmpty) {
    return 'Адреса має починатися з ws:// або wss://';
  }
  return null;
}

/// Розширення файлу для upload: сервер приймає png, jpg, jpeg, gif, webp.
String uploadFilename(String name) {
  final lower = name.toLowerCase();
  const allowed = ['.png', '.jpg', '.jpeg', '.gif', '.webp'];
  for (final ext in allowed) {
    if (lower.endsWith(ext)) return name;
  }
  return 'photo.jpg';
}
