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
| `example/` | The demo: two devices side by side, each with its own database and network switch. Served as a web page by Compose |

More detail in [docs/architecture.md](docs/architecture.md).

## Quick start

Needs Docker. Nothing else: the Flutter SDK runs in a container.

```sh
git clone https://github.com/taiwoteni/outbox-sync.git
cd outbox-sync
cp .env.example .env
make sdk     # once: builds the pinned Flutter SDK image
make up      # the demo at http://localhost:8081, the server at :8080, and Postgres
make test    # every unit and contract test, the server's against Postgres too
make e2e     # two clients syncing through the real server, over HTTP
```

`docker compose up` on its own starts the same stack. The first build takes a few minutes, because it compiles the demo with Flutter.

## The demo

Two devices, Phone and Laptop, on one page. Each has its own SQLite database, running in the browser as WebAssembly, and its own network switch. They share nothing but the server. Five starter tasks walk through what to try.

Turn the Phone's network off and edit there: its edits wait in the outbox, marked pending.

![Phone offline with two edits waiting; the Laptop up to date](docs/images/demo-offline.png)

Rename the same task on the Laptop, then turn the Phone's network back on. Its two edits reach the server in order. The task it ticked off merges cleanly. The rename clashes, so the Laptop's title stays and the Phone keeps its own in a conflict you settle with one tap: keep theirs or keep mine.

![After reconnecting: one task merged, one renamed on both devices and marked as a conflict](docs/images/demo-conflict.png)

The app is in [example/](example/), with notes on how it's built in [example/README.md](example/README.md).

## The numbers

**32 of 32 conflict cases pass**: every pairing of a local change (edit a field, make the same edit as the server, two queued edits, delete) against a racing server change (edit the same field, edit another field, delete), under both strategies, plus two devices creating the same record offline. Each expected result is written out by hand. See [docs/conflict-matrix.md](docs/conflict-matrix.md).

**10,000 edits queued offline sync in 6.1 s after reconnecting, or 9.1 s with 100 ms added to each request.** The time covers every push and the pull after them, through the reference server into Postgres, with each edit checked as applied exactly once.

| Queued edits | Added latency | Sync time (median) | Edits per second | Requests | Range of 3 runs | Time to queue them |
| ---: | ---: | ---: | ---: | ---: | --- | ---: |
| 1,000 | 0 ms | 0.64 s | 1,558 | 3 | 0.61 s to 0.75 s | 1.38 s |
| 1,000 | 100 ms | 0.97 s | 1,033 | 3 | 0.96 s to 1.04 s | 1.22 s |
| 10,000 | 0 ms | 6.10 s | 1,638 | 25 | 5.97 s to 6.38 s | 13.67 s |
| 10,000 | 100 ms | 9.05 s | 1,105 | 25 | 8.96 s to 9.25 s | 14.47 s |

How it was measured: `make bench`, on an Apple M3 Pro with Docker Desktop (12 CPUs, 8 GB), with the client, server and Postgres in containers on one machine. Each run empties the server database and the client's SQLite file first. A quarter of the edits create records and the rest change them, three edits per record. About three quarters of the sync time is spent waiting on the server, which runs four statements per edit.

## Failure modes and limits

<!-- The two or three that matter most. The full list is in docs/failure-modes.md. -->

See [docs/failure-modes.md](docs/failure-modes.md).

## Decisions

Recorded in [docs/decisions/](docs/decisions/), one file per decision.

## Future work

<!-- Anything from the "won't build" list goes here, not into the code. -->

## Licence

[MIT](LICENSE)
