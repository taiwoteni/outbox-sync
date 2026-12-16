import 'dart:math';

import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

/// What can go wrong with one request.
enum Fault {
  /// The request never reaches the server.
  offline,

  /// The server handles the request, but the answer never comes back.
  lostResponse,

  /// The request reaches the server twice; the client sees the second answer.
  duplicate,

  /// An earlier push, retried and long forgotten, reaches the server late, just
  /// before this one.
  lateReplay,
}

/// Wraps a transport and injects faults, from a seeded random source so a failing
/// run can be replayed.
final class FaultyTransport implements SyncTransport {
  FaultyTransport(this.inner, {required int seed, this.faultRate = 0.3})
    : _random = Random(seed);

  final SyncTransport inner;
  final Random _random;

  /// The chance that a request suffers a fault.
  double faultRate;

  /// Forces every request to fail as if offline, until set back.
  bool offline = false;

  final _sent = <PushRequest>[];

  /// How many requests suffered each fault.
  final counts = {for (final f in Fault.values) f: 0};

  Fault? _pick() {
    if (offline) return Fault.offline;
    if (_random.nextDouble() >= faultRate) return null;
    final fault = Fault.values[_random.nextInt(Fault.values.length)];
    counts[fault] = counts[fault]! + 1;
    return fault;
  }

  @override
  Future<PushResponse> push(PushRequest request) async {
    _sent.add(request);
    switch (_pick()) {
      case Fault.offline:
        throw const _Injected('offline');
      case Fault.lostResponse:
        await inner.push(request);
        throw const _Injected('response lost');
      case Fault.duplicate:
        await inner.push(request);
        return inner.push(request);
      case Fault.lateReplay:
        await inner.push(_sent[_random.nextInt(_sent.length)]);
        return inner.push(request);
      case null:
        return inner.push(request);
    }
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) async {
    switch (_pick()) {
      case Fault.offline || Fault.lostResponse:
        throw const _Injected('pull failed');
      case Fault.duplicate || Fault.lateReplay || null:
        return inner.pull(cursor: cursor, limit: limit);
    }
  }
}

final class _Injected implements Exception {
  const _Injected(this.what);
  final String what;
  @override
  String toString() => 'injected fault: $what';
}
