# 0002. The pull cursor is one server sequence, with writes committed in order

- Status: accepted
- Date: 2026-12-16

## Context

A client pulls "what changed since I last looked", and has to see every change exactly once, even while other clients write. Device clocks can't order changes: they drift, and people set them by hand. In Postgres, a sequence alone isn't enough either. Values are drawn when a transaction runs, not when it commits, so version 11 can commit before 10. A pull that sees 11 moves its cursor past 10 and never sees it.

## Options considered

1. Timestamps (server `now()`): no sequence, but ties and commit-order gaps have the same problem, worse.
2. A global sequence, and pulls only up to the oldest open transaction's snapshot (`pg_snapshot_xmin`): writes stay concurrent, but the cursor logic is subtle and hard to test.
3. A global sequence, and every write transaction holds one advisory lock until it commits: versions commit in the order they were drawn, and a pull's cursor is the last version it saw.

## Decision

Option 3. Each record's version is drawn from one sequence (`sync_version`) inside a transaction that holds `pg_advisory_xact_lock` for the whole push. Pulls take no lock.

The test "concurrent pushes never let a pull skip a version" runs eight writers against a polling reader. With the lock removed, it failed on 3 of 3 runs. With it in place, it passed on 5 of 5.

## Consequences

Pushes from all clients are serialised on the server. That is fine for a reference server, and a deliberate limit: a busy deployment would need option 2, or a cursor per partition. Base versions and conflict checks use the same numbers, so no device clock is ever compared.
