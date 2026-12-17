## 0.1.0

First release.

- Local store on drift: records as JSON rows in tables the package owns, readable, writable and watchable offline, each with a pending, synced or conflicted state.
- Outbox: every edit kept in order and applied once on the server, by a client-made mutation id.
- Push, and pull from a cursor, with a full resync when the server has pruned deletes this device never saw.
- Conflict strategies per collection: field merge (the default) and last write wins. A delete beats an edit. Overruled local values are kept for the app to dismiss or restore.
- Background sync after writes, on reconnect and resume, on a timer, and with backoff after failures.
- `HttpSyncTransport` for the reference server, and `package:outbox_sync/testing.dart`, an in-memory server for tests.
