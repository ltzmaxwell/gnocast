# GnoCast — Prediction Markets on `gno.land`

**GnoCast** is an end-to-end, industry-grade binary prediction market protocol built natively for **`gno.land` (`gnoland-1`)**.

- **100% Native `gno.land` Contracts** (`gno.land/{p,r}/ltzmaxwell/gnocast/*`) — no separate chain required, zero external runtime dependencies beyond genesis packages.
- **Exact 128-bit Complete-Set FPMM** (`p/ltzmaxwell/gnocast/fpmm`) — instant YES/NO share trading, early exit via `Sell`, zero-fee `Split`/`Merge`, O(1) LP fee accounting, zero floating point, and strict 1:1 `ugnot` vault solvency verified over 10,000 randomized fuzz steps.
- **UMA-Style Optimistic Bond Oracle** (`r/ltzmaxwell/gnocast/oracle`) — permissionless bonded proposals, 24h challenge window, multi-sig Arbiter Council dispute escalation (80/20 loser slashing), and a 7-day permissionless `ExpireToInvalid` liveness failsafe so funds can never be trapped.
- **Zero-Dependency Go Event Indexer** (`indexer/`) — syncs Tendermint2 `/block_results` `GnoEvent`s into an atomic WAL + in-memory projection, serving millisecond REST + SSE real-time price curves, portfolio PnL, leaderboards, and exact FPMM quotes.
- **Polymarket-Caliber Web UI** (`web/`) — React + TypeScript + Tailwind CSS + **Adena Wallet** (`/vm.m_call`) + interactive SVG probability charts + live solvency inspector + Aion Verifiable AI Receipt panel + instant Demo Mode.
- **Optional Aion Verifiable AI Proposer Bot** (`judge-bot/`) — fail-closed bridge connecting `ltzmaxwell/aion`'s deterministic `aion-judge-worker` (Qwen3-0.6B-Q8_0, 28-layer Merkle `trace_root`) to `r/ltzmaxwell/gnocast/oracle` as a bonded optimistic proposer (zero contract changes, zero blind AI trust: enforces prompt-injection rejection, confidence gate, bond cap, daily budget cap, and 24h human/council challenge slashing).

---

## Architecture

```text
gnocast/
├── contracts/examples/gno.land/
│   ├── p/ltzmaxwell/gnocast/fpmm/     # Pure 128-bit exact FPMM math & 10k-step conservation fuzzer
│   ├── r/ltzmaxwell/gnocast/oracle/   # Optimistic bond oracle, multi-sig Arbiter Council, 7d failsafe
│   └── r/ltzmaxwell/gnocast/markets/  # Multi-market GNOT vault, Buy/Sell/LP/Redeem, Render()
├── indexer/                           # Zero-dep Go Tendermint2 RPC event indexer + REST/SSE + Receipt API
├── judge-bot/                         # Optional fail-closed Aion AI Judge Proposer Bot (zero external deps)
├── web/                               # Vite + React + TypeScript + Tailwind + Adena Wallet UI
└── scripts/                           # Test runner, local dev launcher, Onyx/mainnet deployment
```

---

## Quick Start

### 1. Run All Contract & Indexer Tests
```bash
make test
```
- Runs `gno test -v` across `fpmm` (including the 10,000-step randomized solvency & $k$-monotonicity fuzzer), `oracle`, and `markets`.
- Runs `go test -v -race ./...` across the Go indexer, RPC decoder, WAL crash-replay, and HTTP API.

### 2. Run Locally (Interactive Demo Mode)
```bash
make dev
```
- Starts `gnocast-indexer` on `http://127.0.0.1:8787` seeded with realistic `gnoland-1` markets (open, proposed, disputed, and resolved).
- Starts the Web UI on `http://localhost:5173`.

### 3. Connect to Live `gnoland-1` / Onyx RPC
```bash
./bin/gnocast-indexer \
  --addr :8787 \
  --rpc https://rpc.gno.land \
  --chain-id gnoland-1 \
  --start-height 2270000 \
  --data ./mainnet-data
```

### 4. Deploy Contracts to Onyx Testnet or `gnoland-1` Mainnet
```bash
# Dry-run check first
DRY_RUN=1 KEY_NAME=maxwell CHAIN_ID=onyx-1 REMOTE=https://rpc.onyx.gno.land:443 ./scripts/deploy-contracts.sh

# Live deploy (dependency order: fpmm -> oracle -> markets)
KEY_NAME=maxwell CHAIN_ID=gnoland-1 REMOTE=https://rpc.gno.land:443 ./scripts/deploy-contracts.sh
```

---

## License

Built on [**gno.land**](https://gno.land) · Licensed under the **GNO Network General Public License (GNGL), Version 6 (or later)**, including the **gno.land Strong Attribution** terms — see [`LICENSE.md`](LICENSE.md).
