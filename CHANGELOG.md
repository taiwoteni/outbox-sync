# Changelog

All notable changes to this project are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

The packages' own changelogs, shown on pub.dev, are `packages/outbox_sync/CHANGELOG.md` and `packages/outbox_sync_protocol/CHANGELOG.md`.

## [Unreleased]

## [0.1.0] - 2026-12-17

### Added

- `outbox_sync`: the client package. A local drift store, an ordered outbox applied once by mutation id, push and cursor-based pull with full resync, conflict strategies per collection (field merge by default, or last write wins), and background sync with backoff.
- `outbox_sync_protocol`: the wire format the client and server share.
- The reference server, on shelf and Postgres: version checks, deduplication, tombstones pruned after a retention window, and pushes committed in version order.
- A demo with two devices side by side, served by Compose with starter tasks.
- Tests: a conflict matrix (32 of 32 cases), network fault runs (lost answers, duplicates, late replays, flapping), contract tests for the in-memory and Postgres stores, and two clients end to end over HTTP.
- `make bench`: 10,000 queued edits sync in 6.1 s after reconnecting.
- Decision records, architecture, failure modes and a guide to how conflicts are resolved.

The project was created from [template-flutter-package](https://github.com/taiwoteni/template-flutter-package).

[Unreleased]: https://github.com/taiwoteni/outbox-sync/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/taiwoteni/outbox-sync/releases/tag/v0.1.0
