#!/usr/bin/env bash
set -euo pipefail

# Launch both the GnoCast indexer (demo mode by default) and web UI locally.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="/opt/homebrew/bin:/usr/local/go/bin:/Users/maxwell/go/bin:$PATH"

MODE_FLAG="${1:---demo}"
DATA_DIR="${DATA_DIR:-$ROOT/.dev-data}"

if [ ! -x "$ROOT/bin/gnocast-indexer" ]; then
  echo "==> Building gnocast-indexer..."
  (cd "$ROOT/indexer" && go build -o "$ROOT/bin/gnocast-indexer" ./cmd/gnocast-indexer)
fi

"$ROOT/bin/gnocast-indexer" --addr :8787 --data "$DATA_DIR" "$MODE_FLAG" &
IDX_PID=$!
trap 'kill "$IDX_PID" 2>/dev/null || true' EXIT

echo "==> Starting GnoCast Web UI on http://localhost:5173 (proxying /api -> :8787)"
(cd "$ROOT/web" && npm run dev)
