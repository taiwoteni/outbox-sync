# 0005. No device clock decides anything

- Status: accepted
- Date: 2026-12-16

## Context

"Last write wins" needs an order for writes, and the obvious one is the time each device stamped on its edit. Device clocks drift, jump when the network time arrives, and are set by hand, sometimes years off. An edit stamped by a phone whose clock is a week fast would beat every edit made that week.

## Options considered

1. Device timestamps: easy to explain, and wrong whenever a clock is.
2. Hybrid logical clocks: bounded skew, and the right tool when devices sync with each other. More to build and test, and still trusts each clock within a bound.
3. The server orders everything: each applied edit takes the next number from one sequence (ADR 0002), and an edit names the version it was based on.

## Decision

Option 3. Versions, cursors and conflict checks all use the server's numbers. "Last write wins" means the last edit to reach the server, not the last one made. The only times the package records on a device (`Synced.updatedAt`, the outbox's `createdAt`) are for display and are never compared. The only clock that matters is the database's, for when tombstones expire (ADR 0004).

## Consequences

A wrong device clock changes nothing. The cost is in what "last" means: an edit made offline on Monday and synced on Friday overwrites one made online on Wednesday, under last write wins. That is one reason field merge is the default (ADR 0003): a clash it can't settle is shown instead of decided by arrival order. It also needs a server in the middle, so devices can't sync with each other directly.
