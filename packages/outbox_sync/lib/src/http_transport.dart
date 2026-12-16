import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

import 'transport.dart';

/// The server answered with an HTTP error.
final class SyncHttpException implements Exception {
  /// Creates the exception.
  const SyncHttpException(this.statusCode, this.detail);

  /// The HTTP status.
  final int statusCode;

  /// The problem detail's text, or the start of the body.
  final String detail;

  @override
  String toString() => 'SyncHttpException($statusCode): $detail';
}

/// Talks to the reference server, or any server with its routes, over HTTP:
/// `POST /sync/push` and `GET /sync/pull?cursor=&limit=`.
final class HttpSyncTransport implements SyncTransport {
  /// Creates a transport to the server at [baseUrl].
  ///
  /// [headers] is called for every request, so it can return a fresh auth token.
  /// Pass [client] to share one, or to test; otherwise the transport makes its own,
  /// which [close] closes.
  HttpSyncTransport(
    Uri baseUrl, {
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    this.headers,
  }) : _base = baseUrl.path.endsWith('/')
           ? baseUrl
           : baseUrl.replace(path: '${baseUrl.path}/'),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  final Uri _base;
  final http.Client _client;
  final bool _ownsClient;

  /// Extra headers for every request, such as an auth token.
  final FutureOr<Map<String, String>> Function()? headers;

  /// How long one request may take before it counts as failed.
  final Duration timeout;

  @override
  Future<PushResponse> push(PushRequest request) async {
    final response = await _client
        .post(
          _base.resolve('sync/push'),
          headers: {
            ...await _extraHeaders(),
            'content-type': 'application/json',
          },
          body: jsonEncode(request.toJson()),
        )
        .timeout(timeout);
    return PushResponse.fromJson(_decode(response));
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) async {
    final url = _base
        .resolve('sync/pull')
        .replace(queryParameters: {'cursor': '$cursor', 'limit': '$limit'});
    final response = await _client
        .get(url, headers: await _extraHeaders())
        .timeout(timeout);
    return PullResponse.fromJson(_decode(response));
  }

  /// Closes the HTTP client, if this transport made it.
  void close() {
    if (_ownsClient) _client.close();
  }

  Future<Map<String, String>> _extraHeaders() async => {
    ...?await headers?.call(),
  };

  static JsonMap _decode(http.Response response) {
    if (response.statusCode != 200) {
      throw SyncHttpException(response.statusCode, _detail(response.body));
    }
    try {
      final body = jsonDecode(response.body);
      if (body is JsonMap) return body;
    } on FormatException {
      // Falls through to the error below.
    }
    throw const ProtocolException(
      'the server answered 200 with a body that is not a JSON object',
    );
  }

  static String _detail(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['detail'] is String) {
        return json['detail'] as String;
      }
    } on FormatException {
      // Not a problem detail; use the raw text.
    }
    return body.length > 200 ? '${body.substring(0, 200)}…' : body;
  }
}
