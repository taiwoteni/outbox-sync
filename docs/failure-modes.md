# Failure modes and limits

What breaks, under which conditions, and how you would know.

| Failure | Trigger | Effect | How it shows up | Mitigation |
| --- | --- | --- | --- | --- |
| No network, or the server is down | Offline device, server stopped, timeouts | Reads and writes carry on locally; edits wait in the outbox | `SyncStatus.activity` is `offline` or `waitingToRetry`, with `lastError` and `failures`; records show `pending` | Retries with exponential backoff and jitter, 1 s up to 2 min; syncs at once when the app reports it is back online |
| The answer to a push is lost | The connection drops after the server applied the edits | The device doesn't know its edits landed | Nothing for the user; the next sync retries | Edits keep their mutation ids, so the retry is answered "duplicate" with the original version. 40 one-device and 40 three-device seeded fault runs check that every edit lands once, in order |
| A request is delivered twice, or replayed late | Retries in a proxy or the network | None | `duplicate` results | The server deduplicates by mutation id inside the same transaction that applies the edit |
| An edit races another device's edit | Two devices edit the same record between syncs | The second to arrive meets a conflict | `SyncState.conflicted`, `watchConflicts()` | Settled by the collection's strategy; a field clash or a lost delete race is kept for the app to show ([conflicts.md](conflicts.md)) |
| A device is away longer than the retention window | Offline for over 30 days (`TOMBSTONE_RETENTION_HOURS`) | It may have missed deletes whose tombstones are gone | Its next pull gets a resync answer | It pulls everything from zero, then removes the synced records that pull didn't return. Records with queued edits or a conflict stay |
| The server refuses a push every time | One side upgraded to a protocol the other doesn't read; a request body over a proxy's size limit | The oldest edits never leave, so nothing behind them is pushed, and pulls stop too: a sync pushes before it pulls | `waitingToRetry` with a `SyncHttpException` or `ProtocolException` in `lastError`, and `failures` growing | None automatic: it retries at the backoff cap until one side is fixed. Nothing is dropped |
| Postgres is down | Database stopped or unreachable | Pushes and pulls fail; nothing is applied partially, since each push is one transaction | 500 problem details to clients, the error in the server log. `/health/live` stays green: it checks the process, not the database | Clients back off and retry. At start the server retries the connection for about 30 s, then exits for Compose to restart it |
| The app is killed mid-write or mid-sync | Crash, force quit, battery | None | Nothing | A record and its outbox entry are written in one transaction, and so is each push's set of answers. If the server applied a push the device never recorded, the retry is a duplicate |
| The device database is lost | App data cleared, app removed, or an in-memory database (as in the demo) | Edits not yet pushed are gone | Nothing | Not handled: keep the database in a file. Everything already pushed comes back with a full pull |

## Known limits

- **Throughput:** every push holds one server-wide lock, so pushes from all devices are applied one at a time ([ADR 0002](decisions/0002-cursor-from-one-server-sequence.md)). Measured on one machine: 10,000 queued edits sync in 6.1 s, about 1,600 edits a second, and three quarters of that is server time. Tested with 8 concurrent writers; not tested with more, or with more than one server instance.
- **Sizes:** a push carries at most 1,000 edits (the client sends 500), and a pull page at most 1,000 records (the client asks for 500). Records are not size-checked; the demo's proxy accepts request bodies up to 8 MB.
- **Merging is per top-level field.** A nested object or a list is one value, so two devices changing different parts of it clash.
- **The outbox has no cap.** It keeps every edit until the server answers. Queuing 10,000 edits on the device took 13.7 s in the benchmark, one transaction each.
- **Restores expire with tombstones.** Restoring a record another device deleted works while its tombstone exists. After it is pruned, the restore shows the same conflict again. A test covers this.
- **No schema migrations yet.** The device tables are at version 1. The first change to them will need a drift migration.
- **The demo is checked on the web only.** Its Android and iOS folders are Flutter's stock ones and haven't been run.

## Not handled

- **Authentication and per-user data.** The reference server has no accounts: every client sees every record. `HttpSyncTransport` can send headers, for a server that checks them.
- **Validating record contents on the server.** It stores whatever JSON a device sends.
- **Devices syncing with each other directly.** Every change goes through the server, which orders it ([ADR 0005](decisions/0005-no-device-clocks.md)).
- **CRDTs, merging text inside a field, end-to-end encryption and a production backend.** Out of scope; see Future work in the README.
