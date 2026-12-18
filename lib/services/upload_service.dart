import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class UploadException implements Exception {
  UploadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Завантаження зображень на сервер по HTTP (POST /upload).
/// Після успіху клієнт повідомляє кімнату через WebSocket (повідомлення kind: image).
class UploadService {
  UploadService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Перетворює адресу WebSocket-сервера на HTTP-адресу того ж сервера.
  static Uri httpBaseFromWs(String wsUrl) {
    final uri = Uri.parse(wsUrl);
    final scheme = uri.scheme == 'wss' ? 'https' : 'http';
    return Uri(scheme: scheme, host: uri.host, port: uri.hasPort ? uri.port : null);
  }

  /// Повертає відносний шлях, наприклад `/uploads/abc.png`.
  Future<String> uploadImage({
    required Uri base,
    required Uint8List bytes,
    required String filename,
  }) async {
    try {
      final response = await _client
          .post(
            base.resolve('/upload'),
            headers: {'X-Filename': filename, 'Content-Type': 'application/octet-stream'},
            body: bytes,
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 201) {
        String message = 'Помилка завантаження (${response.statusCode})';
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
          message = (body['error'] as String?) ?? message;
        } catch (_) {}
        throw UploadException(message);
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      return body['url'] as String;
    } on UploadException {
      rethrow;
    } catch (_) {
      throw UploadException('Не вдалося завантажити зображення. Перевірте зʼєднання.');
    }
  }

  /// Абсолютна адреса зображення з урахуванням відносного шляху.
  static String resolve(Uri base, String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    return base.resolve(path).toString();
  }
}
