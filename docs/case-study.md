# Case study

**Problem.** On a patchy connection, an app that waits for the server loses edits, or saves them twice when a retry lands after a lost answer. Saving on the device first only moves the problem: queued edits must reach the server in order and exactly once, and edits that raced another device must be settled without trusting any device's clock.

**Approach.** Every write goes to a local drift database and, in the same transaction, to an outbox. Each edit carries a client-made id and the server version it builds on. The server applies it only if the record is still at that version, and answers a repeat as a duplicate. A per-field merge settles most races; what it can't settle is kept for the app to show.

**Hardest trade-off.** The pull cursor is one server sequence, which only works if versions commit in the order they were drawn. I hold one lock per push, so the cursor is exact but writes are applied one at a time ([ADR 0002](decisions/0002-cursor-from-one-server-sequence.md)). The concurrency test only caught the race once the connection pool had more than one connection: the driver's default of one had hidden it.

**Result.** 32 of 32 conflict cases pass, and 10,000 edits queued offline sync in 6.1 s after reconnecting (`make bench`, median of three runs, on one machine).

**What I'd change.** Batch the server's reads per push: three quarters of sync time is spent there.
