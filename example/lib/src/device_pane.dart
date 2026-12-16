import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:outbox_sync/outbox_sync.dart';

import 'device.dart';
import 'task.dart';

/// One device: its network switch, sync status and task list.
class DevicePane extends StatefulWidget {
  /// Creates the pane for [device].
  const DevicePane({super.key, required this.device});

  /// The device shown.
  final DemoDevice device;

  @override
  State<DevicePane> createState() => _DevicePaneState();
}

class _DevicePaneState extends State<DevicePane> {
  final _newTitle = TextEditingController();

  DemoDevice get _device => widget.device;
  CollectionStore<Task> get _store => _device.store;

  @override
  void dispose() {
    _newTitle.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final title = _newTitle.text.trim();
    if (title.isEmpty) return;
    _newTitle.clear();
    await _store.put(
      newId(),
      Task(title: title, createdAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(_device.name, style: theme.textTheme.titleLarge),
              const Spacer(),
              Text('Network', style: theme.textTheme.labelLarge),
              const SizedBox(width: 8),
              Switch(
                value: _device.online,
                onChanged: (on) => setState(() => _device.online = on),
              ),
            ],
          ),
          _StatusLine(device: _device),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newTitle,
                  decoration: const InputDecoration(
                    labelText: 'New task',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _add,
                icon: const Icon(Icons.add),
                tooltip: 'Add task',
              ),
            ],
          ),
          const SizedBox(height: 8),
          _DeletedElsewhere(store: _store),
          Expanded(
            child: StreamBuilder<List<Synced<Task>>>(
              stream: _store.watchAll(),
              builder: (context, snapshot) {
                final records = [...?snapshot.data]
                  ..sort(
                    (a, b) => a.value!.createdAt.compareTo(b.value!.createdAt),
                  );
                if (records.isEmpty) {
                  return Center(
                    child: Text(
                      'No tasks yet',
                      style: theme.textTheme.bodyMedium,
                    ),
                  );
                }
                return ListView(
                  children: [
                    for (final r in records)
                      _TaskTile(store: _store, record: r),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// "Up to date", "Offline, 3 edits waiting" and so on.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.device});

  final DemoDevice device;

  @override
  Widget build(BuildContext context) => StreamBuilder<SyncStatus>(
    stream: device.sync.watchStatus(),
    initialData: device.sync.status,
    builder: (context, status) => StreamBuilder<int>(
      stream: device.sync.watchPendingCount(),
      initialData: 0,
      builder: (context, pending) {
        final waiting = pending.data ?? 0;
        final s = status.data!;
        final edits = '$waiting ${waiting == 1 ? 'edit' : 'edits'} waiting';
        final text = switch (s.activity) {
          SyncActivity.offline => 'Offline. $edits',
          SyncActivity.syncing => 'Syncing…',
          SyncActivity.waitingToRetry =>
            "Can't sync (${_short(s.lastError)}); trying again. $edits",
          SyncActivity.idle ||
          SyncActivity.stopped => waiting == 0 ? 'Up to date' : edits,
        };
        return Text(
          text,
          key: ValueKey('status-${device.name}'),
          style: Theme.of(context).textTheme.bodySmall,
        );
      },
    ),
  );
}

String _short(Object? error) {
  final text = '$error';
  return text.length > 80 ? '${text.substring(0, 80)}…' : text;
}

/// Tasks deleted on another device while this one had edits: restore or let go.
class _DeletedElsewhere extends StatelessWidget {
  const _DeletedElsewhere({required this.store});

  final CollectionStore<Task> store;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Synced<Task>>>(
    stream: store.watchConflicts(),
    builder: (context, snapshot) {
      final deleted = [
        ...?snapshot.data?.where((r) => r.conflict?.deletedRemotely ?? false),
      ];
      return Column(
        children: [
          for (final r in deleted)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.delete_sweep_outlined),
                title: Text(
                  '“${r.conflict!.values['title']}” was deleted on another device',
                ),
                subtitle: const Text('This device had edits to it.'),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    TextButton(
                      onPressed: () => store.restoreConflict(r.id),
                      child: const Text('Restore'),
                    ),
                    TextButton(
                      onPressed: () => store.dismissConflict(r.id),
                      child: const Text('Let it go'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.store, required this.record});

  final CollectionStore<Task> store;
  final Synced<Task> record;

  Task get _task => record.value!;

  Future<void> _rename(BuildContext context) async {
    final controller = TextEditingController(text: _task.title);
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename task'),
        content: TextField(
          controller: controller,
          autofocus: true,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (title != null && title.trim().isNotEmpty) {
      await store.update(record.id, (t) => t.copyWith(title: title.trim()));
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Checkbox(
      value: _task.done,
      onChanged: (done) =>
          store.update(record.id, (t) => t.copyWith(done: done)),
    ),
    title: Text(
      _task.title,
      style: _task.done
          ? const TextStyle(decoration: TextDecoration.lineThrough)
          : null,
    ),
    onTap: () => _rename(context),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StateBadge(store: store, record: record),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Delete',
          onPressed: () => store.delete(record.id),
        ),
      ],
    ),
  );
}

/// Synced, pending or conflicted. A conflicted badge opens the choice.
class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.store, required this.record});

  final CollectionStore<Task> store;
  final Synced<Task> record;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, icon, background, foreground) = switch (record.state) {
      SyncState.synced => (
        'Synced',
        Icons.cloud_done_outlined,
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      SyncState.pending => (
        'Pending (${record.pendingEdits})',
        Icons.cloud_upload_outlined,
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      SyncState.conflicted => (
        'Conflict',
        Icons.warning_amber_rounded,
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
    };
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: foreground, fontSize: 12)),
        ],
      ),
    );
    if (record.state != SyncState.conflicted) return badge;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _resolve(context),
      child: Tooltip(
        message: 'Another device changed this too. Tap to choose.',
        child: badge,
      ),
    );
  }

  Future<void> _resolve(BuildContext context) async {
    final lost = record.conflict!.values;
    final keepMine = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edited on both devices'),
        content: Text(
          'Another device changed the same ${lost.length == 1 ? 'field' : 'fields'} first, so its '
          'version was kept. Yours was: ${lost.entries.map((e) => '${e.key} “${e.value}”').join(', ')}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep theirs'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Keep mine'),
          ),
        ],
      ),
    );
    if (keepMine == null) return;
    await (keepMine
        ? store.restoreConflict(record.id)
        : store.dismissConflict(record.id));
  }
}
