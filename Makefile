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

.PHONY: help sdk get generate up down test e2e lint format smoke publish-check build-example bench seed

help: ## List the commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  make %-14s %s\n", $$1, $$2}'

sdk: ## Build the Docker image of the pinned Flutter SDK (once per version)
	docker build -f tool/flutter.Dockerfile --build-arg FLUTTER_VERSION=$(FLUTTER_VERSION) -t $(SDK_IMAGE) tool

get: ## Fetch dependencies for the workspace, the server and the example app, from the lockfiles
	$(RUN) 'dart pub get --enforce-lockfile && (cd server && dart pub get --enforce-lockfile) && cd example && flutter pub get --enforce-lockfile'

generate: get ## Regenerate the drift code (committed, so pub.dev users get it)
	$(RUN) 'cd $(PACKAGE) && dart run build_runner build'

up: ## Start the server in Compose and wait until it is healthy
	docker compose up -d --build --wait

down: ## Stop the stack and remove its containers
	docker compose down

test: get ## Run the protocol, package, server and example tests; the server's against Postgres too
	docker compose up -d --wait postgres
	$(DB_RUN) '(cd $(PROTOCOL) && dart test) && (cd $(PACKAGE) && dart test -x e2e --coverage-path=coverage/lcov.info) && (cd server && dart test) && (cd example && flutter test)'

e2e: get ## Two clients syncing through the real server and Postgres, over HTTP
	docker compose up -d --build --wait
	$(DB_RUN) 'cd $(PACKAGE) && dart test --tags e2e'

lint: get ## Definition of Done check, formatting and static analysis
	./scripts/check-dod.sh
	$(RUN) 'dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos'

format: ## Format all Dart code
	$(RUN) 'dart format .'

smoke: ## Server in Compose: call it, restart it, tear it down
	./scripts/smoke.sh

publish-check: get ## pub.dev dry run of both packages (see docs/publishing.md)
	$(RUN) '(cd $(PROTOCOL) && dart pub publish --dry-run) && (cd $(PACKAGE) && dart pub publish --dry-run)'

build-example: get ## Build the example app for the web
	$(RUN) 'cd example && flutter build web --release'

bench: ## Run the benchmark behind the README's number
	@echo "No benchmark yet. Add one and record the result in the README."

seed: ## Load demo data
	@echo "No seed data yet."
