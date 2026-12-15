#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GNOROOT="${GNOROOT:-/Users/maxwell/workbench/gno/gno}"
export PATH="/usr/local/go/bin:/Users/maxwell/go/bin:$PATH"

if ! command -v gno >/dev/null 2>&1; then
  echo "error: gno binary not found in PATH" >&2
  exit 1
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/gnocast-gnoroot.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT
export GNOHOME="$TMP_ROOT/gnohome"
mkdir -p "$GNOHOME/pkg/mod/gno.land/p" "$GNOHOME/pkg/mod/gno.land/r"

mkdir -p "$TMP_ROOT/examples/gno.land/p/ltzmaxwell" "$TMP_ROOT/examples/gno.land/r/ltzmaxwell"
touch "$TMP_ROOT/gnowork.toml"
ln -s "$GNOROOT/gnovm" "$TMP_ROOT/gnovm"
cp -R "$GNOROOT/examples/gno.land/p/nt" "$TMP_ROOT/examples/gno.land/p/nt"
cp -R "$GNOROOT/examples/gno.land/p/moul" "$TMP_ROOT/examples/gno.land/p/moul"
cp -R "$GNOROOT/examples/gno.land/p/onbloc" "$TMP_ROOT/examples/gno.land/p/onbloc"
cp -R "$ROOT/contracts/examples/gno.land/p/ltzmaxwell/gnocast" "$TMP_ROOT/examples/gno.land/p/ltzmaxwell/gnocast"
cp -R "$ROOT/contracts/examples/gno.land/r/ltzmaxwell/gnocast" "$TMP_ROOT/examples/gno.land/r/ltzmaxwell/gnocast"

PKGS=(
  "examples/gno.land/p/ltzmaxwell/gnocast/fpmm"
  "examples/gno.land/r/ltzmaxwell/gnocast/oracle"
  "examples/gno.land/r/ltzmaxwell/gnocast/markets"
)

for rel in "${PKGS[@]}"; do
  dir="$TMP_ROOT/$rel"
  if [ -f "$dir/gnomod.toml" ]; then
    echo "==> gno lint $rel"
    (cd "$dir" && gno lint -root-dir "$TMP_ROOT" .)
    echo "==> gno test $rel"
    (cd "$dir" && gno test -v -root-dir "$TMP_ROOT" .)
  fi
done
