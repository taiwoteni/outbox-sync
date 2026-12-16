# The reference server as a small image: an AOT-compiled binary on the minimal runtime the
# Dart image provides, with no shell and no SDK. Built from the repo root, because the
# server depends on the protocol package by path. The client package isn't copied: the
# server never needs drift or SQLite.
FROM dart:3.14.3 AS build
WORKDIR /app

# Dependencies first, so editing code doesn't refetch them.
COPY packages/outbox_sync_protocol/pubspec.yaml packages/outbox_sync_protocol/
COPY server/pubspec.yaml server/pubspec.lock server/
RUN cd server && dart pub get --enforce-lockfile

COPY packages/outbox_sync_protocol/ packages/outbox_sync_protocol/
COPY server/ server/
RUN cd server && dart pub get --enforce-lockfile --offline \
  && dart compile exe bin/server.dart -o /app/server.bin

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /app/server.bin /app/server
# Not root: nobody's uid and gid. The binary needs no file access.
USER 65534:65534
ENV PORT=8080
EXPOSE 8080
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=10 CMD ["/app/server", "healthcheck"]
ENTRYPOINT ["/app/server"]
