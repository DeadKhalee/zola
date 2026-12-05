import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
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

  Uri _uri(String path) {
    final base = Uri.parse(AppConfig.apiBaseUrl);
    final host = kIsWeb && base.host.toLowerCase() == 'localhost'
        ? '127.0.0.1'
        : base.host;
    final endpoint = Uri.parse(path.startsWith('/') ? path : '/' + path);
    final prefix = base.path.replaceFirst(RegExp(r'/+$'), '');
    return base.replace(
      host: host,
      path: prefix + endpoint.path,
      query: endpoint.hasQuery ? endpoint.query : null,
      fragment: endpoint.hasFragment ? endpoint.fragment : null,
    );
  }

  Future<dynamic> get(String path) async {
    final response = await http
        .get(_uri(path), headers: _headers())
        .timeout(const Duration(seconds: 20));
    return _unwrap(response);
  }

  /// Pass the SAME [idempotencyKey] when retrying the same user intent.
  Future<dynamic> post(
    String path, [
    Map<String, dynamic>? body,
    String? idempotencyKey,
  ]) async {
    final response = await http
        .post(
          _uri(path),
          headers: _headers(idempotencyKey: idempotencyKey),
          body: jsonEncode(body ?? {}),
        )
        .timeout(const Duration(seconds: 30));
    return _unwrap(response);
  }

  Future<dynamic> patch(String path, Map<String, dynamic> body) async {
    final response = await http
        .patch(
          _uri(path),
          headers: _headers(),
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 30));
    return _unwrap(response);
  }

  dynamic _unwrap(http.Response response) {
    dynamic body;
    try {
      body = response.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
    } on FormatException {
      throw ApiException(
        'INVALID_RESPONSE',
        'The Zola service returned an unreadable response. Please try again.',
        response.statusCode,
        response.statusCode >= 500,
      );
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return body is Map ? body['data'] : body;
    }

    final error = body is Map ? body['error'] : null;
    final errorMap = error is Map ? error : null;
    throw ApiException(
      errorMap?['code']?.toString() ?? 'ERROR',
      errorMap?['message']?.toString() ?? 'Something went wrong.',
      response.statusCode,
      errorMap?['retryable'] == true,
    );
  }
}

String friendly(Object error) {
  if (error is ApiException) return error.message;
  if (error is TimeoutException) {
    return 'The Zola API did not respond at ' +
        AppConfig.apiBaseUrl +
        '. Check that the API container is running, then retry.';
  }
  if (error is http.ClientException) {
    return 'Could not connect to the Zola API at ' +
        AppConfig.apiBaseUrl +
        '. Check the API address and that Docker is running.';
  }
  return 'Could not load your Zola account. Please try again.';
}
