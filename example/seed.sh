#!/bin/sh
# Loads the demo's starter tasks into the server. The web image runs it before nginx
# starts (from /docker-entrypoint.d), when Compose has already seen the server healthy;
# `make seed` runs it again.
#
# Each push has no base version, which the server reads as "only if this task doesn't
# exist yet": a restart never brings back a task you deleted or undoes an edit. A
# failure is logged and never stops the page from being served.
set -u

url="${SEED_SERVER_URL:-http://server:8080}/sync/push"

# task <n> <title> <done>: a put of record demo-<n> by mutation seed-<n>.
task() {
  printf '{"id":"seed-%s","collection":"tasks","recordId":"demo-%s","kind":"put","patch":{"title":"%s","done":%s,"createdAt":%s}}' \
    "$1" "$1" "$2" "$3" "$1"
}

body="{\"mutations\":[$(task 1 'Open the demo' true),$(task 2 "Turn the Phone's network off" false),$(task 3 'Rename this task on both devices' false),$(task 4 'Turn the network back on and settle the conflict' false),$(task 5 'Delete a task the offline device just edited' false)]}"

if wget -q -O /dev/null -T 10 --header 'content-type: application/json' --post-data "$body" "$url"; then
  echo "seed: demo tasks loaded (any that already existed were left as they are)"
else
  echo "seed: could not reach $url, so the demo starts empty" >&2
fi
exit 0
