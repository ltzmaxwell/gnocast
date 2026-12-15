#!/usr/bin/env bash
set -euo pipefail

# Deploy GnoCast contracts (fpmm -> oracle -> markets) to Onyx testnet or gnoland-1 mainnet.
#
# Usage:
#   KEY_NAME=maxwell CHAIN_ID=onyx-1 REMOTE=https://rpc.onyx.gno.land:443 ./scripts/deploy-contracts.sh
#   KEY_NAME=maxwell CHAIN_ID=gnoland-1 REMOTE=https://rpc.gno.land:443 ./scripts/deploy-contracts.sh

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="/usr/local/go/bin:/Users/maxwell/go/bin:$PATH"

KEY_NAME="${KEY_NAME:?Set KEY_NAME (your gnokey key name)}"
CHAIN_ID="${CHAIN_ID:-onyx-1}"
REMOTE="${REMOTE:-https://rpc.onyx.gno.land:443}"
GAS_FEE="${GAS_FEE:-1000000ugnot}"
GAS_WANTED="${GAS_WANTED:-10000000}"
MAX_DEPOSIT="${MAX_DEPOSIT:-50000000ugnot}"
DRY_RUN="${DRY_RUN:-0}"

deploy_pkg() {
  local pkg_path="$1"
  local pkg_dir="$ROOT/contracts/examples/$pkg_path"
  echo "==> Deploying $pkg_path (chain=$CHAIN_ID, remote=$REMOTE)"
  local cmd=(
    gnokey maketx addpkg
    -pkgpath "$pkg_path"
    -pkgdir "$pkg_dir"
    -gas-fee "$GAS_FEE"
    -gas-wanted "$GAS_WANTED"
    -max-deposit "$MAX_DEPOSIT"
    -chainid "$CHAIN_ID"
    -remote "$REMOTE"
    -broadcast
    "$KEY_NAME"
  )
  if [ "$DRY_RUN" = "1" ]; then
    echo "[dry-run] ${cmd[*]}"
  else
    "${cmd[@]}"
  fi
}

# Deploy strictly in dependency order:
deploy_pkg "gno.land/p/ltzmaxwell/gnocast/fpmm"
deploy_pkg "gno.land/r/ltzmaxwell/gnocast/oracle"
deploy_pkg "gno.land/r/ltzmaxwell/gnocast/markets"

echo "Done! Note: on gnoland-1 (inert policy), wait for package approval before calling CreateMarket."
