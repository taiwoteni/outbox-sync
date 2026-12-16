import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:outbox_sync/outbox_sync.dart';
import 'package:test/test.dart';

const policy = SyncPolicy(
  debounce: Duration(milliseconds: 500),
  interval: Duration(minutes: 1),
  backoff: Backoff(
    base: Duration(seconds: 1),
    max: Duration(seconds: 8),
    jitter: Jitter.none,
  ),
);

/// A scheduler over a fake sync that counts calls and fails on demand.
final class Harness {
  Harness(FakeAsync async) {
    scheduler = SyncScheduler(
      _sync,
      policy: policy,
      now: () => async.getClock(DateTime(2027)).now(),
    );
  }

  late final SyncScheduler scheduler;
  var calls = 0;
  var failNext = 0;
  Completer<void>? hold;

  Future<void> _sync() async {
    calls++;
    if (hold case final h?) await h.future;
    if (failNext > 0) {
      failNext--;
      throw StateError('offline');
    }
  }
}

void main() {
  test('start syncs at once', () {
    fakeAsync((async) {
      final h = Harness(async)..scheduler.start();
      async.flushMicrotasks();
      expect(h.calls, 1);
      expect(h.scheduler.status.activity, SyncActivity.idle);
      expect(h.scheduler.status.lastSyncedAt, isNotNull);
    });
  });

  test('a burst of writes syncs once, after the debounce', () {
    fakeAsync((async) {
      final h = Harness(async)..scheduler.start();
      async.flushMicrotasks();
      for (var i = 0; i < 5; i++) {
        h.scheduler.wrote();
        async.elapse(const Duration(milliseconds: 100));
      }
      expect(h.calls, 1);
      async.elapse(const Duration(milliseconds: 500));
      expect(h.calls, 2);
    });
  });

  test('syncs on the slow timer with nothing else happening', () {
    fakeAsync((async) {
      final h = Harness(async)..scheduler.start();
      async.elapse(const Duration(minutes: 3));
      expect(h.calls, 4);
    });
  });

  test(
    'backs off after failures, doubling the wait up to the cap, and recovers',
    () {
      fakeAsync((async) {
        final h = Harness(async)..failNext = 5;
        h.scheduler.start();
        async.flushMicrotasks();
        expect(h.calls, 1);
        expect(h.scheduler.status.activity, SyncActivity.waitingToRetry);
        expect(h.scheduler.status.failures, 1);

        final callTimes = <Duration>[];
        var elapsed = Duration.zero;
        while (h.calls < 6) {
          final before = h.calls;
          async.elapse(const Duration(milliseconds: 100));
          elapsed += const Duration(milliseconds: 100);
          if (h.calls > before) callTimes.add(elapsed);
        }
        // Retries 1, 2, 4, 8 and 8 seconds apart (capped).
        expect(callTimes, const [
          Duration(seconds: 1),
          Duration(seconds: 3),
          Duration(seconds: 7),
          Duration(seconds: 15),
          Duration(seconds: 23),
        ]);
        expect(h.scheduler.status.activity, SyncActivity.idle);
        expect(h.scheduler.status.failures, 0);
        expect(h.scheduler.status.lastError, isNull);
      });
    },
  );

  test('writes and the timer do not cut a backoff short', () {
    fakeAsync((async) {
      final h = Harness(async)..failNext = 2;
      h.scheduler.start();
      async.elapse(
        const Duration(milliseconds: 1500),
      ); // retry 1 at 1 s fails too
      expect(h.calls, 2);
      h.scheduler.wrote();
      async.elapse(
        const Duration(seconds: 1),
      ); // the debounce passes; the 2 s retry hasn't
      expect(h.calls, 2);
      async.elapse(const Duration(seconds: 1));
      expect(h.calls, 3);
    });
  });

  test('offline: nothing is tried; back online syncs at once and resets the backoff', () {
    fakeAsync((async) {
      final h = Harness(async)..failNext = 3;
      h.scheduler.start();
      async.elapse(const Duration(seconds: 4)); // fails at 0, 1 and 3 s
      expect(h.scheduler.status.failures, 3);

      h.scheduler.setOnline(false);
      expect(h.scheduler.status.activity, SyncActivity.offline);
      h.scheduler.wrote();
      async.elapse(const Duration(minutes: 5));
      expect(h.calls, 3);

      h.scheduler.setOnline(true);
      async.flushMicrotasks();
      expect(h.calls, 4);
      expect(h.scheduler.status.failures, 0);
      expect(h.scheduler.status.activity, SyncActivity.idle);
    });
  });

  test('resume syncs at once, even during a backoff', () {
    fakeAsync((async) {
      final h = Harness(async)..failNext = 1;
      h.scheduler.start();
      async.flushMicrotasks();
      expect(h.scheduler.status.activity, SyncActivity.waitingToRetry);
      h.scheduler.resumed();
      async.flushMicrotasks();
      expect(h.calls, 2);
      expect(h.scheduler.status.activity, SyncActivity.idle);
    });
  });

  test(
    'a write during a sync runs one more sync after it, not a second at once',
    () {
      fakeAsync((async) {
        final h = Harness(async)..hold = Completer<void>();
        h.scheduler.start();
        async.flushMicrotasks();
        expect(h.scheduler.status.activity, SyncActivity.syncing);
        h.scheduler.wrote();
        async.elapse(const Duration(seconds: 1));
        h.scheduler.wrote();
        async.elapse(const Duration(seconds: 1));
        expect(h.calls, 1);
        final hold = h.hold!;
        h.hold = null;
        hold.complete();
        async.flushMicrotasks();
        expect(h.calls, 2);
      });
    },
  );

  test('stop cancels every timer', () {
    fakeAsync((async) {
      final h = Harness(async)..failNext = 1;
      h.scheduler.start();
      async.flushMicrotasks();
      h.scheduler.wrote();
      unawaited(h.scheduler.stop());
      async.elapse(const Duration(minutes: 10));
      expect(h.calls, 1);
      expect(h.scheduler.status.activity, SyncActivity.stopped);
    });
  });
}
