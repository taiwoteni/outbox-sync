import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:test/test.dart';

import 'package:outbox_sync/testing.dart';

import 'support/task.dart';

/// Routes requests to a [MemorySyncServer] the way the reference server does.
MockClient serverClient(MemorySyncServer server, {List<http.Request>? log}) =>
    MockClient((request) async {
      log?.add(request);
      return switch ((request.method, request.url.path)) {
        ('POST', '/api/sync/push') => http.Response(
          jsonEncode(
            server
                .push(PushRequest.fromJson(jsonDecode(request.body) as JsonMap))
                .toJson(),
          ),
          200,
        ),
        ('GET', '/api/sync/pull') => http.Response(
          jsonEncode(
            server
                .pull(
                  cursor: int.parse(request.url.queryParameters['cursor']!),
                  limit: int.parse(request.url.queryParameters['limit']!),
                )
                .toJson(),
          ),
          200,
        ),
        _ => http.Response('{"detail":"no route"}', 404),
      };
    });

void main() {
  test(
    'pushes and pulls through the server routes, under a base path',
    () async {
      final server = MemorySyncServer();
      final log = <http.Request>[];
      final transport = HttpSyncTransport(
        Uri.parse('https://sync.example/api'),
        client: serverClient(server, log: log),
        headers: () => {'authorization': 'Bearer t'},
      );
      final client = openClient(transport: transport);
      addTearDown(client.close);

      await client.collection(tasks).put('a', const Task(title: 'Over HTTP'));
      final report = await client.syncNow();

      expect(report.pushed, 1);
      expect(server.record('tasks', 'a')?.data?['title'], 'Over HTTP');
      expect(log.map((r) => '${r.method} ${r.url.path}'), [
        'POST /api/sync/push',
        'GET /api/sync/pull',
      ]);
      expect(log.first.headers['authorization'], 'Bearer t');
      expect(log.first.headers['content-type'], startsWith('application/json'));
      expect(log.last.url.queryParameters, {
        'cursor': '0',
        'limit': '${OutboxSync.pullPageSize}',
      });
    },
  );

  test(
    'an HTTP error carries the problem detail, and the edit stays queued',
    () async {
      final transport = HttpSyncTransport(
        Uri.parse('https://sync.example'),
        client: MockClient(
          (_) async => http.Response(
            '{"status":503,"detail":"down for maintenance"}',
            503,
          ),
        ),
      );
      final client = openClient(transport: transport);
      addTearDown(client.close);
      await client.collection(tasks).put('a', const Task(title: 'Waiting'));

      await expectLater(
        client.syncNow(),
        throwsA(
          isA<SyncHttpException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.detail, 'detail', 'down for maintenance'),
        ),
      );
      expect(await client.watchPendingCount().first, 1);
    },
  );

  test('a 200 that is not JSON is a protocol error', () async {
    final transport = HttpSyncTransport(
      Uri.parse('https://sync.example'),
      client: MockClient(
        (_) async => http.Response('<html>captive portal</html>', 200),
      ),
    );
    await expectLater(
      transport.pull(cursor: 0, limit: 1),
      throwsA(isA<ProtocolException>()),
    );
  });

  test('a slow server times out', () async {
    final transport = HttpSyncTransport(
      Uri.parse('https://sync.example'),
      timeout: const Duration(milliseconds: 50),
      client: MockClient(
        (_) => Future.delayed(
          const Duration(seconds: 5),
          () => http.Response('{}', 200),
        ),
      ),
    );
    await expectLater(
      transport.pull(cursor: 0, limit: 1),
      throwsA(isA<Exception>()),
    );
  });

  test('start syncs in the background after a local write', () async {
    final server = MemorySyncServer();
    final client = openClient(
      transport: HttpSyncTransport(
        Uri.parse('https://sync.example/api'),
        client: serverClient(server),
      ),
    );
    addTearDown(client.close);
    client.start(
      policy: const SyncPolicy(debounce: Duration(milliseconds: 20)),
    );
    await client.watchStatus().firstWhere(
      (s) => s.activity == SyncActivity.idle,
    );

    await client.collection(tasks).put('a', const Task(title: 'Background'));
    await client.watchPendingCount().firstWhere((n) => n == 0);
    expect(server.record('tasks', 'a')?.data?['title'], 'Background');
    expect(client.status.lastSyncedAt, isNotNull);
  });
}
