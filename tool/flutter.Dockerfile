# The pinned Flutter SDK, for running format, analyze, tests and builds in Docker.
# Flutter's Linux download is x64 only, so this clones the release tag instead; the first
# `flutter` run then fetches the Dart SDK for the machine's own architecture (x64 or arm64).
#
# Built by `make sdk`. The version comes from example/pubspec.yaml (environment: flutter).
FROM debian:trixie-20261123-slim

ARG FLUTTER_VERSION
RUN test -n "$FLUTTER_VERSION" || (echo "FLUTTER_VERSION is required" >&2; exit 1)

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
  && rm -rf /var/lib/apt/lists/*

RUN git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git /opt/flutter \
  && git config --global --add safe.directory /opt/flutter

ENV PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:$PATH \
    PUB_CACHE=/pub-cache \
    CI=true

RUN flutter config --no-analytics --no-cli-animations --no-enable-android --no-enable-ios \
  && dart --disable-analytics \
  && flutter precache --web --no-android --no-ios --no-linux --no-macos --no-windows --no-fuchsia \
  && flutter --version

# The repo is mounted here; git inside the container needs to trust it.
RUN git config --global --add safe.directory '*'
WORKDIR /work
