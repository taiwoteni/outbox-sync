# 0004. Deletes are tombstones, a delete beats an edit, and tombstones expire

- Status: accepted
- Date: 2026-12-16

## Context

A pull returns the records that changed since the device's cursor. A record that is simply removed from the server's table never shows up in a pull, so other devices would keep it forever. And a delete can race an edit: one device deletes a task while another, offline, renames it.

## Options considered

1. Remove the row: nothing to store, but other devices never learn of the delete.
2. Keep a tombstone (the row with no data and a new version) forever: every device learns of every delete, but the table only grows.
3. Keep tombstones for a retention window, then drop them, and tell a device whose cursor is older than the newest dropped tombstone to pull everything again.

When a delete races an edit:

1. The edit wins and brings the record back: nothing is lost, but a deleted item reappears because a stale device came online.
2. The delete wins, from whichever side, and the losing edits are kept on the device that made them.

## Decision

Option 3, with the delete winning. A delete is a tombstone with its own version, so it travels in pulls like any change. Tombstones, and the mutation ids kept for deduplication, are pruned after `TOMBSTONE_RETENTION_HOURS` (720, 30 days, by default), by the database's clock. The server keeps a prune horizon: the newest version it dropped. A pull with a cursor below it gets a resync answer, and the device pulls from zero. Records that full pull doesn't return are removed, unless they have edits waiting or a conflict to show.

A device that edited a record someone else deleted ends with the record deleted, and its edits in `ConflictInfo.deletedRemotely`. `restoreConflict` puts it back as a new record.

## Consequences

A device offline for longer than the retention window still converges, at the cost of one full pull. Deletes are never undone by accident, but an app must show `deletedRemotely` conflicts, or the edits in them are lost quietly when dismissed. Restoring a deleted record works while its tombstone exists: once pruned, the restore meets no record at the version it expects, and shows the same conflict again.
