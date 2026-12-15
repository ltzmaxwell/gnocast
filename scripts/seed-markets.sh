#!/usr/bin/env bash
set -euo pipefail

# Seed initial curated GnoCast markets via gnokey maketx call after deployment & approval.
#
# Usage:
#   DRY_RUN=1 KEY_NAME=maxwell CHAIN_ID=onyx-1 REMOTE=https://rpc.onyx.gno.land:443 ./scripts/seed-markets.sh
#   KEY_NAME=maxwell CHAIN_ID=gnoland-1 REMOTE=https://rpc.gno.land:443 ./scripts/seed-markets.sh

export PATH="/usr/local/go/bin:/Users/maxwell/go/bin:$PATH"

KEY_NAME="${KEY_NAME:?Set KEY_NAME (your gnokey key name)}"
CHAIN_ID="${CHAIN_ID:-onyx-1}"
REMOTE="${REMOTE:-https://rpc.onyx.gno.land:443}"
MARKETS_PKG="${MARKETS_PKG:-gno.land/r/ltzmaxwell/gnocast/markets}"
GAS_FEE="${GAS_FEE:-1000000ugnot}"
GAS_WANTED="${GAS_WANTED:-8000000}"
MAX_DEPOSIT="${MAX_DEPOSIT:-20000000ugnot}"
DRY_RUN="${DRY_RUN:-0}"

NOW="$(date +%s)"

create_market() {
  local question="$1"
  local rubric="$2"
  local category="$3"
  local days="$4"
  local init_yes_bps="$5"
  local fee_bps="$6"
  local bond_ugnot="$7"
  local challenge_sec="$8"
  local seed_ugnot="$9"

  local close_time=$(( NOW + days * 86400 ))
  echo "==> Creating market: $question (seed=${seed_ugnot}ugnot, yes=${init_yes_bps}bps)"
  local cmd=(
    gnokey maketx call
    -pkgpath "$MARKETS_PKG"
    -func CreateMarket
    -args "$question"
    -args "$rubric"
    -args "$category"
    -args "$close_time"
    -args "$init_yes_bps"
    -args "$fee_bps"
    -args "$bond_ugnot"
    -args "$challenge_sec"
    -send "${seed_ugnot}ugnot"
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

# 1. Gno Ecosystem — Overflow Panics (#6611)
create_market \
  "Will Gno v1.9 ship with integer overflow panics enabled by default (#6611)?" \
  "Resolves YES if an official gnolang/gno v1.9.x release tag or gnoland-1 upgrade proposal enables checked integer overflow panics by default before close time. Resolves NO otherwise." \
  "Gno Ecosystem" 45 6200 100 50000000 86400 150000000

# 2. Crypto — GNOT Price Milestone
create_market \
  "Will GNOT trade above \$0.10 on CoinGecko before March 31, 2027?" \
  "Resolves YES if GNOT reaches or exceeds \$0.10 USD on CoinGecko historical OHLC at any time prior to 2027-03-31 23:59 UTC." \
  "Crypto" 105 4500 100 50000000 86400 200000000

# 3. GovDAO — Validator Set Expansion
create_market \
  "Will GovDAO expand gnoland-1 active validators past 40 in Q1 2027?" \
  "Resolves YES if an on-chain GovDAO proposal expanding the active gnoland-1 validator set past 40 executes before 2027-04-01 00:00 UTC." \
  "GovDAO" 106 5500 100 50000000 86400 150000000

# 4. AI & Tech — Adena MCP Adoption
create_market \
  "Will Adena MCP cross 10,000 autonomous agent transactions on gnoland-1 by Q2 2027?" \
  "Resolves YES if public GnoScan/Onbloc metrics or verifiable session-key stats confirm >= 10,000 Adena MCP agent transactions before 2027-07-01 00:00 UTC." \
  "AI & Tech" 190 4800 100 50000000 86400 150000000

# 5. Gno Ecosystem — GnoSwap TVL
create_market \
  "Will GnoSwap exceed \$25M TVL on gnoland-1 in Q1 2027?" \
  "Resolves YES if GnoSwap official dashboard or DeFiLlama reports >= \$25,000,000 USD TVL on gnoland-1 for >= 24 consecutive hours during Q1 2027." \
  "Gno Ecosystem" 105 3800 100 50000000 86400 150000000

echo "Seed batch complete!"
