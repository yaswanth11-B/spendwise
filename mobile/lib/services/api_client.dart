import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'api_config.dart';

class ApiException implements Exception {
  const ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

class ApiClient {
  ApiClient({HttpClient? client, String? baseUrl})
      : _client = client ?? HttpClient(),
        _timeout = const Duration(seconds: 15),
        _baseUri = _validatedBaseUri(baseUrl ?? ApiConfig.baseUrl) {
    _client.connectionTimeout = _timeout;
  }

  final HttpClient _client;
  final Duration _timeout;
  final Uri _baseUri;

  static Uri _validatedBaseUri(String value) {
    final uri = Uri.tryParse(value);
    final localDevelopmentHost = uri != null &&
        const {'10.0.2.2', 'localhost', '127.0.0.1'}.contains(uri.host);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'https' &&
            !(uri.scheme == 'http' && localDevelopmentHost))) {
      throw const ApiConfigurationException(
        'Configure a valid HTTPS API URL; HTTP is limited to local development hosts.',
      );
    }
    return uri.replace(
      path: uri.path.endsWith('/') ? uri.path : '${uri.path}/',
    );
  }

  Future<Object?> getJson(String path, {String? bearerToken}) =>
      _send('GET', path, bearerToken: bearerToken);

  Future<Object?> postJson(
    String path,
    Map<String, Object?> body, {
    String? bearerToken,
  }) =>
      _send('POST', path, body: body, bearerToken: bearerToken);

  Future<Object?> patchJson(
    String path,
    Map<String, Object?> body, {
    String? bearerToken,
  }) =>
      _send('PATCH', path, body: body, bearerToken: bearerToken);

  Future<Object?> deleteJson(String path, {String? bearerToken}) =>
      _send('DELETE', path, bearerToken: bearerToken);

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    String? bearerToken,
  }) async {
    final endpoint = _baseUri.resolve(path.replaceFirst(RegExp(r'^/+'), ''));
    final stopwatch = Stopwatch()..start();
    var phase = 'opening connection';
    try {
      final request = await _client.openUrl(method, endpoint).timeout(_timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (bearerToken != null) {
        request.headers
            .set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }

      phase = 'waiting for response headers';
      final response = await request.close().timeout(_timeout);
      phase = 'reading response body';
      final responseText = await _readResponse(response).timeout(_timeout);
      Object? decoded;
      if (responseText.isNotEmpty) {
        try {
          decoded = jsonDecode(responseText);
        } on FormatException {
          throw const FormatException('The API returned invalid JSON.');
        }
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        developer.log(
          'API request $method ${endpoint.path} returned HTTP ${response.statusCode}.',
          name: 'spendwise.api',
        );
        throw ApiException(response.statusCode, 'The API request failed.');
      }
      return decoded;
    } on TimeoutException {
      developer.log(
        'API request $method ${endpoint.path} timed out while $phase '
        'after ${stopwatch.elapsedMilliseconds} ms.',
        name: 'spendwise.api',
      );
      rethrow;
    } on IOException catch (error) {
      developer.log(
        'API request $method ${endpoint.path} failed during $phase '
        '(${error.runtimeType}) after ${stopwatch.elapsedMilliseconds} ms.',
        name: 'spendwise.api',
      );
      rethrow;
    }
  }

  Future<String> _readResponse(HttpClientResponse response) async {
    const maxResponseBytes = 2 * 1024 * 1024;
    final text = StringBuffer();
    var receivedBytes = 0;
    await for (final chunk in response.transform(utf8.decoder)) {
      receivedBytes += utf8.encode(chunk).length;
      if (receivedBytes > maxResponseBytes) {
        throw const FormatException('The API response is too large.');
      }
      text.write(chunk);
    }
    return text.toString();
  }

  void close() => _client.close(force: true);
}
