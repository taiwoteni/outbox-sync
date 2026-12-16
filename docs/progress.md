# Progress

One entry per week, newest first. On Monday write three outcomes; on Friday mark each done or not, with a line on why.

## Week of 2026-12-14

- [x] Local store on drift: records as JSON rows, each with its last server copy and the version its edits build on.
- [x] Outbox: every edit kept in order, sent with a base version or the edit it follows, applied once by mutation id.
- [x] Public API: typed collections, watch streams with pending, synced and conflicted states, and `syncNow`.

Notes: conflict resolution (field merge and last-write-wins, delete wins) and pull with full resync came in early, because the store's design depended on them. The server left the Dart workspace: one package with build hooks (sqlite3, through drift) stops `dart compile exe` for every member. Next: the Postgres store behind the server's `SyncStore`, the HTTP transport, and the sync schedule with backoff.
