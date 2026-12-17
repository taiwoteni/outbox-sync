# The same commands in every repo built from repo-starter, plus the Flutter ones.
#
# Dart and Flutter commands run in a Docker image of the pinned SDK (`make sdk` builds it),
# so your own Flutter install doesn't need to match. LOCAL=1 runs them with the `flutter`
# and `dart` on your PATH instead; CI does that, after installing the pinned version.

-include .env
export

FLUTTER_VERSION := $(shell sed -n 's/^  flutter: *//p' example/pubspec.yaml)
SDK_IMAGE := flutter-sdk:$(FLUTTER_VERSION)
PACKAGE := packages/outbox_sync
PROTOCOL := packages/outbox_sync_protocol

ifeq ($(LOCAL),1)
RUN := sh -c
DB_RUN := sh -c
TEST_DATABASE_URL ?= postgresql://outbox:$(or $(POSTGRES_PASSWORD),outbox)@localhost:$(or $(POSTGRES_PORT),55432)/outbox_test?sslmode=disable
SYNC_SERVER_URL ?= http://localhost:$(or $(APP_PORT),8080)
else
RUN := docker run --rm -v "$(CURDIR)":/work -v flutter-pub-cache:/pub-cache $(SDK_IMAGE) sh -c
# On the Compose network, so tests reach Postgres and the server by service name.
DB_RUN := docker run --rm --network outbox-sync_default -e TEST_DATABASE_URL -e SYNC_SERVER_URL -v "$(CURDIR)":/work -v flutter-pub-cache:/pub-cache $(SDK_IMAGE) sh -c
TEST_DATABASE_URL ?= postgresql://outbox:$(or $(POSTGRES_PASSWORD),outbox)@postgres:5432/outbox_test?sslmode=disable
SYNC_SERVER_URL ?= http://server:8080
endif
export TEST_DATABASE_URL SYNC_SERVER_URL

.PHONY: help sdk get generate up down test e2e matrix lint format smoke publish-check publish build-example bench seed

help: ## List the commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  make %-14s %s\n", $$1, $$2}'

sdk: ## Build the Docker image of the pinned Flutter SDK (once per version)
	docker build -f tool/flutter.Dockerfile --build-arg FLUTTER_VERSION=$(FLUTTER_VERSION) -t $(SDK_IMAGE) tool

get: ## Fetch dependencies for the workspace, the server and the example app, from the lockfiles
	$(RUN) 'dart pub get --enforce-lockfile && (cd server && dart pub get --enforce-lockfile) && cd example && flutter pub get --enforce-lockfile'

generate: get ## Regenerate the drift code (committed, so pub.dev users get it)
	$(RUN) 'cd $(PACKAGE) && dart run build_runner build'

up: ## Start the demo page, the server and Postgres, and wait until they are healthy
	docker compose up -d --build --wait

down: ## Stop the stack and remove its containers
	docker compose down

test: get ## Run the protocol, package, server and example tests; the server's against Postgres too
	docker compose up -d --wait postgres
	$(DB_RUN) '(cd $(PROTOCOL) && dart test) && (cd $(PACKAGE) && dart test -x e2e --coverage-path=coverage/lcov.info) && (cd server && dart test) && (cd example && flutter test)'

e2e: get ## Two clients syncing through the real server and Postgres, over HTTP
	docker compose up -d --build --wait server
	$(DB_RUN) 'cd $(PACKAGE) && dart test --tags e2e'

matrix: get ## Run the conflict matrix and write docs/conflict-matrix.md
	$(RUN) 'cd $(PACKAGE) && MATRIX_REPORT=../../docs/conflict-matrix.md dart test test/conflict_matrix_test.dart'

lint: get ## Definition of Done check, formatting and static analysis
	./scripts/check-dod.sh
	$(RUN) 'dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos'

format: ## Format all Dart code
	$(RUN) 'dart format .'

smoke: ## Whole stack in Compose: check the page, call the server, restart it, tear it down
	./scripts/smoke.sh

publish-check: get ## pub.dev dry run of both packages (see docs/publishing.md)
	$(RUN) '(cd $(PROTOCOL) && dart pub publish --dry-run) && (cd $(PACKAGE) && dart pub publish --dry-run)'

publish: ## Publish both packages to pub.dev: asks you to sign in, and can't be undone (see docs/publishing.md)
	@git diff --quiet && git diff --cached --quiet || { echo "Commit first: pub.dev gets what is checked in." >&2; exit 1; }
	docker run --rm -it --name outbox-sync-publish -v "$(CURDIR)":/work -v flutter-pub-cache:/pub-cache $(SDK_IMAGE) sh -c \
	  'cd /work/$(PROTOCOL) && dart pub publish && cd /work/$(PACKAGE) && dart pub publish'

build-example: get ## Build the example app for the web (fetches web/sqlite3.wasm, checked by sha256)
	$(RUN) './tool/fetch-sqlite-wasm.sh && cd example && flutter build web --release'

bench: get ## Time the sync of 1,000 and 10,000 queued edits, on a separate stack that is removed after
	APP_PORT=18080 POSTGRES_PORT=55433 docker compose -p outbox-sync-bench up -d --build --wait server
	docker run --rm --network outbox-sync-bench_default -v "$(CURDIR)":/work -v flutter-pub-cache:/pub-cache $(SDK_IMAGE) sh -c \
	  'dart run bench/bin/bench.dart --server http://server:8080 --database "postgresql://outbox:$(or $(POSTGRES_PASSWORD),outbox)@postgres:5432/outbox?sslmode=disable" --out docs/benchmark-results.md' \
	  ; status=$$?; APP_PORT=18080 POSTGRES_PORT=55433 docker compose -p outbox-sync-bench down -v; exit $$status

seed: ## Load the demo tasks again (the page does it on start; existing tasks are left alone)
	docker compose exec web /docker-entrypoint.d/40-seed-demo.sh
