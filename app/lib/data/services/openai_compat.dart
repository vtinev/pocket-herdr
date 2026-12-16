import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal OpenAI-compatible `/chat/completions` client using `dart:io` `HttpClient`.
/// Works with both local servers (Ollama, LM Studio, Termux, PocketPal on 127.0.0.1)
/// and external providers (OpenAI, OpenRouter, Groq, etc.).
class OpenAiCompatClient {
  OpenAiCompatClient({
    this.timeout = const Duration(seconds: 90),
    this.maxResponseBytes = 256 * 1024,
  });

  final Duration timeout;
  final int maxResponseBytes;

  static Uri _endpoint(String baseUrl, String suffix) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse('$trimmed$suffix');
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw StateError('The base URL must start with http:// or https://');
    }
    return uri;
  }

  /// True when [baseUrl] uses plain HTTP to a host that is not loopback or a private LAN IP.
  static bool isInsecureRemote(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || uri.scheme != 'http') return false;
    final h = uri.host.toLowerCase();
    if (h == 'localhost' || h == '127.0.0.1' || h == '::1') return false;
    if (h.startsWith('10.') || h.startsWith('192.168.')) return false;
    final second = int.tryParse(h.split('.').elementAtOrNull(1) ?? '');
    // 172.16/12 is a LAN; 100.64/10 is carrier-grade NAT (Tailscale), not the rest of 100/8.
    if (second != null) {
      if (h.startsWith('172.') && second >= 16 && second <= 31) return false;
      if (h.startsWith('100.') && second >= 64 && second <= 127) return false;
    }
    return true;
  }

  Future<String> complete({
    required String baseUrl,
    required String model,
    String? token,
    required String system,
    required String user,
  }) async {
    final uri = _endpoint(baseUrl, '/chat/completions');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(uri).timeout(timeout);
      req.headers.contentType = ContentType.json;
      final t = token?.trim();
      if (t != null && t.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $t');
      }
      final payload = utf8.encode(
        jsonEncode({
          'model': model.trim(),
          'messages': [
            if (system.trim().isNotEmpty) {'role': 'system', 'content': system},
            {'role': 'user', 'content': user},
          ],
        }),
      );
      // A length, not chunks: small local servers do not all read chunked bodies.
      req.contentLength = payload.length;
      req.add(payload);
      final resp = await req.close().timeout(timeout);
      final body = await _readCapped(resp).timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw StateError(_errorMessage(resp.statusCode, body));
      }
      final parsed = jsonDecode(body);
      if (parsed is Map<String, Object?>) {
        final choices = parsed['choices'];
        if (choices is List && choices.isNotEmpty) {
          final first = choices.first;
          if (first is Map<String, Object?>) {
            final msg = first['message'];
            if (msg is Map<String, Object?> && msg['content'] is String) {
              return (msg['content']! as String).trim();
            }
          }
        }
      }
      throw StateError('Unexpected response from ${uri.host}.');
    } on TimeoutException {
      throw StateError('Request to ${uri.host} timed out.');
    } on FormatException {
      throw StateError('Unexpected response from ${uri.host}.');
    } on IOException catch (e) {
      throw StateError(_unreachable(uri, e));
    } finally {
      client.close(force: true);
    }
  }

  /// Checks reachability & auth against `GET <baseUrl>/models`.
  Future<void> test({required String baseUrl, String? token}) async {
    final uri = _endpoint(baseUrl, '/models');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 15));
      final t = token?.trim();
      if (t != null && t.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $t');
      }
      final resp = await req.close().timeout(const Duration(seconds: 15));
      final body = await _readCapped(resp).timeout(const Duration(seconds: 15));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw StateError(_errorMessage(resp.statusCode, body));
      }
    } on TimeoutException {
      throw StateError('Timed out connecting to ${uri.host}.');
    } on IOException catch (e) {
      throw StateError(_unreachable(uri, e));
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _readCapped(HttpClientResponse resp) async {
    final bytes = <int>[];
    await for (final chunk in resp) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        bytes.addAll(chunk.take(maxResponseBytes - bytes.length));
        break;
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static String _unreachable(Uri uri, IOException e) {
    final where = '${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
    return switch (e) {
      HandshakeException() => 'Secure connection to $where failed.',
      SocketException() => 'Could not reach $where. Is the server running?',
      _ => '$where closed the connection before answering.',
    };
  }

  String _errorMessage(int status, String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, Object?>) {
        final err = decoded['error'];
        if (err is Map<String, Object?> && err['message'] is String) {
          return 'HTTP $status: ${err['message']}';
        }
        if (err is String && err.isNotEmpty) return 'HTTP $status: $err';
      }
    } on Object {
      // Fall through to plain status.
    }
    return 'HTTP $status';
  }
}
