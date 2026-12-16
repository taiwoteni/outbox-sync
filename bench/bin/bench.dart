import 'dart:io';

import 'package:args/args.dart';
import 'package:drift/native.dart';
import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:postgres/postgres.dart';

/// Queues N edits on a device that is offline, then times the sync that sends them
/// all once it reconnects: every push, and the pull that follows.
///
/// Each run starts from an empty server database and a fresh client database file,
/// so runs don't affect each other. Latency is added in the client, before each
/// request, as one round trip.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('server', defaultsTo: 'http://localhost:8080')
    ..addOption(
      'database',
      help: 'The server database, emptied before each run',
      mandatory: true,
    )
    ..addMultiOption('edits', defaultsTo: ['1000', '10000'])
    ..addMultiOption('latency-ms', defaultsTo: ['0', '100'])
    ..addOption('runs', defaultsTo: '3')
    ..addOption(
      'out',
      help: 'Also write the results table to this Markdown file',
    );
  final options = parser.parse(args);
  final server = Uri.parse(options.option('server')!);
  final database = options.option('database')!;
  final runs = int.parse(options.option('runs')!);

  final rows = <String>[];
  for (final edits in options.multiOption('edits').map(int.parse)) {
    for (final latency in options.multiOption('latency-ms').map(int.parse)) {
      final results = <_Run>[];
      for (var run = 1; run <= runs; run++) {
        await _resetServer(database);
        final result = await _run(
          server,
          database,
          edits,
          Duration(milliseconds: latency),
        );
        stdout.writeln('$edits edits, +$latency ms, run $run: $result');
        results.add(result);
      }
      results.sort((a, b) => a.sync.compareTo(b.sync));
      final median = results[results.length ~/ 2];
      rows.add(
        '| ${_n(edits)} | $latency ms | ${_s(median.sync)} | '
        '${_n((edits / (median.sync.inMicroseconds / 1e6)).round())} | ${median.requests} | '
        '${_s(results.first.sync)} to ${_s(results.last.sync)} | ${_s(median.queue)} |',
      );
    }
  }

  final table = [
    '| Queued edits | Added latency | Sync time (median) | Edits per second | Requests | Range of $runs runs | Time to queue them |',
    '| ---: | ---: | ---: | ---: | ---: | --- | ---: |',
    ...rows,
  ].join('\n');
  stdout.writeln('\n$table');
  if (options.option('out') case final out?) {
    File(out).writeAsStringSync('$table\n');
  }
}

final class _Run {
  _Run(this.queue, this.sync, this.requests, this.server);
  final Duration queue, sync, server;
  final int requests;
  @override
  String toString() =>
      'queued in ${_s(queue)}, synced in ${_s(sync)} over $requests requests '
      '(${_s(server)} waiting on the server)';
}

final _tasks = SyncCollection<JsonMap>(
  name: 'tasks',
  fromJson: (j) => j,
  toJson: (t) => t,
);

Future<_Run> _run(
  Uri server,
  String database,
  int edits,
  Duration latency,
) async {
  final dir = await Directory.systemTemp.createTemp('outbox_sync_bench');
  final http = HttpSyncTransport(server, timeout: const Duration(minutes: 5));
  final transport = _Delayed(http, latency);
  final client = OutboxSync.open(
    executor: NativeDatabase.createInBackground(
      File('${dir.path}/client.sqlite'),
    ),
    collections: [_tasks],
    transport: transport,
  );
  try {
    final store = client.collection(_tasks);
    // Offline: a quarter of the edits create records, the rest change them.
    final queueWatch = Stopwatch()..start();
    final records = edits ~/ 4;
    for (var r = 0; r < records; r++) {
      await store.put('r$r', {'title': 'Task $r', 'done': false, 'note': null});
    }
    for (var r = 0; r < records; r++) {
      await store.update('r$r', (t) => {...t, 'title': 'Task $r, renamed'});
      await store.update('r$r', (t) => {...t, 'done': true});
      await store.update('r$r', (t) => {...t, 'note': 'edited offline'});
    }
    queueWatch.stop();

    // Back online.
    final syncWatch = Stopwatch()..start();
    final report = await client.syncNow();
    syncWatch.stop();

    if (report.pushed != records * 4 || report.conflicts != 0) {
      throw StateError(
        'expected ${records * 4} edits pushed and no conflicts, got $report',
      );
    }
    if (await client.watchPendingCount().first != 0) {
      throw StateError('edits left in the outbox');
    }
    final applied = await _count(database, 'select count(*) from sync_applied');
    if (applied != records * 4) {
      throw StateError('server applied $applied edits, not ${records * 4}');
    }
    return _Run(
      queueWatch.elapsed,
      syncWatch.elapsed,
      transport.requests,
      transport.server,
    );
  } finally {
    await client.close();
    http.close();
    await dir.delete(recursive: true);
  }
}

/// Adds one round trip of latency before each request.
final class _Delayed implements SyncTransport {
  _Delayed(this.inner, this.latency);
  final SyncTransport inner;
  final Duration latency;
  var requests = 0;

  /// Time spent waiting on the server, not counting the added latency.
  var server = Duration.zero;

  Future<T> _timed<T>(Future<T> Function() send) async {
    final watch = Stopwatch()..start();
    try {
      return await send();
    } finally {
      server += watch.elapsed;
    }
  }

  @override
  Future<PushResponse> push(PushRequest request) async {
    requests++;
    await Future<void>.delayed(latency);
    return _timed(() => inner.push(request));
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) async {
    requests++;
    await Future<void>.delayed(latency);
    return _timed(() => inner.pull(cursor: cursor, limit: limit));
  }
}

Future<void> _resetServer(String url) async {
  final db = await Connection.openFromUrl(url);
  try {
    await db.execute('truncate sync_records, sync_applied');
    await db.execute('alter sequence sync_version restart');
    await db.execute('update sync_state set prune_horizon = 0');
  } finally {
    await db.close();
  }
}

Future<int> _count(String url, String sql) async {
  final db = await Connection.openFromUrl(url);
  try {
    return (await db.execute(sql)).single[0]! as int;
  } finally {
    await db.close();
  }
}

String _s(Duration d) => '${(d.inMicroseconds / 1e6).toStringAsFixed(2)} s';

String _n(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
