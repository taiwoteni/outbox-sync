# Architecture

## Context

An app reads and writes its records through `outbox_sync`, which keeps them in its own tables in a drift database on the device. A reference server, also in this repo, holds the shared copy in Postgres. The two sides share one package for the wire format, so neither can drift from the other.

```mermaid
flowchart LR
    app([Your app]) -->|put, update, delete, watch| pkg[outbox_sync]
    pkg --> db[(drift database on the device:<br/>records, outbox, cursor)]
    pkg -->|SyncTransport: HTTP by default| server[Reference server, shelf]
    server --> pg[(Postgres:<br/>records, applied ids)]
    proto{{outbox_sync_protocol}} -.- pkg
    proto -.- server
```

The app tells the package when the device is online and when it comes back to the foreground. The package never checks the network itself.

## Main flow

A write lands on the device at once. A sync later pushes it, settles any conflict, and pulls what other devices changed.

```mermaid
sequenceDiagram
    participant A as App
    participant P as outbox_sync
    participant D as Device database
    participant S as Server
    A->>P: put("a", task)
    P->>D: one transaction: the record, and an outbox entry with a new mutation id
    P-->>A: done (watch streams show it as pending)
    Note over P: Soon after the write, or on reconnect, resume or the timer
    P->>D: the oldest 500 outbox entries
    P->>S: POST /sync/push: each edit with its base version, or the edit it follows
    S->>S: under one lock: skip ids seen before, check versions, apply, record the ids
    S-->>P: applied (version) / duplicate (version) / conflict (current copy), one per edit
    P->>D: drop answered entries, store the server's copies, settle conflicts (may queue new edits)
    Note over P: Repeats until the outbox is empty
    P->>S: GET /sync/pull?cursor=n
    S-->>P: records changed after n, in version order, and the new cursor
    P->>D: apply them (not records with edits still queued), then save the cursor
```

`syncNow` runs these steps. A sync started while one is running waits for it. The scheduler calls it after writes (debounced), at once on reconnect and resume, every minute otherwise, and with growing waits after a failure.

## Data model

On the device, three tables the package owns (`outbox_sync_records`, `outbox_sync_outbox`, `outbox_sync_meta`):

| Table | One row per | Holds | Invariant |
| --- | --- | --- | --- |
| records | record | the local view as JSON; the server's last copy (`base`) and its version; the number of queued edits; any conflict | `pending` equals the record's outbox entries; changed in the same transaction as them |
| outbox | queued edit | mutation id, record, put or delete, the fields it set | in the order the edits were made; an entry leaves only when the server has answered it |
| meta | named value | the pull cursor, the resync marker | the cursor moves only in the transaction that applies the page it came with |

On the server, in Postgres:

| Table | One row per | Holds | Invariant |
| --- | --- | --- | --- |
| `sync_records` | record | data as JSONB, or a tombstone; its version; when it changed | versions come from one sequence, and commit in order ([ADR 0002](decisions/0002-cursor-from-one-server-sequence.md)) |
| `sync_applied` | applied edit | mutation id, the version it produced | an id is applied at most once while its row exists |
| `sync_state` | (one row) | the prune horizon: the newest tombstone version dropped | a pull with an older cursor is told to resync |

Records are typed in the app and stored as flat JSON. Each `SyncCollection` gives a name, how to turn a value into JSON and back, and its conflict strategy. Different record types share the same tables, so a new collection needs no migration.

## Where state lives

| State | Where | Safe to lose? |
| --- | --- | --- |
| Records and their queued edits | device database | No: edits not yet pushed exist nowhere else. Keep the database in a file |
| Pull cursor | device database | Yes: without it the device pulls everything again |
| Conflicts not yet dismissed | device database | Losing them loses the overruled values; the record itself is fine |
| Shared records and tombstones | Postgres | No: it is the shared copy |
| Applied mutation ids | Postgres | After the retention window: a resent edit then conflicts instead of being a duplicate, and settles to no change ([ADR 0006](decisions/0006-outbox-keeps-every-edit.md)) |
| Sync status, backoff, debounce timer | memory on the device | Yes: rebuilt on start |

## Decisions

- [0002](decisions/0002-cursor-from-one-server-sequence.md): the pull cursor is one server sequence, with writes committed in order
- [0003](decisions/0003-field-merge-by-default.md): field merge is the default, and a clash keeps the server's value
- [0004](decisions/0004-deletes-are-tombstones-and-win.md): deletes are tombstones, a delete beats an edit, and tombstones expire
- [0005](decisions/0005-no-device-clocks.md): no device clock decides anything
- [0006](decisions/0006-outbox-keeps-every-edit.md): the outbox keeps every edit, in order, each applied once

How a conflict is settled, step by step, is in [conflicts.md](conflicts.md).
