#!/usr/bin/env bash
# Starts the server in Compose, pushes and pulls through it, restarts it, and stops the stack again.
set -euo pipefail

port="${APP_PORT:-8080}"
base="http://localhost:${port}"

docker compose up -d --build --wait
trap 'docker compose down' EXIT

fail() { echo "smoke test failed: $1" >&2; docker compose logs server >&2; exit 1; }

[ "$(curl -fsS "$base/health/live")" = "ok" ] || fail "/health/live did not return ok"

push='{"mutations":[{"id":"smoke-1","collection":"tasks","recordId":"a","kind":"put","patch":{"title":"Smoke"}}]}'
first="$(curl -fsS -X POST -H 'content-type: application/json' -d "$push" "$base/sync/push")"
case "$first" in *'"status":"applied"'*) ;; *) fail "push was not applied: $first" ;; esac
again="$(curl -fsS -X POST -H 'content-type: application/json' -d "$push" "$base/sync/push")"
case "$again" in *'"status":"duplicate"'*) ;; *) fail "a repeated push was not a duplicate: $again" ;; esac

page="$(curl -fsS "$base/sync/pull?cursor=0")"
case "$page" in *'"title":"Smoke"'*) ;; *) fail "pull did not return the pushed record: $page" ;; esac

status="$(curl -s -o /dev/null -w '%{http_code}' "$base/sync/pull?limit=0")"
[ "$status" = "400" ] || fail "a bad request returned $status, not 400"

docker compose restart server >/dev/null
docker compose up -d --wait >/dev/null
[ "$(curl -fsS "$base/health/live")" = "ok" ] || fail "not live after a restart"

echo "smoke test passed: health, push, duplicate, pull, bad request and restart all behave"
