# Progress

One entry per week, newest first. On Monday write three outcomes; on Friday mark each done or not, with a line on why.

## Week of 2026-12-14 (days 5 to 8)

- [x] Reference server on Postgres, behind the same `SyncStore` contract tests as the in-memory store, plus concurrency tests.
- [x] HTTP transport in the client, with problem details, timeouts and per-request headers.
- [x] Background sync: after writes (debounced), on reconnect and resume, on a slow timer, with backoff after failures.

Notes: the postgres driver's pool defaults to one connection, which had been hiding the commit-order race in ADR 0002. With ten connections and no write lock, a reader skipped versions on every run. Tombstones and mutation ids are pruned after a retention window (30 days by default). Next: the conflict test matrix with pass counts, and the fault-injecting transport.

## Week of 2026-12-14 (days 1 to 4)

- [x] Local store on drift: records as JSON rows, each with its last server copy and the version its edits build on.
- [x] Outbox: every edit kept in order, sent with a base version or the edit it follows, applied once by mutation id.
- [x] Public API: typed collections, watch streams with pending, synced and conflicted states, and `syncNow`.

Notes: conflict resolution (field merge and last-write-wins, delete wins) and pull with full resync came in early, because the store's design depended on them. The server left the Dart workspace: one package with build hooks (sqlite3, through drift) stops `dart compile exe` for every member. Next: the Postgres store behind the server's `SyncStore`, the HTTP transport, and the sync schedule with backoff.
