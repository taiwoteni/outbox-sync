import 'dart:math';

/// How much randomness to add to each delay, so many clients retrying at once
/// don't all come back at the same moment.
enum Jitter {
  /// No randomness: the delay is the full exponential step.
  none,

  /// Anywhere from zero up to the full step.
  full,

  /// At least half the step, plus a random part of the other half.
  equal,
}

/// Delays for retrying a failed operation: exponential growth from [base],
/// capped at [max], with [jitter].
final class Backoff {
  /// Creates a backoff policy. [base] must be positive and no larger than [max].
  const Backoff({
    this.base = const Duration(milliseconds: 500),
    this.max = const Duration(seconds: 30),
    this.jitter = Jitter.equal,
  });

  /// The delay before the first retry, before jitter.
  final Duration base;

  /// The largest delay, before jitter.
  final Duration max;

  /// The randomness added to each delay.
  final Jitter jitter;

  /// The delay before retry number [attempt], counting from 1.
  ///
  /// Pass a seeded [random] for repeatable delays in tests.
  Duration delay(int attempt, [Random? random]) {
    if (attempt < 1) {
      throw RangeError.range(attempt, 1, null, 'attempt');
    }
    if (base <= Duration.zero || base > max) {
      throw ArgumentError(
        'base must be positive and no larger than max (base $base, max $max)',
      );
    }
    final step = _step(attempt);
    final rng = random ?? _random;
    return switch (jitter) {
      Jitter.none => step,
      Jitter.full => _fraction(step, rng.nextDouble()),
      Jitter.equal => _fraction(step, 0.5 + rng.nextDouble() / 2),
    };
  }

  /// The delays before retries 1 to [attempts], in order.
  List<Duration> schedule(int attempts, [Random? random]) {
    if (attempts < 0) {
      throw RangeError.range(attempts, 0, null, 'attempts');
    }
    final rng = random ?? _random;
    return [for (var i = 1; i <= attempts; i++) delay(i, rng)];
  }

  /// base × 2^(attempt − 1), capped at [max]. Computed in doubles, so a large
  /// attempt number reaches the cap instead of overflowing.
  Duration _step(int attempt) {
    final micros = base.inMicroseconds * pow(2.0, attempt - 1);
    return micros >= max.inMicroseconds
        ? max
        : Duration(microseconds: micros.round());
  }

  static Duration _fraction(Duration d, double f) =>
      Duration(microseconds: (d.inMicroseconds * f).round());

  static final Random _random = Random();

  @override
  bool operator ==(Object other) =>
      other is Backoff &&
      other.base == base &&
      other.max == max &&
      other.jitter == jitter;

  @override
  int get hashCode => Object.hash(base, max, jitter);

  @override
  String toString() =>
      'Backoff(base: $base, max: $max, jitter: ${jitter.name})';
}
