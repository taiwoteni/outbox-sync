# 0003. Field merge is the default, and a clash keeps the server's value

- Status: accepted
- Date: 2026-12-16

## Context

Two devices often edit the same record while one is offline: one ticks a task off, the other renames it. The server applies an edit only if the record is still at the version the edit was based on, so the device that syncs second always meets a conflict. Something has to decide what that device ends up with. Whatever is chosen runs without a person present, during a background sync.

## Options considered

1. Last write wins for the whole record: simple, but the tick or the rename is lost, even though they touched different fields.
2. Field merge, and on a clash the local value wins: no data loss on this device, but it silently overwrites a value another device already saw confirmed.
3. Field merge, and on a clash the server's value stays, with the local value kept aside for the app to show.
4. Ask the user on every conflict: no guessing, but it blocks sync until someone answers, and most conflicts touch different fields and need no answer.
5. CRDTs: merges without conflicts, but a different data model and a much bigger package. On the plan's "won't build" list.

## Decision

Option 3 is the default for every collection. A three-way merge compares each top-level field with the last copy both sides shared. A field only one side changed keeps that change. A field both changed to different values keeps the server's value, and the local value goes into `Synced.conflict` until the app calls `dismissConflict` or `restoreConflict`. Option 1 stays available per collection, as `ConflictStrategy.lastWriteWins`, for records that only make sense whole.

## Consequences

Edits to different fields never conflict for the user. A clash is never silent: the record's state becomes `conflicted` and `watchConflicts` lists it, so the app has to offer a way to look. The merge is per top-level field, so a nested object counts as one value: two devices changing different keys inside it clash. Every pairing of local and server change under both strategies is a case in [the conflict matrix](../conflict-matrix.md), 32 of 32 passing.
