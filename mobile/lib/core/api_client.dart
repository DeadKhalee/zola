import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';

class ApiException implements Exception {
  final String code;
  final String message;
  final int status;
  final bool retryable;
  ApiException(this.code, this.message, this.status, this.retryable);
  @override
  String toString() => message;
}

/// Thin client for the Zola API. The access token is identity only; the server decides everything else.
class ApiClient {
  ApiClient._();
  static final instance = ApiClient._();

  Map<String, String> _headers({String? idempotencyKey}) {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    return {
      'content-type': 'application/json',
      if (token != null) 'authorization': 'Bearer $token',
      if (idempotencyKey != null) 'idempotency-key': idempotencyKey,
    };
  }

  Future<dynamic> get(String path) async {
    final r = await http.get(Uri.parse('${AppConfig.apiBaseUrl}$path'), headers: _headers()).timeout(const Duration(seconds: 20));
    return _unwrap(r);
  }

  /// Pass the SAME [idempotencyKey] when retrying the same user intent.
  Future<dynamic> post(String path, [Map<String, dynamic>? body, String? idempotencyKey]) async {
    final r = await http
        .post(Uri.parse('${AppConfig.apiBaseUrl}$path'), headers: _headers(idempotencyKey: idempotencyKey), body: jsonEncode(body ?? {}))
        .timeout(const Duration(seconds: 30));
    return _unwrap(r);
  }

  dynamic _unwrap(http.Response r) {
    final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body);
    if (r.statusCode >= 200 && r.statusCode < 300) return body['data'];
    final e = (body is Map ? body['error'] : null) as Map<String, dynamic>?;
    throw ApiException(e?['code'] ?? 'ERROR', e?['message'] ?? 'Something went wrong.', r.statusCode, e?['retryable'] == true);
  }
}

String friendly(Object e) => e is ApiException
    ? e.message
    : e is TimeoutException
        ? 'The request timed out. Please check your connection and try again.'
        : 'Something went wrong. Please try again.';
