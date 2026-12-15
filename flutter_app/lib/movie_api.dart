import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'language.dart';

const configuredOrigin = String.fromEnvironment('API_ORIGIN');
final origin = Uri.parse(
  kIsWeb
      ? Uri.base.origin
      : configuredOrigin.isNotEmpty
      ? configuredOrigin
      : defaultTargetPlatform == TargetPlatform.iOS
      ? 'http://127.0.0.1:5001'
      : 'http://10.0.2.2:5001',
);

class MovieApi {
  MovieApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? _cookie;
  String? _csrf;

  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, Object?>? data,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final request = http.Request(
      method,
      (kIsWeb ? Uri(path: path) : origin.resolve(path)).replace(
        queryParameters: {'lang': cinemaLanguage, ...?query},
      ),
    )..headers['Accept'] = 'application/json';
    if (data != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(data);
    }
    return _send(request, timeout);
  }

  void close() => _client.close();

  Future<Map<String, dynamic>> _send(
    http.Request request,
    Duration timeout,
  ) async {
    if (!kIsWeb && _cookie != null) request.headers['Cookie'] = _cookie!;
    if (_csrf != null && request.method != 'GET') {
      request.headers['X-CSRFToken'] = _csrf!;
    }
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
    final cookie = response.headers['set-cookie'];
    if (!kIsWeb && cookie != null) {
      final value = cookie.split(';').first;
      _cookie = value.endsWith('=') ? null : value;
    }

    final result = jsonDecode(utf8.decode(response.bodyBytes));
    if (result is! Map<String, dynamic>) {
      throw FormatException('Unexpected server response');
    }
    if (result['csrf_token'] case final String csrf) _csrf = csrf;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MovieApiError(
        (result['error'] ?? result['detail'])?.toString() ?? 'Server error',
      );
    }
    return result;
  }
}

class MovieApiError implements Exception {
  MovieApiError(this.message);
  final String message;
}

String errorMessage(Object error) => error is MovieApiError
    ? error.message
    : tr('Сервертэй холбогдож чадсангүй. Дахин оролдоно уу.');
