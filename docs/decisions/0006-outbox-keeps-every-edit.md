# 0006. The outbox keeps every edit, in order, each applied once

- Status: accepted
- Date: 2026-12-16

## Context

A device offline for a day may edit the same record ten times. When it reconnects, the edits have to reach the server in order, a retry after a lost answer must not apply anything twice, and a conflict halfway through must not leave half the edits applied. The server gives each applied edit its version from one sequence (ADR 0002), so a device can't know in advance the version its second edit will be based on.

## Options considered

1. Keep only the latest state of each record, and send it once: less to send, but a conflict can't tell which fields this device changed, and an app can't show what is waiting.
2. Keep every edit, each sent with a base version: the device would have to guess versions the server hasn't assigned yet.
3. Keep every edit. The first edit of a record in a push names its base version; each later one names the edit it follows, by that edit's id. Each edit has a client-made id the server remembers.

## Decision

Option 3. The outbox is a table in the device's database, written in the same transaction as the record, so a crash never separates them. Every edit gets a random mutation id. The server applies an edit only if the record is at its base version, or at the version the edit it follows produced. It records each applied id, and answers a repeat with "duplicate" and the original version, so a retried push is harmless. When one edit of a record conflicts, every later edit of that record conflicts too. The device then drops them all and queues one edit with the merged result.

## Consequences

Pushes carry every edit, so a long offline spell costs more requests: 10,000 queued edits take 25 requests and 6.1 s on one machine (see the README). Edits to different records never block each other on the server. Mutation ids are pruned with tombstones (ADR 0004): an edit resent after that meets a conflict instead of a duplicate. Settling that conflict finds nothing left to change, because the server already has the edit, so nothing is applied twice.
