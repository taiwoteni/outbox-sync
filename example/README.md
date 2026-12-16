# example

The `outbox_sync` demo: two devices, Phone and Laptop, side by side, syncing a task list through the reference server. Each has its own database and a network switch, so you can make them edit offline and watch what happens when they reconnect. Every list and badge comes from the package's watch streams, through `StreamBuilder`.

## In the browser, through Compose

From the repo root, `make up` (or `docker compose up`) serves it at http://localhost:8081. nginx serves the page and passes `/sync` to the server, so both come from one origin. On start it loads five starter tasks, without touching tasks that already exist.

SQLite runs in the page as WebAssembly. The build downloads `web/sqlite3.wasm` from the sqlite3 package's release and checks its sha256 (see `tool/fetch-sqlite-wasm.sh`). The file isn't committed, and its version is pinned to the `sqlite3` package in `pubspec.lock`.

## Elsewhere

The web page is the build that CI checks. The `android/` and `ios/` folders are Flutter's stock ones and haven't been tried. To experiment, use the Flutter version pinned in `pubspec.yaml` (`environment: flutter`) and point the app at the server with `--dart-define=SYNC_SERVER_URL=http://<your machine's address>:8080`. Both platforms block plain HTTP by default, so allow it for that address first. Off the web each device's database is in memory: a restart starts again from what the server holds.

## Tests

`test/widget_test.dart` runs both devices against `MemorySyncServer` from `package:outbox_sync/testing.dart`: adding a task, a conflict settled with "Keep mine", and the network switch. From the repo root, `make test` runs them in Docker.
