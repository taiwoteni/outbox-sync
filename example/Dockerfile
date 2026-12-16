# The demo as a web page: the Flutter app built with the pinned SDK, served by nginx,
# which also proxies /sync and /health to the server so the page needs no CORS.
# Built from the repo root, because the app uses the packages by path.
FROM debian:trixie-20261123-slim AS sdk
ARG FLUTTER_VERSION=3.50.3
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
  && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git /opt/flutter
ENV PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:$PATH CI=true
RUN flutter config --no-analytics --no-cli-animations --no-enable-android --no-enable-ios \
  && flutter precache --web --no-android --no-ios --no-linux --no-macos --no-windows --no-fuchsia

FROM sdk AS build
WORKDIR /src
COPY packages/outbox_sync_protocol/ packages/outbox_sync_protocol/
COPY packages/outbox_sync/ packages/outbox_sync/
COPY example/ example/
COPY tool/fetch-sqlite-wasm.sh tool/
RUN ./tool/fetch-sqlite-wasm.sh example/web/sqlite3.wasm \
  && cd example && flutter pub get --enforce-lockfile && flutter build web --release

FROM nginx:1.30.9-alpine
COPY example/nginx.conf /etc/nginx/conf.d/default.conf
# Runs before nginx starts: loads the demo's starter tasks (see the script).
COPY --chmod=755 example/seed.sh /docker-entrypoint.d/40-seed-demo.sh
COPY --from=build /src/example/build/web /usr/share/nginx/html
HEALTHCHECK --interval=5s --timeout=3s --retries=10 CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1
