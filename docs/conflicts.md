# How conflicts are resolved

A conflict is an edit that reached the server after another device had already changed the same record. This guide shows when that happens, what `outbox_sync` does about it under each strategy, and what is left for your app to do.

## When a conflict happens

Every record on the server has a version. Each edit a device sends names the version it was based on. The server applies the edit only if the record is still at that version. Otherwise it applies nothing, and sends back its current copy.

Here Phone and Laptop both hold a task at version 3. Laptop renames it while online. Phone, offline, renames it too and ticks it off.

```mermaid
sequenceDiagram
    participant P as Phone (offline)
    participant S as Server
    participant L as Laptop
    Note over P,L: Both hold the task at v3: {title: "Buy milk", done: false}
    L->>S: put {title: "Buy oat milk"}, based on v3
    S-->>L: applied, v4
    Note over P: Offline: title "Buy almond milk", then done: true
    P->>S: put {title: "Buy almond milk"}, based on v3
    P->>S: put {done: true}, follows the edit before
    S-->>P: conflict: the task is at v4, here is its copy
    S-->>P: conflict: the edit it follows wasn't applied
    Note over P: Merges with field merge (below)
    P->>S: put {done: true}, based on v4
    S-->>P: applied, v5
    Note over P: Keeps "Buy almond milk" as the conflict
    L->>S: pull since v4
    S-->>L: v5: {title: "Buy oat milk", done: true}
```

Nothing was applied twice and no edit was lost: the rename that lost is kept on Phone, where the person who made it can see it.

## What the device does

When an edit comes back as a conflict, the device drops that edit and every later queued edit of the same record. None of them was applied: the later ones follow the first. It then works out one result from three copies of the record:

- **base**: the last copy both sides shared, the server's copy at the version the edits were based on;
- **local**: the record as this device sees it, with all its queued edits;
- **server**: the copy the server sent back.

```mermaid
flowchart TD
    start([An edit came back as a conflict]) --> sdel{Is the record deleted on the server?}
    sdel -->|yes| gone[Delete it here too. Local edits are kept as deletedRemotely]
    sdel -->|no| ldel{Did this device delete it?}
    ldel -->|yes| resend[Send the delete again, based on the server's version]
    ldel -->|no| strat{The collection's strategy}
    strat -->|lastWriteWins| lww[Send every field that differs from the server's copy]
    strat -->|fieldMerge| merge[Merge each field against the base]
    merge --> clash{Did both sides change a field to different values?}
    clash -->|no| send[Send the merged fields]
    clash -->|yes| keep[Keep the server's value. Store the local one in Synced.conflict]
    keep --> send
```

If what it would send matches the server's copy already, it sends nothing, and the record is synced.

## Field merge (the default)

Each top-level field is compared with the base:

| Field | Base | Local | Server | Result | Why |
| --- | --- | --- | --- | --- | --- |
| `title` | Buy milk | Buy almond milk | Buy oat milk | Buy oat milk | Both changed it. The server's stays; "Buy almond milk" goes in `Synced.conflict` |
| `done` | false | true | false | true | Only the device changed it |
| `note` | null | null | "2 litres" | "2 litres" | Only the server changed it |
| `due` | Friday | Monday | Monday | Monday | Both made the same change, so there's no clash |

A nested object is one value: if two devices change different keys inside it, that is a clash on the whole field.

## Last write wins

The whole record from the last device to reach the server wins. It sends every field that differs from the server's copy, so in the table above the result is the device's record as it stands: "Buy almond milk", done, due Monday, and no note. The server's note is overwritten even though this device never touched it, and nothing is kept in `Synced.conflict`. "Last" means last to arrive, not last made: no device clock is used ([ADR 0005](decisions/0005-no-device-clocks.md)). Use it for records that only make sense whole, such as settings saved together.

## Deletes

A delete beats an edit, whichever side it came from ([ADR 0004](decisions/0004-deletes-are-tombstones-and-win.md)):

- **This device deleted, the server has an edit:** the delete is sent again on top of the server's version, and wins.
- **The server has a delete, this device has edits:** the record is deleted here too. The local record is kept in `Synced.conflict`, with `deletedRemotely` set, so it can be restored.

## What your app does

A record with a conflict has the state `SyncState.conflicted` until the app clears it. The package never clears it on its own.

```dart
final store = sync.collection(tasks);

// Records with something to look at, deleted ones included.
store.watchConflicts().listen((records) {
  for (final r in records) {
    final c = r.conflict!;
    if (c.deletedRemotely) {
      print('${r.id} was deleted elsewhere; this device had ${c.values}');
    } else {
      print('${r.id}: the server kept its value for ${c.values.keys}');
    }
  }
});

await store.dismissConflict(id); // keep theirs: forget the local values
await store.restoreConflict(id); // keep mine: send the local values again as a new edit
```

The demo in [example/](../example/) shows both: a Conflict badge that opens "Keep theirs" or "Keep mine", and a card for a task deleted on another device, with Restore or Let it go.

## Every case, tested

[The conflict matrix](conflict-matrix.md) runs every pairing of a local change (edit a field, make the same edit as the server, two queued edits, delete) with a server change (edit the same field, edit another field, delete), under both strategies. It also runs two devices creating the same record offline. All 32 cases pass.
