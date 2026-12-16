import 'dart:math';

import 'package:outbox_sync/outbox_sync.dart';
import 'package:test/test.dart';

void main() {
  const ms = Duration(milliseconds: 1);

  group('without jitter', () {
    const backoff = Backoff(
      base: Duration(milliseconds: 100),
      max: Duration(seconds: 1),
      jitter: Jitter.none,
    );

    test('doubles from the base and stops at the cap', () {
      expect(backoff.schedule(6), [
        ms * 100,
        ms * 200,
        ms * 400,
        ms * 800,
        ms * 1000,
        ms * 1000,
      ]);
    });

    test('reaches the cap instead of overflowing on a huge attempt number', () {
      expect(backoff.delay(10000), const Duration(seconds: 1));
    });
  });

  group('with jitter', () {
    const step = Duration(
      milliseconds: 800,
    ); // the fourth step for a 100 ms base

    test('full jitter stays between zero and the step', () {
      const backoff = Backoff(
        base: Duration(milliseconds: 100),
        max: Duration(seconds: 10),
        jitter: Jitter.full,
      );
      final rng = Random(1);
      for (var i = 0; i < 1000; i++) {
        final d = backoff.delay(4, rng);
        expect(d.inMicroseconds, inInclusiveRange(0, step.inMicroseconds));
      }
    });

    test('equal jitter stays between half the step and the step', () {
      const backoff = Backoff(
        base: Duration(milliseconds: 100),
        max: Duration(seconds: 10),
      );
      final rng = Random(2);
      for (var i = 0; i < 1000; i++) {
        final d = backoff.delay(4, rng);
        expect(
          d.inMicroseconds,
          inInclusiveRange(step.inMicroseconds ~/ 2, step.inMicroseconds),
        );
      }
    });

    test('a seeded random gives the same schedule every time', () {
      const backoff = Backoff();
      expect(backoff.schedule(8, Random(42)), backoff.schedule(8, Random(42)));
    });
  });

  group('rejects', () {
    test('an attempt number below 1', () {
      expect(() => const Backoff().delay(0), throwsRangeError);
    });

    test('a negative number of attempts', () {
      expect(() => const Backoff().schedule(-1), throwsRangeError);
    });

    test('a base larger than the cap', () {
      const backoff = Backoff(
        base: Duration(seconds: 2),
        max: Duration(seconds: 1),
      );
      expect(() => backoff.delay(1), throwsArgumentError);
    });

    test('a zero base', () {
      const backoff = Backoff(base: Duration.zero);
      expect(() => backoff.delay(1), throwsArgumentError);
    });
  });

  test('policies with the same settings are equal', () {
    expect(const Backoff(), const Backoff(base: Duration(milliseconds: 500)));
    expect(
      const Backoff().hashCode,
      const Backoff(base: Duration(milliseconds: 500)).hashCode,
    );
    expect(const Backoff(), isNot(const Backoff(jitter: Jitter.full)));
  });
}
