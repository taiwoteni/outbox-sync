import 'dart:convert';

import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:test/test.dart';

JsonMap roundTrip(JsonMap json) => jsonDecode(jsonEncode(json)) as JsonMap;

void main() {
  group('json helpers', () {
    test(
      'diffFields returns changed and new fields, and nulls removed ones',
      () {
        expect(diffFields({'a': 1, 'b': 2, 'c': 3}, {'a': 1, 'b': 5, 'd': 4}), {
          'b': 5,
          'd': 4,
          'c': null,
        });
      },
    );

    test('diffFields compares nested values deeply', () {
      expect(
        diffFields(
          {
            'tags': ['x'],
          },
          {
            'tags': ['x'],
          },
        ),
        isEmpty,
      );
      expect(
        diffFields(
          {
            'm': {'k': 1},
          },
          {
            'm': {'k': 2},
          },
        ),
        {
          'm': {'k': 2},
        },
      );
    });

    test('applyPatch of a diff gives the target, with removed fields null', () {
      const from = {'a': 1, 'b': 2};
      const to = {'a': 3};
      expect(applyPatch(from, diffFields(from, to)), {'a': 3, 'b': null});
    });

    test('jsonEquals tells int and double apart only by value', () {
      expect(jsonEquals(1, 1.0), isTrue);
      expect(jsonEquals([1, 2], [1, 2]), isTrue);
      expect(jsonEquals({'a': null}, <String, Object?>{}), isFalse);
    });
  });

  group('Mutation', () {
    test('round-trips through JSON', () {
      final m = Mutation(
        id: 'm1',
        collection: 'tasks',
        recordId: 'a',
        kind: MutationKind.put,
        patch: const {'done': true},
        baseVersion: 4,
      );
      final back = Mutation.fromJson(roundTrip(m.toJson()));
      expect(back.toJson(), m.toJson());
    });

    test('rejects both a base version and a predecessor', () {
      expect(
        () => Mutation(
          id: 'm',
          collection: 'c',
          recordId: 'r',
          kind: MutationKind.delete,
          baseVersion: 1,
          follows: 'x',
        ),
        throwsArgumentError,
      );
      expect(
        () => Mutation.fromJson(const {
          'id': 'm',
          'collection': 'c',
          'recordId': 'r',
          'kind': 'delete',
          'baseVersion': 1,
          'follows': 'x',
        }),
        throwsFormatException,
      );
    });

    test('rejects an unknown kind and a missing field', () {
      expect(
        () => Mutation.fromJson(const {
          'id': 'm',
          'collection': 'c',
          'recordId': 'r',
          'kind': 'upsert',
        }),
        throwsFormatException,
      );
      expect(
        () => Mutation.fromJson(const {'id': 'm', 'kind': 'put'}),
        throwsFormatException,
      );
    });
  });

  test('PushResponse round-trips each kind of result', () {
    const response = PushResponse([
      Applied('a', version: 1),
      Duplicate('b', version: 2),
      Conflict(
        'c',
        current: ServerRecord(
          collection: 't',
          id: 'x',
          version: 3,
          deleted: true,
        ),
      ),
      Conflict('d', current: null),
    ]);
    final back = PushResponse.fromJson(roundTrip(response.toJson()));
    expect(back.toJson(), response.toJson());
    expect(back.results.map((r) => r.runtimeType), [
      Applied,
      Duplicate,
      Conflict,
      Conflict,
    ]);
  });

  test('PullResponse round-trips, resync included', () {
    const page = PullResponse(
      changes: [
        ServerRecord(collection: 't', id: 'x', version: 9, data: {'a': 1}),
      ],
      cursor: 9,
      hasMore: true,
    );
    expect(
      PullResponse.fromJson(roundTrip(page.toJson())).toJson(),
      page.toJson(),
    );
    final resync = PullResponse.fromJson(
      roundTrip(const PullResponse.resync(cursor: 0).toJson()),
    );
    expect(resync.resync, isTrue);
    expect(resync.cursor, 0);
  });
}
