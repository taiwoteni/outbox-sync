import 'dart:io';

import 'package:outbox_sync/outbox_sync.dart';
import 'package:test/test.dart';

import 'package:outbox_sync/testing.dart';

import 'support/task.dart';

/// Every pairing of a local change and a racing server change, under each strategy.
///
/// Device B makes the server change and syncs first; device A made its change from
/// the same base while offline, and syncs second; then B syncs again. Each case
/// checks that the server and both devices end on the expected record, and that A
/// keeps exactly the overruled values it should.
///
/// Set MATRIX_REPORT to a path to write the results as a Markdown table.

const base = {'title': 'Buy milk', 'done': false, 'note': null};

/// A change made on one device.
typedef Change = (
  String label,
  Future<void> Function(CollectionStore<Task> store) apply,
);

final localChanges = <Change>[
  ('edit title', (s) => s.update('a', (t) => t.copyWith(title: 'Mine'))),
  ('edit done', (s) => s.update('a', (t) => t.copyWith(done: true))),
  (
    'same title as server',
    (s) => s.update('a', (t) => t.copyWith(title: 'Theirs')),
  ),
  (
    'note, then title (2 edits)',
    (s) async {
      await s.update('a', (t) => t.copyWith(note: 'n1'));
      await s.update('a', (t) => t.copyWith(title: 'Mine'));
    },
  ),
  ('delete', (s) => s.delete('a')),
];

final serverChanges = <Change>[
  ('edit title', (s) => s.update('a', (t) => t.copyWith(title: 'Theirs'))),
  ('edit note', (s) => s.update('a', (t) => t.copyWith(note: 'n2'))),
  ('delete', (s) => s.delete('a')),
];

/// What a case must end with. [record] is null for deleted; [lost] is what device A
/// keeps as overruled, or null for no conflict.
typedef Expected = ({JsonMap? record, JsonMap? lost, bool deletedRemotely});

Expected live(JsonMap changes, {JsonMap? lost}) =>
    (record: {...base, ...changes}, lost: lost, deletedRemotely: false);
const Expected gone = (record: null, lost: null, deletedRemotely: false);
Expected goneWithLocal(JsonMap localChanges) =>
    (record: null, lost: {...base, ...localChanges}, deletedRemotely: true);

/// The expectations, written out by hand from the rules in the README, not computed
/// by the code under test. Keyed by (strategy, local change, server change).
final expectations = <(ConflictStrategy, String, String), Expected>{
  // fieldMerge: changes to different fields both survive. Both changed the same
  // field differently: the server's value stays, the local one is kept as lost.
  (.fieldMerge, 'edit title', 'edit title'): live(
    {'title': 'Theirs'},
    lost: {'title': 'Mine'},
  ),
  (.fieldMerge, 'edit title', 'edit note'): live({
    'title': 'Mine',
    'note': 'n2',
  }),
  (.fieldMerge, 'edit done', 'edit title'): live({
    'title': 'Theirs',
    'done': true,
  }),
  (.fieldMerge, 'edit done', 'edit note'): live({'done': true, 'note': 'n2'}),
  (.fieldMerge, 'same title as server', 'edit title'): live({
    'title': 'Theirs',
  }),
  (.fieldMerge, 'same title as server', 'edit note'): live({
    'title': 'Theirs',
    'note': 'n2',
  }),
  (.fieldMerge, 'note, then title (2 edits)', 'edit title'): live(
    {'title': 'Theirs', 'note': 'n1'},
    lost: {'title': 'Mine'},
  ),
  (.fieldMerge, 'note, then title (2 edits)', 'edit note'): live(
    {'title': 'Mine', 'note': 'n2'},
    lost: {'note': 'n1'},
  ),
  // lastWriteWins: the whole record from the device that reaches the server last.
  (.lastWriteWins, 'edit title', 'edit title'): live({'title': 'Mine'}),
  (.lastWriteWins, 'edit title', 'edit note'): live({'title': 'Mine'}),
  (.lastWriteWins, 'edit done', 'edit title'): live({'done': true}),
  (.lastWriteWins, 'edit done', 'edit note'): live({'done': true}),
  (.lastWriteWins, 'same title as server', 'edit title'): live({
    'title': 'Theirs',
  }),
  (.lastWriteWins, 'same title as server', 'edit note'): live({
    'title': 'Theirs',
  }),
  (.lastWriteWins, 'note, then title (2 edits)', 'edit title'): live({
    'title': 'Mine',
    'note': 'n1',
  }),
  (.lastWriteWins, 'note, then title (2 edits)', 'edit note'): live({
    'title': 'Mine',
    'note': 'n1',
  }),
  // Under both: a delete beats an edit from either side. A local edit lost to a
  // server delete is kept whole.
  for (final s in ConflictStrategy.values) ...{
    (s, 'delete', 'edit title'): gone,
    (s, 'delete', 'edit note'): gone,
    (s, 'delete', 'delete'): gone,
    (s, 'edit title', 'delete'): goneWithLocal({'title': 'Mine'}),
    (s, 'edit done', 'delete'): goneWithLocal({'done': true}),
    (s, 'same title as server', 'delete'): goneWithLocal({'title': 'Theirs'}),
    (s, 'note, then title (2 edits)', 'delete'): goneWithLocal({
      'title': 'Mine',
      'note': 'n1',
    }),
  },
};

void main() {
  final results = <(ConflictStrategy, String, String), bool>{};

  tearDownAll(() {
    final path = Platform.environment['MATRIX_REPORT'];
    if (path != null) File(path).writeAsStringSync(_report(results));
    final passed = results.values.where((p) => p).length;
    stdout.writeln(
      'conflict matrix: $passed of ${expectations.length + 2} cases pass',
    );
  });

  for (final strategy in ConflictStrategy.values) {
    for (final (localLabel, local) in localChanges) {
      for (final (serverLabel, server) in serverChanges) {
        final key = (strategy, localLabel, serverLabel);
        test(
          '${strategy.name}: local "$localLabel" against server "$serverLabel"',
          () async {
            final expected = expectations[key]!;
            final fake = MemorySyncServer();
            final (a, aTasks) = _device(fake, strategy);
            final (b, bTasks) = _device(fake, strategy);

            await aTasks.put('a', Task.fromJson(base));
            await a.syncNow();
            await b.syncNow();

            await local(aTasks);
            await server(bTasks);
            await b.syncNow();
            await a.syncNow();
            await b.syncNow();

            final onServer = fake.record('tasks', 'a');
            final onA = await aTasks.get('a');
            final onB = await bTasks.get('a');

            expect(onServer?.data, expected.record, reason: 'server');
            expect(onA?.value?.toJson(), expected.record, reason: 'device A');
            expect(onB?.value?.toJson(), expected.record, reason: 'device B');
            expect(onA?.pendingEdits, 0, reason: 'A has nothing left to send');
            expect(onB?.conflict, isNull, reason: 'B never conflicted');
            expect(
              onA?.conflict?.values,
              expected.lost,
              reason: 'what A keeps as overruled',
            );
            if (expected.lost != null) {
              expect(onA?.conflict?.deletedRemotely, expected.deletedRemotely);
              expect(onA?.state, SyncState.conflicted);
            } else {
              expect(onA?.state, SyncState.synced);
            }
            results[key] = true;
          },
        );
      }
    }

    test('${strategy.name}: both devices create the same id offline', () async {
      final fake = MemorySyncServer();
      final (a, aTasks) = _device(fake, strategy);
      final (b, bTasks) = _device(fake, strategy);
      await aTasks.put('a', const Task(title: 'From A'));
      await bTasks.put('a', const Task(title: 'From B', note: 'b'));
      await b.syncNow();
      await a.syncNow();
      await b.syncNow();

      // With no shared base, a field both devices set to different values is a
      // clash: fieldMerge keeps the server's and reports A's. A's empty note counts
      // as unchanged, so B's note isn't a clash. lastWriteWins takes A's record.
      final expected = strategy == ConflictStrategy.fieldMerge
          ? const Task(title: 'From B', note: 'b')
          : const Task(title: 'From A');
      expect((await aTasks.get('a'))?.value, expected);
      expect((await bTasks.get('a'))?.value, expected);
      expect(fake.record('tasks', 'a')?.data, expected.toJson());
      final lost = (await aTasks.get('a'))?.conflict?.values;
      expect(
        lost,
        strategy == ConflictStrategy.fieldMerge ? {'title': 'From A'} : null,
      );
      results[(strategy, 'create offline', 'create offline')] = true;
    });
  }
}

(OutboxSync, CollectionStore<Task>) _device(
  MemorySyncServer server,
  ConflictStrategy strategy,
) {
  final collection = tasksWith(strategy);
  final client = openClient(
    transport: MemoryTransport(server),
    collection: collection,
  );
  addTearDown(client.close);
  return (client, client.collection(collection));
}

String _report(Map<(ConflictStrategy, String, String), bool> results) {
  final rows = StringBuffer();
  for (final strategy in ConflictStrategy.values) {
    rows.writeln('\n### ${strategy.name}\n');
    rows.writeln(
      '| Local change \\ server change | ${serverChanges.map((s) => s.$1).join(' | ')} |',
    );
    rows.writeln('| --- |${' --- |' * serverChanges.length}');
    for (final (local, _) in localChanges) {
      final cells = [
        for (final (server, _) in serverChanges)
          '${results[(strategy, local, server)] == true ? 'pass' : 'FAIL'}: ${_describe(expectations[(strategy, local, server)]!)}',
      ];
      rows.writeln('| $local | ${cells.join(' | ')} |');
    }
    final create =
        results[(strategy, 'create offline', 'create offline')] == true
        ? 'pass'
        : 'FAIL';
    rows.writeln('| create the same id on both | $create | | |');
  }
  final total = expectations.length + 2;
  final passed = results.values.where((p) => p).length;
  return '''
# Conflict matrix

Generated by `make matrix` from `packages/outbox_sync/test/conflict_matrix_test.dart`. Do not edit by hand.

**$passed of $total cases pass.**

Each case starts from `$base`, synced on two devices. Device B makes the server change and syncs first. Device A made its change offline from the same base, and syncs second. Each cell gives the record all three end on, and what device A keeps as overruled.
$rows''';
}

String _describe(Expected e) {
  final record = e.record == null
      ? 'deleted'
      : '{${[for (final MapEntry(:key, :value) in e.record!.entries)
          if (base[key] != value) '$key: ${value is String ? '"$value"' : value}'].join(', ')}}';
  final lost = e.lost == null
      ? ''
      : ', A keeps ${e.deletedRemotely ? 'its record' : e.lost!.keys.join(', ')}';
  return '$record$lost';
}
