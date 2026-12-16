#!/usr/bin/env bash
# Starts the server and Postgres in Compose, pushes and pulls through them, restarts the
# server to check the data is still there, and stops the stack again (keeping its volume).
set -euo pipefail

port="${APP_PORT:-8080}"
base="http://localhost:${port}"
id="smoke-$(date +%s)-$$" # unique, so reruns against the same volume still apply

docker compose up -d --build --wait
trap 'docker compose down' EXIT

fail() { echo "smoke test failed: $1" >&2; docker compose logs >&2; exit 1; }
push_once() {
  curl -fsS -X POST -H 'content-type: application/json' \
    -d "{\"mutations\":[{\"id\":\"$id\",\"collection\":\"smoke\",\"recordId\":\"$id\",\"kind\":\"put\",\"patch\":{\"title\":\"Smoke\"}}]}" \
    "$base/sync/push"
}

[ "$(curl -fsS "$base/health/live")" = "ok" ] || fail "/health/live did not return ok"

first="$(push_once)"
case "$first" in *'"status":"applied"'*) ;; *) fail "push was not applied: $first" ;; esac
version="$(printf '%s' "$first" | sed -E 's/.*"version":([0-9]+).*/\1/')"
again="$(push_once)"
case "$again" in *"\"status\":\"duplicate\",\"version\":$version"*) ;; *) fail "a repeated push was not a duplicate of v$version: $again" ;; esac

pull() { curl -fsS "$base/sync/pull?cursor=$((version - 1))&limit=1"; }
case "$(pull)" in *"\"id\":\"$id\""*) ;; *) fail "pull did not return the pushed record" ;; esac

status="$(curl -s -o /dev/null -w '%{http_code}' "$base/sync/pull?limit=0")"
[ "$status" = "400" ] || fail "a bad request returned $status, not 400"

docker compose restart server >/dev/null
docker compose up -d --wait >/dev/null
[ "$(curl -fsS "$base/health/live")" = "ok" ] || fail "not live after a restart"
case "$(pull)" in *"\"id\":\"$id\""*) ;; *) fail "the record was lost in a restart" ;; esac

echo "smoke test passed: health, push, duplicate, pull, bad request, restart and persistence all behave"
