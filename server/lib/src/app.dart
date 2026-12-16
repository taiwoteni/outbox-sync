import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

import 'sync_store.dart';

/// The most mutations one push may carry.
const maxPushBatch = 1000;

/// The most changes one pull may ask for, and the page size when it doesn't ask.
const maxPullLimit = 1000, defaultPullLimit = 500;

/// Builds the server's handler on [store]. Tests call it directly, with no open port.
Handler buildHandler(SyncStore store) {
  final router = Router()
    ..get('/health/live', (Request _) => Response.ok('ok'))
    ..post('/sync/push', (Request request) => _push(store, request))
    ..get('/sync/pull', (Request request) => _pull(store, request));

  return const Pipeline().addMiddleware(_jsonErrors()).addHandler(router.call);
}

/// POST /sync/push with a [PushRequest]: one result per mutation, in order.
Future<Response> _push(SyncStore store, Request request) async {
  final PushRequest push;
  try {
    final body = jsonDecode(await request.readAsString());
    if (body is! Map<String, Object?>) {
      throw const FormatException('the body must be an object');
    }
    push = PushRequest.fromJson(body);
  } on FormatException catch (e) {
    return _problem(400, 'not a push request: ${e.message}');
  }
  if (push.mutations.length > maxPushBatch) {
    return _problem(400, 'at most $maxPushBatch mutations per push');
  }
  return _json(200, (await store.push(push)).toJson());
}

/// GET /sync/pull?cursor=41&limit=500: the next page of changes after the cursor.
Future<Response> _pull(SyncStore store, Request request) async {
  final query = request.url.queryParameters;
  final cursor = int.tryParse(query['cursor'] ?? '0');
  if (cursor == null || cursor < 0) {
    return _problem(400, 'cursor must be a whole number, 0 or more');
  }
  final limit = int.tryParse(query['limit'] ?? '$defaultPullLimit');
  if (limit == null || limit < 1 || limit > maxPullLimit) {
    return _problem(
      400,
      'limit must be a whole number from 1 to $maxPullLimit',
    );
  }
  return _json(200, (await store.pull(cursor: cursor, limit: limit)).toJson());
}

/// Unknown routes and uncaught errors become JSON problem details (RFC 9457), never a stack trace.
Middleware _jsonErrors() =>
    (inner) => (request) async {
      try {
        final response = await inner(request);
        return response.statusCode == 404 &&
                response.mimeType != 'application/problem+json'
            ? _problem(
                404,
                'no route for ${request.method} /${request.url.path}',
              )
            : response;
      } on Object catch (error, stack) {
        // The details go to the log, not to the caller.
        stderr.writeln(
          'error handling ${request.method} /${request.url.path}: $error\n$stack',
        );
        return _problem(500, 'internal error');
      }
    };

Response _json(int status, Object body, {String type = 'application/json'}) =>
    Response(status, body: jsonEncode(body), headers: {'content-type': type});

Response _problem(int status, String detail) => _json(status, {
  'status': status,
  'title': status >= 500 ? 'Server error' : 'Bad request',
  'detail': detail,
}, type: 'application/problem+json');
