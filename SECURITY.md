# GnoCast Security & Solvency Architecture

This document records the concrete security invariants, threat mitigations, and operational boundaries enforced by GnoCast's `gno.land` smart contracts.

---

## 1. Core Financial Invariants

1. **1:1 Complete-Set Solvency (`p/ltzmaxwell/gnocast/fpmm` & `r/ltzmaxwell/gnocast/markets`)**
   - Every complete set (`1 YES + 1 NO`) is backed by `1 ugnot` locked in `Market.Pool.Collateral`.
   - Trading fees are strictly isolated in `Market.Pool.LPFeePool` and tracked via a 128-bit cumulative accumulator (`AccFeePerLP`).
   - While a market is `OPEN`:
     `Pool.YesReserve + TotalUserYes == Pool.Collateral` and `Pool.NoReserve + TotalUserNo == Pool.Collateral`.
   - When `RESOLVED`:
     - `YES`: `Pool.Collateral >= Pool.YesReserve + TotalUserYes`
     - `NO`: `Pool.Collateral >= Pool.NoReserve + TotalUserNo`
     - `INVALID`: `Pool.Collateral >= (Pool.YesReserve + TotalUserYes + Pool.NoReserve + TotalUserNo) / 2`
   - Verified continuously via `CheckSolvency(marketID)` on-chain and tested over 10,000 randomized Buy/Sell/AddLP/RemoveLP/Split/Merge/ClaimFee steps in `fpmm_test.gno`.

2. **Rounding Monotonicity ($k' \ge k$)**
   - All constant-product pricing uses exact 128-bit integer arithmetic (`math/bits`) with zero floating-point operations.
   - `Buy` rounds `newReserve` **up** (`mulDivCeil64`); `Sell` rounds collateral output `r` **down** and explicitly re-verifies `(A + s - r)(B - r) >= A * B` before returning.
   - Buy-then-Sell round-trips can never yield net profit even at 0% fee.

3. **Bond Isolation (`r/ltzmaxwell/gnocast/oracle`)**
   - `activeBonds` and `feePool` are accounted separately. Admin `WithdrawFees` can only withdraw `feePool` (20% of slashed bonds) and can never touch open proposer or challenger bonds.

---

## 2. GnoVM & Interrealm Threat Mitigations

| Threat Class | Mitigation |
| :--- | :--- |
| **Forged / Stale `cur realm` Handle** | Every crossing entrypoint in `markets` and `oracle` asserts `cur.IsCurrent()` before mutating state or reading `cur.Previous()`. |
| **Session Key Privilege Escalation** | Admin and Arbiter Council actions (`Pause`, `Unpause`, `WithdrawFees`, `AddArbiter`, `RemoveArbiter`, `SetArbiterQuorum`, `SetMarketsPkg`, `TransferOwnership`, `VoteDispute`) reject session keys via `runtime.GetSessionInfo()`, while realm-scoped session keys (e.g., `judge-bot`) may still submit bonded optimistic proposals/disputes. |
| **OriginSend TOCTOU / Intermediary Phishing** | Every payable function (`CreateMarket`, `Buy`, `AddLiquidity`, `Split`, `ProposeOutcome`, `DisputeOutcome`) enforces `runtime.AssertOriginCall()`, `cur.Previous().IsUserCall()` (rejecting `maketx run` and proxy realms), and single-denom `ugnot` checks. Non-payable user calls explicitly refuse attached `OriginSend()` coins so funds can never be accidentally trapped. |
| **Render Markdown / `<gno-button>` Injection** | Both `markets/render.gno` and `oracle/render.gno` sanitize all user-supplied strings (`Question`, `Category`, `Rubric`, `EvidenceURL`, `RulingNote`, and 404 paths) through `gno.land/p/nt/markdown/sanitize/v0`. |
| **Storage Deposit Bloat** | Empty user positions (`YesShares == NoShares == LPShares == PendingFees == 0`) are automatically pruned from `m.Positions` on exit (`Sell`, `Merge`, `ClaimFees`, `RemoveLiquidity`, `Redeem`) so users reclaim storage deposits. |
| **Persisted Banker Authority Leak** | No `banker.Banker` is ever stored in package-level state or passed to external realms. `banker.NewBanker(banker.BankerTypeRealmSend, cur)` is minted locally right before `SendCoins`. |
| **Cross-Realm Coin Coupling** | `markets` and `oracle` never move coins between each other. `markets` only reads `oracle.GetResolution(marketID)` and calls `oracle.RegisterMarket(cross(cur), ...)` with no coins attached. |
| **Reentrancy / Double Redeem** | Checks-Effects-Interactions is enforced strictly before every `SendCoins` call (balances zeroed and `BondSettled = true` set prior to transfer). All payouts follow pull-over-push (`O(1)` gas). |
| **Admin Rug / Frozen Funds** | `Pause()` only halts new market creation, trading, and LP additions. `RemoveLiquidity`, `ClaimFees`, `Merge`, `SyncResolution`, and `Redeem` are **never** blocked by `Pause`. |
| **Arbiter Disappearance / Griefing** | If the Arbiter Council fails to reach quorum within 7 days of a dispute, anyone can call `ExpireToInvalid(marketID)` to refund both bonds and settle the market 50/50 (`INVALID`). |
| **Front-Running / Stale Quotes** | `Buy`, `Sell`, and `AddLiquidity` require caller-specified `minSharesOut` / `minCollateralOut` / `minLPMinted` slippage limits. |
| **Unbounded Gas / State DoS** | All markets, positions, oracle cases, and arbiter votes use `gno.land/p/nt/avl/v0` trees with paginated `Render()`. |
