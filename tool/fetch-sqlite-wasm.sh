#!/usr/bin/env sh
# Fetches sqlite3.wasm, SQLite compiled to WebAssembly, for the example's web build.
# It comes from the sqlite3.dart release matching the sqlite3 package drift resolves to,
# and is checked against its sha256 before use. Not committed: see example/web/.gitignore.
set -eu

VERSION=3.9.3
SHA256=e7451780e78c56ff864fe9317a0fbcd6aeb2e8de3beba7f5efd963202f7ec3d9
dest="${1:-example/web/sqlite3.wasm}"

if [ -f "$dest" ] && echo "$SHA256  $dest" | sha256sum -c - >/dev/null 2>&1; then
  exit 0 # already here and intact
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
curl -sSfL -o "$tmp" "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-${VERSION}/sqlite3.wasm"
echo "$SHA256  $tmp" | sha256sum -c - >/dev/null || { echo "sqlite3.wasm failed its checksum" >&2; exit 1; }
mv "$tmp" "$dest"
chmod 644 "$dest"
trap - EXIT
echo "fetched sqlite3.wasm $VERSION"
