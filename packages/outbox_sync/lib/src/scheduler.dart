import 'dart:async';

import 'backoff.dart';

/// When the scheduler syncs.
final class SyncPolicy {
  /// Creates a policy.
  const SyncPolicy({
    this.debounce = const Duration(milliseconds: 500),
    this.interval = const Duration(minutes: 1),
    this.backoff = const Backoff(
      base: Duration(seconds: 1),
      max: Duration(minutes: 2),
    ),
  });

  /// How long after a local write to wait for more writes before syncing.
  final Duration debounce;

  /// How often to sync with nothing else happening, to pick up other devices' edits.
  final Duration interval;

  /// How long to wait before retrying after a failed sync, by failure count.
  final Backoff backoff;
}

/// What the scheduler is doing.
enum SyncActivity {
  /// Not started, or stopped.
  stopped,

  /// The app says the device is offline; nothing is attempted until it is back.
  offline,

  /// Waiting for the next reason to sync.
  idle,

  /// A sync is running.
  syncing,

  /// The last sync failed; the next try is at [SyncStatus.nextRetryAt].
  waitingToRetry,
}

/// The scheduler's state, for a status line in the app.
final class SyncStatus {
  /// Creates a status.
  const SyncStatus({
    required this.activity,
    this.lastSyncedAt,
    this.lastError,
    this.failures = 0,
    this.nextRetryAt,
  });

  /// What it is doing now.
  final SyncActivity activity;

  /// When a sync last finished without error, by this device's clock. For display.
  final DateTime? lastSyncedAt;

  /// Why the last sync failed, until one succeeds.
  final Object? lastError;

  /// Failed syncs in a row.
  final int failures;

  /// When the next retry is due, while [activity] is [SyncActivity.waitingToRetry].
  final DateTime? nextRetryAt;

  @override
  String toString() =>
      'SyncStatus(${activity.name}, failures: $failures'
      '${lastError == null ? '' : ', error: $lastError'})';
}

/// Decides when to sync: soon after local writes, at once on reconnect or resume,
/// on a slow timer otherwise, and with growing waits after failures.
///
/// It knows nothing about the network: the app reports connectivity with
/// [setOnline] and lifecycle with [resumed].
final class SyncScheduler {
  /// Creates a scheduler that calls [sync] when it is time.
  SyncScheduler(
    this._sync, {
    this.policy = const SyncPolicy(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<void> Function() _sync;
  final DateTime Function() _now;

  /// When to sync.
  final SyncPolicy policy;

  final _statuses = StreamController<SyncStatus>.broadcast();
  var _status = const SyncStatus(activity: SyncActivity.stopped);
  var _running = false, _online = true, _syncing = false, _again = false;
  Timer? _debounce, _retry, _periodic;
  Future<void>? _inFlight;

  /// The current status.
  SyncStatus get status => _status;

  /// Each status change.
  Stream<SyncStatus> get statuses => _statuses.stream;

  /// Starts scheduling, with a sync right away.
  void start() {
    if (_running) return;
    _running = true;
    _periodic = Timer.periodic(policy.interval, (_) => _trigger());
    _trigger(force: true);
    _emit();
  }

  /// Stops scheduling and waits for a running sync to finish.
  Future<void> stop() async {
    _running = false;
    for (final t in [_debounce, _retry, _periodic]) {
      t?.cancel();
    }
    _debounce = _retry = _periodic = null;
    await _inFlight;
    _emit();
  }

  /// A local write happened. Syncs after [SyncPolicy.debounce] with no further write.
  void wrote() {
    if (!_running || !_online) return;
    _debounce?.cancel();
    _debounce = Timer(policy.debounce, () {
      _debounce = null;
      _trigger();
    });
  }

  /// The app's view of connectivity. Coming back online syncs at once and resets
  /// the backoff, since the failures were likely the network's.
  void setOnline(bool online) {
    if (online == _online) return;
    _online = online;
    if (online) {
      _retry?.cancel();
      _retry = null;
      _status = SyncStatus(
        activity: _status.activity,
        lastSyncedAt: _status.lastSyncedAt,
      );
      _trigger(force: true);
    } else {
      _debounce?.cancel();
      _retry?.cancel();
      _debounce = _retry = null;
    }
    _emit();
  }

  /// The app came back to the foreground. Syncs at once, keeping the failure count.
  void resumed() => _trigger(force: true);

  /// Syncs now unless offline, stopped or already syncing. Unforced triggers wait
  /// for a pending retry instead of cutting its backoff short.
  void _trigger({bool force = false}) {
    if (!_running || !_online) return;
    if (_retry != null) {
      if (!force) return;
      _retry!.cancel();
      _retry = null;
    }
    if (_syncing) {
      _again = true;
      return;
    }
    _inFlight = _run();
  }

  Future<void> _run() async {
    _syncing = true;
    _again = false;
    _emit();
    try {
      await _sync();
      _status = SyncStatus(activity: SyncActivity.idle, lastSyncedAt: _now());
    } on Object catch (error) {
      final failures = _status.failures + 1;
      final wait = policy.backoff.delay(failures);
      _status = SyncStatus(
        activity: SyncActivity.waitingToRetry,
        lastSyncedAt: _status.lastSyncedAt,
        lastError: error,
        failures: failures,
        nextRetryAt: _now().add(wait),
      );
      if (_running && _online) {
        _retry = Timer(wait, () {
          _retry = null;
          _trigger();
        });
      }
    } finally {
      _syncing = false;
      _emit();
    }
    if (_again && _retry == null) _trigger();
  }

  void _emit() {
    final activity = !_running
        ? SyncActivity.stopped
        : !_online
        ? SyncActivity.offline
        : _syncing
        ? SyncActivity.syncing
        : _retry != null
        ? SyncActivity.waitingToRetry
        : SyncActivity.idle;
    _status = SyncStatus(
      activity: activity,
      lastSyncedAt: _status.lastSyncedAt,
      lastError: _status.lastError,
      failures: _status.failures,
      nextRetryAt: activity == SyncActivity.waitingToRetry
          ? _status.nextRetryAt
          : null,
    );
    if (!_statuses.isClosed) _statuses.add(_status);
  }

  /// Stops and closes the status stream.
  Future<void> dispose() async {
    await stop();
    await _statuses.close();
  }
}
