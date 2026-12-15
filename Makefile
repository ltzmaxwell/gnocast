.PHONY: test test-contracts test-indexer test-judge-bot build-indexer build-judge-bot build-web dev clean

PATH := /opt/homebrew/bin:/usr/local/go/bin:/Users/maxwell/go/bin:$(PATH)

test: test-contracts test-indexer test-judge-bot

test-contracts:
	./scripts/test-contracts.sh

test-indexer:
	cd indexer && go test -v -race ./...

test-judge-bot:
	cd judge-bot && go test -v -race ./...

build-indexer:
	mkdir -p bin
	cd indexer && go build -o ../bin/gnocast-indexer ./cmd/gnocast-indexer

build-judge-bot:
	mkdir -p bin
	cd judge-bot && go build -o ../bin/gnocast-judge-bot ./cmd/gnocast-judge-bot

build-web:
	cd web && npm run build

dev:
	./scripts/dev.sh --demo

clean:
	rm -rf bin .dev-data web/dist
