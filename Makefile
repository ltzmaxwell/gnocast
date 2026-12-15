.PHONY: test test-contracts test-indexer build-indexer build-web dev clean

PATH := /opt/homebrew/bin:/usr/local/go/bin:/Users/maxwell/go/bin:$(PATH)

test: test-contracts test-indexer

test-contracts:
	./scripts/test-contracts.sh

test-indexer:
	cd indexer && go test -v -race ./...

build-indexer:
	mkdir -p bin
	cd indexer && go build -o ../bin/gnocast-indexer ./cmd/gnocast-indexer

build-web:
	cd web && npm run build

dev:
	./scripts/dev.sh --demo

clean:
	rm -rf bin .dev-data web/dist
