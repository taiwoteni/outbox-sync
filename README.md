# outbox_sync

[![CI](https://github.com/taiwoteni/outbox-sync/actions/workflows/ci.yml/badge.svg)](https://github.com/taiwoteni/outbox-sync/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Offline-first sync for Dart and Flutter: a local drift store, an ordered outbox, cursor-based pull and per-collection conflict strategies, with a reference server.

## The problem

On a weak or patchy connection, an app that waits for the server before saving loses edits, freezes, or saves the same edit twice when a retry lands after a lost response. Apps that save locally first then have to sync those edits in order, apply each exactly once, and settle edits that raced another device, without trusting any device's clock.

## Architecture

```mermaid
flowchart LR
    app([Your app]) -->|reads and writes| store[(Local drift store)]
    store --> outbox[(Outbox: every edit, in order)]
    outbox -->|push: mutations with base versions| server[Reference server]
    server -->|applied / duplicate / conflict| store
    server -->|pull: changes since a cursor| store
    protocol{{outbox_sync_protocol}} -.- store
    protocol -.- server
```

| Folder | What it is |
| --- | --- |
| `packages/outbox_sync/` | The client package: local store, outbox, sync and conflict strategies. Published to pub.dev |
| `packages/outbox_sync_protocol/` | The wire format both sides share. Published to pub.dev |
| `server/` | The reference server, on shelf |
| `example/` | A Flutter app that uses the package |

More detail in [docs/architecture.md](docs/architecture.md).

## Quick start

Needs Docker. Nothing else: the Flutter SDK runs in a container.

```sh
git clone https://github.com/taiwoteni/outbox-sync.git
cd outbox-sync
cp .env.example .env
make sdk     # once: builds the pinned Flutter SDK image
make up      # the server and Postgres, at http://localhost:8080
make test    # every unit and contract test, the server's against Postgres too
make e2e     # two clients syncing through the real server, over HTTP
```

To run the example app on a phone or a desktop, use a local Flutter SDK of the version in `example/pubspec.yaml`:

```sh
cd example && flutter run
```

## The number

<!-- One hard number: a benchmark, a tested invariant, or a measured latency. -->

| Metric | Result | How it was measured |
| --- | --- | --- |
| | | Machine, conditions, and the exact command |

## Failure modes and limits

<!-- The two or three that matter most. The full list is in docs/failure-modes.md. -->

See [docs/failure-modes.md](docs/failure-modes.md).

## Decisions

Recorded in [docs/decisions/](docs/decisions/), one file per decision.

## Future work

<!-- Anything from the "won't build" list goes here, not into the code. -->

## Licence

[MIT](LICENSE)
