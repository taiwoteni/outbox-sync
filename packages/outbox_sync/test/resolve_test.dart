import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync/src/resolve.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:test/test.dart';

ServerRecord live(JsonMap data, {int version = 7}) =>
    ServerRecord(collection: 'tasks', id: 'a', version: version, data: data);

const tombstone = ServerRecord(
  collection: 'tasks',
  id: 'a',
  version: 7,
  deleted: true,
);

void main() {
  group('mergeFields', () {
    const base = {'title': 'Buy milk', 'done': false, 'note': null};

    test('keeps a change only one side made', () {
      final (merged, lost) = mergeFields(
        base,
        {...base, 'done': true},
        {...base, 'title': 'Buy oat milk'},
      );
      expect(merged, {'title': 'Buy oat milk', 'done': true, 'note': null});
      expect(lost, isEmpty);
    });

    test('keeps the server value when both changed a field differently, and reports the local one', () {
      final (merged, lost) = mergeFields(
        base,
        {...base, 'title': 'Mine'},
        {...base, 'title': 'Theirs'},
      );
      expect(merged['title'], 'Theirs');
      expect(lost, {'title': 'Mine'});
    });

    test('treats the same change on both sides as no conflict', () {
      final (merged, lost) = mergeFields(
        base,
        {...base, 'done': true},
        {...base, 'done': true},
      );
      expect(merged['done'], true);
      expect(lost, isEmpty);
    });

    test('counts a missing field as null', () {
      final (merged, lost) = mergeFields({'a': 1}, {'a': 1, 'b': 2}, {});
      expect(merged, {'a': null, 'b': 2});
      expect(lost, isEmpty);
    });

    test('compares lists and maps by value', () {
      final (merged, lost) = mergeFields(
        {
          'tags': ['x'],
        },
        {
          'tags': ['x'],
        },
        {
          'tags': ['x', 'y'],
        },
      );
      expect(merged, {
        'tags': ['x', 'y'],
      });
      expect(lost, isEmpty);
    });
  });

  group('resolveConflict', () {
    const base = {'title': 'Buy milk', 'done': false};

    for (final strategy in ConflictStrategy.values) {
      test(
        '${strategy.name}: a server delete beats a local edit and keeps it as lost',
        () {
          final r = resolveConflict(
            strategy: strategy,
            base: base,
            local: {...base, 'done': true},
            server: tombstone,
          );
          expect(r.local, isNull);
          expect(r.push, isNull);
          expect(r.lost?.deletedRemotely, isTrue);
          expect(r.lost?.values, {...base, 'done': true});
        },
      );

      test(
        '${strategy.name}: a local delete beats a server edit and is sent again',
        () {
          final r = resolveConflict(
            strategy: strategy,
            base: base,
            local: null,
            server: live({...base, 'title': 'Theirs'}),
          );
          expect(r.local, isNull);
          expect(r.push, MutationKind.delete);
          expect(r.lost, isNull);
        },
      );

      test(
        '${strategy.name}: a record the server no longer has counts as deleted',
        () {
          final r = resolveConflict(
            strategy: strategy,
            base: base,
            local: base,
            server: null,
          );
          expect(r.local, isNull);
          expect(r.lost?.deletedRemotely, isTrue);
        },
      );
    }

    test('lastWriteWins sends the whole local record over the server copy', () {
      final r = resolveConflict(
        strategy: ConflictStrategy.lastWriteWins,
        base: base,
        local: {'title': 'Mine', 'done': false},
        server: live({'title': 'Theirs', 'done': true}),
      );
      expect(r.local, {'title': 'Mine', 'done': false});
      expect(r.push, MutationKind.put);
      expect(r.patch, {'title': 'Mine', 'done': false});
      expect(r.lost, isNull);
    });

    test('fieldMerge sends only what the merge changes on the server copy', () {
      final r = resolveConflict(
        strategy: ConflictStrategy.fieldMerge,
        base: base,
        local: {'title': 'Buy milk', 'done': true},
        server: live({'title': 'Theirs', 'done': false}),
      );
      expect(r.local, {'title': 'Theirs', 'done': true});
      expect(r.patch, {'done': true});
      expect(r.lost, isNull);
    });

    test(
      'fieldMerge sends nothing when the server already holds the merge',
      () {
        final r = resolveConflict(
          strategy: ConflictStrategy.fieldMerge,
          base: base,
          local: {'title': 'Mine', 'done': false},
          server: live({'title': 'Theirs', 'done': false}),
        );
        expect(r.push, isNull);
        expect(r.local, {'title': 'Theirs', 'done': false});
        expect(r.lost?.values, {'title': 'Mine'});
      },
    );

    test('fieldMerge with no shared base lets the server win every differing field', () {
      final r = resolveConflict(
        strategy: ConflictStrategy.fieldMerge,
        base: null,
        local: {'title': 'Mine', 'done': false},
        server: live({'title': 'Theirs', 'done': false}),
      );
      expect(r.local, {'title': 'Theirs', 'done': false});
      expect(r.lost?.values, {'title': 'Mine'});
    });
  });

  test('ConflictInfo.combine keeps older lost fields unless a newer one replaces them', () {
    const older = ConflictInfo.fields({'title': 'A', 'note': 'n'});
    const newer = ConflictInfo.fields({'title': 'B'});
    expect(older.combine(newer).values, {'title': 'B', 'note': 'n'});
    const deleted = ConflictInfo.deletedRemotely({'title': 'C'});
    expect(older.combine(deleted).deletedRemotely, isTrue);
  });
}
