// Package markets implements the GnoCast binary prediction market realm on gno.land.
//
// Each market is backed 1:1 by native ugnot collateral using an exact 128-bit FPMM
// (gno.land/p/ltzmaxwell/gnocast/fpmm) and resolved through GnoCast's optimistic bond
// oracle (gno.land/r/ltzmaxwell/gnocast/oracle).
//
// Security guarantees:
//   - Every crossing entrypoint enforces cur.IsCurrent() to block forged/stale realm handles.
//   - Admin actions reject session keys via runtime.GetSessionInfo().
//   - All payable calls require runtime.AssertOriginCall() + cur.Previous().IsUserCall()
//     and exact single-denom ugnot payment; non-payable calls refuse attached coins.
//   - Empty positions are pruned on exit so users reclaim storage deposits.
//   - Bankers are minted locally and never persisted in realm state.
//   - Checks-Effects-Interactions is enforced before every SendCoins payout.
//   - Emergency Pause never blocks RemoveLiquidity, Merge, ClaimFees, or Redeem.
package markets

import (
	"chain"
	"chain/banker"
	"chain/runtime"
	"chain/runtime/unsafe"
	"strconv"
	"strings"
	"time"

	"gno.land/p/ltzmaxwell/gnocast/fpmm"
	"gno.land/p/nt/avl/v0"
	"gno.land/p/nt/ownable/v0"
	"gno.land/p/nt/ufmt/v0"
	"gno.land/r/ltzmaxwell/gnocast/oracle"
)

const (
	MarketOpen     uint8 = 0
	MarketResolved uint8 = 1

	DefaultOwnerAddr address = "g1xnv893735y5ef0we0e8w3empa55lnvkfcmn3qs"

	maxQuestionLen = 280
	maxRubricLen   = 1000
	maxCategoryLen = 40
	minDurationSec = 60
	maxDurationSec = 365 * 86_400
)

// Position tracks a single user's outcome shares, LP shares, and LP fee accounting.
type Position struct {
	YesShares   int64
	NoShares    int64
	LPShares    int64
	FeeDebt     fpmm.Uint128
	PendingFees int64
}

// Market holds all state for one binary prediction market.
type Market struct {
	ID              string
	Question        string
	Rubric          string
	Category        string
	Creator         address
	CreatedAt       int64
	CloseTime       int64
	BondAmount      int64
	ChallengeWindow int64

	Pool         *fpmm.Pool
	Positions    *avl.Tree // address string -> *Position
	TotalUserYes int64
	TotalUserNo  int64

	Status       uint8
	FinalOutcome uint8
	ResolvedAt   int64
	TradeCount   int64
}

var (
	owner     = ownable.NewWithAddress(DefaultOwnerAddr)
	paused    bool
	marketSeq int64
	marketMap = avl.NewTree() // marketID ("mkt-000001") -> *Market

	totalCollateral int64 // sum of Pool.Collateral across all markets
	totalLPFees     int64 // sum of Pool.LPFeePool across all markets
)

func formatMarketID(seq int64) string {
	s := strconv.FormatInt(seq, 10)
	for len(s) < 6 {
		s = "0" + s
	}
	return "mkt-" + s
}

func parseSide(s string) fpmm.Side {
	switch strings.ToUpper(strings.TrimSpace(s)) {
	case "YES":
		return fpmm.SideYes
	case "NO":
		return fpmm.SideNo
	default:
		panic("markets: side must be YES or NO")
	}
}

func assertCurrent(cur realm) {
	if !cur.IsCurrent() {
		panic("markets: stale or forged realm handle")
	}
}

func assertNotSessionKey() {
	_, _, _, isSession := runtime.GetSessionInfo()
	if isSession {
		panic("markets: session keys cannot perform admin actions")
	}
}

func assertNoCoins(cur realm) {
	if cur.Previous().IsUserCall() && len(unsafe.OriginSend()) > 0 {
		panic("markets: non-payable call refuses attached coins")
	}
}

func requireExactUgnotOrigin(cur realm) (address, int64) {
	assertCurrent(cur)
	prev := cur.Previous()
	if !prev.IsUserCall() {
		panic("markets: payable calls must come directly from an EOA")
	}
	sent := unsafe.OriginSend()
	if len(sent) != 1 || sent[0].Denom != "ugnot" || sent[0].Amount <= 0 {
		panic("markets: must attach single positive ugnot coin payment")
	}
	return prev.Address(), sent[0].Amount
}

func pruneEmptyPos(m *Market, addr address) {
	key := addr.String()
	v := m.Positions.Get(key)
	if v == nil {
		return
	}
	pos := v.(*Position)
	if pos.YesShares == 0 && pos.NoShares == 0 && pos.LPShares == 0 && pos.PendingFees == 0 {
		m.Positions.Remove(key)
	}
}

func getOrCreatePos(m *Market, addr address) *Position {
	key := addr.String()
	if v := m.Positions.Get(key); v != nil {
		return v.(*Position)
	}
	p := &Position{FeeDebt: m.Pool.AccFeePerLP}
	m.Positions.Set(key, p)
	return p
}

func settleLPFees(m *Market, pos *Position) {
	if pos.LPShares > 0 {
		earned, err := m.Pool.PendingLPFee(pos.LPShares, pos.FeeDebt)
		if err != nil {
			panic(err.Error())
		}
		if earned > 0 {
			pos.PendingFees += earned
		}
	}
	pos.FeeDebt = m.Pool.AccFeePerLP
}

func syncResolutionIfReady(m *Market) bool {
	if m.Status == MarketResolved {
		return true
	}
	st, out, _, resolvedAt := oracle.GetResolution(m.ID)
	if st == oracle.StatusResolved && out != oracle.OutcomePending {
		m.Status = MarketResolved
		m.FinalOutcome = out
		m.ResolvedAt = resolvedAt
		chain.Emit(
			"MarketResolved",
			"market_id", m.ID,
			"outcome", oracle.OutcomeName(out),
			"resolved_at", strconv.FormatInt(resolvedAt, 10),
		)
		return true
	}
	return false
}

// Pause halts new market creation, trading, and LP additions.
// It NEVER blocks RemoveLiquidity, ClaimFees, Merge, SyncResolution, or Redeem.
func Pause(cur realm) {
	assertCurrent(cur)
	assertNotSessionKey()
	assertNoCoins(cur)
	owner.AssertOwnedBy(cur.Previous().Address())
	paused = true
	chain.Emit("MarketsPaused", "by", cur.Previous().Address().String())
}

// Unpause resumes normal market operations (admin only).
func Unpause(cur realm) {
	assertCurrent(cur)
	assertNotSessionKey()
	assertNoCoins(cur)
	owner.AssertOwnedBy(cur.Previous().Address())
	paused = false
	chain.Emit("MarketsUnpaused", "by", cur.Previous().Address().String())
}

// IsPaused reports whether new trades and market creation are paused.
func IsPaused() bool {
	return paused
}

// TransferOwnership transfers admin rights to newOwner (admin only).
func TransferOwnership(cur realm, newOwner address) {
	assertCurrent(cur)
	assertNotSessionKey()
	assertNoCoins(cur)
	if err := owner.TransferOwnership(0, cur, newOwner); err != nil {
		panic(err.Error())
	}
}

// CreateMarket creates a new binary prediction market seeded with attached ugnot liquidity,
// initializes its FPMM pool, and registers its resolution rules in the optimistic oracle.
func CreateMarket(
	cur realm,
	question string,
	rubric string,
	category string,
	closeTime int64,
	initYesBps int64,
	feeBps int64,
	bondAmount int64,
	challengeWindow int64,
) string {
	assertCurrent(cur)
	if paused {
		panic("markets: paused")
	}
	question = strings.TrimSpace(question)
	rubric = strings.TrimSpace(rubric)
	category = strings.TrimSpace(category)
	if len(question) == 0 || len(question) > maxQuestionLen || strings.ContainsAny(question, "\r\n") {
		panic("markets: question must be one line of 1..280 bytes")
	}
	if len(rubric) == 0 || len(rubric) > maxRubricLen {
		panic("markets: rubric must be 1..1000 bytes")
	}
	if category == "" {
		category = "General"
	}
	if len(category) > maxCategoryLen || strings.ContainsAny(category, "\r\n") {
		panic("markets: invalid category")
	}

	now := time.Now().Unix()
	if closeTime < now+minDurationSec || closeTime > now+maxDurationSec {
		panic("markets: closeTime out of allowed range")
	}
	if initYesBps == 0 {
		initYesBps = 5000
	}
	if feeBps < 0 {
		feeBps = fpmm.DefaultFeeBps
	}
	if bondAmount == 0 {
		bondAmount = oracle.DefaultBondAmount
	}
	if challengeWindow == 0 {
		challengeWindow = oracle.DefaultChallengeWindowSec
	}

	runtime.AssertOriginCall()
	creator, seed := requireExactUgnotOrigin(cur)

	pool, refYes, refNo, err := fpmm.NewPool(seed, initYesBps, feeBps)
	if err != nil {
		panic(err.Error())
	}

	marketSeq++
	id := formatMarketID(marketSeq)

	m := &Market{
		ID:              id,
		Question:        question,
		Rubric:          rubric,
		Category:        category,
		Creator:         creator,
		CreatedAt:       now,
		CloseTime:       closeTime,
		BondAmount:      bondAmount,
		ChallengeWindow: challengeWindow,
		Pool:            pool,
		Positions:       avl.NewTree(),
		TotalUserYes:    refYes,
		TotalUserNo:     refNo,
		Status:          MarketOpen,
		FinalOutcome:    oracle.OutcomePending,
	}
	m.Positions.Set(creator.String(), &Position{
		YesShares: refYes,
		NoShares:  refNo,
		LPShares:  pool.TotalLP,
		FeeDebt:   pool.AccFeePerLP,
	})
	marketMap.Set(id, m)
	totalCollateral += seed

	oracle.RegisterMarket(cross(cur), id, closeTime, bondAmount, challengeWindow, question, rubric)

	chain.Emit(
		"MarketCreated",
		"market_id", id,
		"creator", creator.String(),
		"category", category,
		"question", question,
		"rubric", rubric,
		"close_time", strconv.FormatInt(closeTime, 10),
		"seed", strconv.FormatInt(seed, 10),
		"fee_bps", strconv.FormatInt(feeBps, 10),
		"bond_amount", strconv.FormatInt(bondAmount, 10),
		"challenge_window", strconv.FormatInt(challengeWindow, 10),
		"yes_price_bps", strconv.FormatInt(pool.YesPriceBps(), 10),
		"yes_reserve", strconv.FormatInt(pool.YesReserve, 10),
		"no_reserve", strconv.FormatInt(pool.NoReserve, 10),
		"timestamp", strconv.FormatInt(now, 10),
	)
	return id
}

// Buy purchases YES or NO shares using attached ugnot with slippage protection (minSharesOut).
func Buy(cur realm, marketID string, sideStr string, minSharesOut int64) int64 {
	assertCurrent(cur)
	if paused {
		panic("markets: paused")
	}
	m := mustMarket(marketID)
	if m.Status != MarketOpen {
		panic("markets: market is already resolved")
	}
	now := time.Now().Unix()
	if now >= m.CloseTime {
		panic("markets: trading period has ended")
	}
	side := parseSide(sideStr)
	if minSharesOut < 0 {
		panic("markets: negative minSharesOut")
	}

	runtime.AssertOriginCall()
	trader, grossAmt := requireExactUgnotOrigin(cur)

	q, err := m.Pool.ExecuteBuy(side, grossAmt, minSharesOut)
	if err != nil {
		panic(err.Error())
	}

	pos := getOrCreatePos(m, trader)
	if side == fpmm.SideYes {
		pos.YesShares += q.SharesOut
		m.TotalUserYes += q.SharesOut
	} else {
		pos.NoShares += q.SharesOut
		m.TotalUserNo += q.SharesOut
	}
	m.TradeCount++
	totalCollateral += q.NetCollateral
	totalLPFees += q.Fee

	chain.Emit(
		"Trade",
		"action", "BUY",
		"market_id", m.ID,
		"trader", trader.String(),
		"side", side.String(),
		"collateral", strconv.FormatInt(grossAmt, 10),
		"fee", strconv.FormatInt(q.Fee, 10),
		"shares", strconv.FormatInt(q.SharesOut, 10),
		"yes_price_bps", strconv.FormatInt(m.Pool.YesPriceBps(), 10),
		"yes_reserve", strconv.FormatInt(m.Pool.YesReserve, 10),
		"no_reserve", strconv.FormatInt(m.Pool.NoReserve, 10),
		"volume", strconv.FormatInt(m.Pool.TotalVolume, 10),
		"timestamp", strconv.FormatInt(now, 10),
	)
	return q.SharesOut
}

// Sell sells sharesIn YES or NO shares back to the AMM pool for instant early exit,
// enforcing minCollateralOut slippage protection.
func Sell(cur realm, marketID string, sideStr string, sharesIn int64, minCollateralOut int64) int64 {
	assertCurrent(cur)
	assertNoCoins(cur)
	if paused {
		panic("markets: paused")
	}
	m := mustMarket(marketID)
	if m.Status != MarketOpen {
		panic("markets: market is already resolved")
	}
	now := time.Now().Unix()
	if now >= m.CloseTime {
		panic("markets: trading period has ended")
	}
	side := parseSide(sideStr)
	if sharesIn <= 0 || minCollateralOut < 0 {
		panic("markets: invalid sell arguments")
	}

	trader := cur.Previous().Address()
	pos := getOrCreatePos(m, trader)
	if side == fpmm.SideYes {
		if pos.YesShares < sharesIn {
			panic("markets: insufficient YES shares")
		}
	} else {
		if pos.NoShares < sharesIn {
			panic("markets: insufficient NO shares")
		}
	}

	q, err := m.Pool.ExecuteSell(side, sharesIn, minCollateralOut)
	if err != nil {
		panic(err.Error())
	}

	// Effects strictly before coin transfer.
	if side == fpmm.SideYes {
		pos.YesShares -= sharesIn
		m.TotalUserYes -= sharesIn
	} else {
		pos.NoShares -= sharesIn
		m.TotalUserNo -= sharesIn
	}
	m.TradeCount++
	totalCollateral -= q.GrossCollateral
	totalLPFees += q.Fee
	pruneEmptyPos(m, trader)

	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	b.SendCoins(cur.Address(), trader, chain.Coins{{Denom: "ugnot", Amount: q.NetCollateralOut}})

	chain.Emit(
		"Trade",
		"action", "SELL",
		"market_id", m.ID,
		"trader", trader.String(),
		"side", side.String(),
		"collateral", strconv.FormatInt(q.NetCollateralOut, 10),
		"fee", strconv.FormatInt(q.Fee, 10),
		"shares", strconv.FormatInt(sharesIn, 10),
		"yes_price_bps", strconv.FormatInt(m.Pool.YesPriceBps(), 10),
		"yes_reserve", strconv.FormatInt(m.Pool.YesReserve, 10),
		"no_reserve", strconv.FormatInt(m.Pool.NoReserve, 10),
		"volume", strconv.FormatInt(m.Pool.TotalVolume, 10),
		"timestamp", strconv.FormatInt(now, 10),
	)
	return q.NetCollateralOut
}

// AddLiquidity adds attached ugnot proportionally to the pool and mints LP shares.
func AddLiquidity(cur realm, marketID string, minLPMinted int64) int64 {
	assertCurrent(cur)
	if paused {
		panic("markets: paused")
	}
	m := mustMarket(marketID)
	if m.Status != MarketOpen {
		panic("markets: market is already resolved")
	}
	now := time.Now().Unix()
	if now >= m.CloseTime {
		panic("markets: trading period has ended")
	}
	if minLPMinted < 0 {
		panic("markets: negative minLPMinted")
	}

	runtime.AssertOriginCall()
	lp, amount := requireExactUgnotOrigin(cur)

	pos := getOrCreatePos(m, lp)
	settleLPFees(m, pos)

	q, err := m.Pool.ExecuteAddLiquidity(amount, minLPMinted)
	if err != nil {
		panic(err.Error())
	}

	pos.LPShares += q.LPMinted
	pos.FeeDebt = m.Pool.AccFeePerLP
	pos.YesShares += q.RefundYes
	pos.NoShares += q.RefundNo
	m.TotalUserYes += q.RefundYes
	m.TotalUserNo += q.RefundNo
	totalCollateral += q.CollateralIn

	chain.Emit(
		"LiquidityAdded",
		"market_id", m.ID,
		"provider", lp.String(),
		"collateral", strconv.FormatInt(q.CollateralIn, 10),
		"lp_minted", strconv.FormatInt(q.LPMinted, 10),
		"refund_yes", strconv.FormatInt(q.RefundYes, 10),
		"refund_no", strconv.FormatInt(q.RefundNo, 10),
		"yes_reserve", strconv.FormatInt(m.Pool.YesReserve, 10),
		"no_reserve", strconv.FormatInt(m.Pool.NoReserve, 10),
		"timestamp", strconv.FormatInt(now, 10),
	)
	return q.LPMinted
}

// RemoveLiquidity burns lpShares, withdraws merged collateral + accrued LP fees,
// and either credits unpaired outcome shares (if open) or auto-redeems them (if resolved).
// Never blocked by Pause.
func RemoveLiquidity(cur realm, marketID string, lpShares int64) int64 {
	assertCurrent(cur)
	assertNoCoins(cur)
	m := mustMarket(marketID)
	syncResolutionIfReady(m)

	if lpShares <= 0 {
		panic("markets: lpShares must be positive")
	}
	lp := cur.Previous().Address()
	pos := getOrCreatePos(m, lp)
	if pos.LPShares < lpShares {
		panic("markets: insufficient LP shares")
	}

	settleLPFees(m, pos)
	feesOut := pos.PendingFees
	if feesOut > 0 {
		if err := m.Pool.DeductLPFee(feesOut); err != nil {
			panic(err.Error())
		}
		pos.PendingFees = 0
		totalLPFees -= feesOut
	}

	q, err := m.Pool.ExecuteRemoveLiquidity(lpShares)
	if err != nil {
		panic(err.Error())
	}
	pos.LPShares -= q.LPBurned
	pos.FeeDebt = m.Pool.AccFeePerLP
	totalCollateral -= q.CollateralOut

	extraPayout := int64(0)
	if m.Status == MarketResolved {
		// Automatically redeem unpaired shares in one transaction for clean LP exit.
		switch m.FinalOutcome {
		case oracle.OutcomeYes:
			extraPayout = q.UnpairedYesOut
		case oracle.OutcomeNo:
			extraPayout = q.UnpairedNoOut
		case oracle.OutcomeInvalid:
			extraPayout = (q.UnpairedYesOut + q.UnpairedNoOut) / 2
		}
		if extraPayout > 0 {
			if extraPayout > m.Pool.Collateral {
				extraPayout = m.Pool.Collateral
			}
			m.Pool.Collateral -= extraPayout
			totalCollateral -= extraPayout
		}
	} else {
		pos.YesShares += q.UnpairedYesOut
		pos.NoShares += q.UnpairedNoOut
		m.TotalUserYes += q.UnpairedYesOut
		m.TotalUserNo += q.UnpairedNoOut
	}

	totalOut := q.CollateralOut + extraPayout + feesOut
	pruneEmptyPos(m, lp)
	if totalOut > 0 {
		b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
		b.SendCoins(cur.Address(), lp, chain.Coins{{Denom: "ugnot", Amount: totalOut}})
	}

	chain.Emit(
		"LiquidityRemoved",
		"market_id", m.ID,
		"provider", lp.String(),
		"lp_burned", strconv.FormatInt(q.LPBurned, 10),
		"collateral_out", strconv.FormatInt(q.CollateralOut+extraPayout, 10),
		"fees_out", strconv.FormatInt(feesOut, 10),
		"yes_reserve", strconv.FormatInt(m.Pool.YesReserve, 10),
		"no_reserve", strconv.FormatInt(m.Pool.NoReserve, 10),
		"timestamp", strconv.FormatInt(time.Now().Unix(), 10),
	)
	return totalOut
}

// ClaimFees withdraws accumulated LP fees for the caller without removing liquidity.
// Never blocked by Pause.
func ClaimFees(cur realm, marketID string) int64 {
	assertCurrent(cur)
	assertNoCoins(cur)
	m := mustMarket(marketID)
	lp := cur.Previous().Address()
	pos := getOrCreatePos(m, lp)

	settleLPFees(m, pos)
	feesOut := pos.PendingFees
	if feesOut <= 0 {
		panic("markets: no accrued fees to claim")
	}

	if err := m.Pool.DeductLPFee(feesOut); err != nil {
		panic(err.Error())
	}
	pos.PendingFees = 0
	totalLPFees -= feesOut
	pruneEmptyPos(m, lp)

	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	b.SendCoins(cur.Address(), lp, chain.Coins{{Denom: "ugnot", Amount: feesOut}})

	chain.Emit(
		"FeesClaimed",
		"market_id", m.ID,
		"provider", lp.String(),
		"amount", strconv.FormatInt(feesOut, 10),
	)
	return feesOut
}

// Split mints 1:1 complete sets (YES + NO) for attached ugnot with zero fee.
func Split(cur realm, marketID string) int64 {
	assertCurrent(cur)
	if paused {
		panic("markets: paused")
	}
	m := mustMarket(marketID)
	if m.Status != MarketOpen {
		panic("markets: market is already resolved")
	}
	if time.Now().Unix() >= m.CloseTime {
		panic("markets: trading period has ended")
	}

	runtime.AssertOriginCall()
	user, amount := requireExactUgnotOrigin(cur)

	if err := m.Pool.Split(amount); err != nil {
		panic(err.Error())
	}
	pos := getOrCreatePos(m, user)
	pos.YesShares += amount
	pos.NoShares += amount
	m.TotalUserYes += amount
	m.TotalUserNo += amount
	totalCollateral += amount

	chain.Emit("Split", "market_id", m.ID, "user", user.String(), "amount", strconv.FormatInt(amount, 10))
	return amount
}

// Merge burns equal amounts of YES + NO shares to redeem 1:1 ugnot with zero fee.
// Never blocked by Pause.
func Merge(cur realm, marketID string, amount int64) int64 {
	assertCurrent(cur)
	assertNoCoins(cur)
	m := mustMarket(marketID)
	if m.Status != MarketOpen {
		panic("markets: market already resolved; call Redeem")
	}
	if amount <= 0 {
		panic("markets: amount must be positive")
	}
	user := cur.Previous().Address()
	pos := getOrCreatePos(m, user)
	if pos.YesShares < amount || pos.NoShares < amount {
		panic("markets: insufficient YES+NO pair balance")
	}

	if err := m.Pool.Merge(amount); err != nil {
		panic(err.Error())
	}
	pos.YesShares -= amount
	pos.NoShares -= amount
	m.TotalUserYes -= amount
	m.TotalUserNo -= amount
	totalCollateral -= amount
	pruneEmptyPos(m, user)

	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	b.SendCoins(cur.Address(), user, chain.Coins{{Denom: "ugnot", Amount: amount}})

	chain.Emit("Merge", "market_id", m.ID, "user", user.String(), "amount", strconv.FormatInt(amount, 10))
	return amount
}

// SyncResolution pulls a finalized outcome from the oracle realm into the market.
func SyncResolution(cur realm, marketID string) uint8 {
	assertCurrent(cur)
	assertNoCoins(cur)
	m := mustMarket(marketID)
	syncResolutionIfReady(m)
	return m.FinalOutcome
}

// Redeem burns the caller's resolved outcome shares and pays out ugnot.
// Auto-syncs oracle resolution and is NEVER blocked by Pause.
func Redeem(cur realm, marketID string) int64 {
	assertCurrent(cur)
	assertNoCoins(cur)
	m := mustMarket(marketID)
	syncResolutionIfReady(m)
	if m.Status != MarketResolved {
		panic("markets: market is not resolved yet")
	}

	user := cur.Previous().Address()
	pos := getOrCreatePos(m, user)
	uY := pos.YesShares
	uN := pos.NoShares
	if uY == 0 && uN == 0 {
		panic("markets: no shares to redeem")
	}

	var payout int64
	switch m.FinalOutcome {
	case oracle.OutcomeYes:
		payout = uY
	case oracle.OutcomeNo:
		payout = uN
	case oracle.OutcomeInvalid:
		payout = (uY + uN) / 2
	default:
		panic("markets: invalid resolved outcome")
	}

	// Effects strictly before coin transfer.
	pos.YesShares = 0
	pos.NoShares = 0
	m.TotalUserYes -= uY
	m.TotalUserNo -= uN
	pruneEmptyPos(m, user)

	if payout > m.Pool.Collateral {
		payout = m.Pool.Collateral
	}
	if payout > 0 {
		m.Pool.Collateral -= payout
		totalCollateral -= payout
		b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
		b.SendCoins(cur.Address(), user, chain.Coins{{Denom: "ugnot", Amount: payout}})
	}

	chain.Emit(
		"Redeemed",
		"market_id", m.ID,
		"user", user.String(),
		"outcome", oracle.OutcomeName(m.FinalOutcome),
		"yes_burned", strconv.FormatInt(uY, 10),
		"no_burned", strconv.FormatInt(uN, 10),
		"payout", strconv.FormatInt(payout, 10),
	)
	return payout
}

// QuoteBuy returns an exact read-only buy quote for frontends / RPC clients.
func QuoteBuy(marketID string, sideStr string, grossAmount int64) (sharesOut int64, fee int64, newYesPriceBps int64) {
	m := mustMarket(marketID)
	q, err := m.Pool.QuoteBuy(parseSide(sideStr), grossAmount)
	if err != nil {
		panic(err.Error())
	}
	tmp := fpmm.Pool{YesReserve: q.NewYesReserve, NoReserve: q.NewNoReserve}
	return q.SharesOut, q.Fee, tmp.YesPriceBps()
}

// QuoteSell returns an exact read-only sell quote for frontends / RPC clients.
func QuoteSell(marketID string, sideStr string, sharesIn int64) (netOut int64, fee int64, newYesPriceBps int64) {
	m := mustMarket(marketID)
	q, err := m.Pool.QuoteSell(parseSide(sideStr), sharesIn)
	if err != nil {
		panic(err.Error())
	}
	tmp := fpmm.Pool{YesReserve: q.NewYesReserve, NoReserve: q.NewNoReserve}
	return q.NetCollateralOut, q.Fee, tmp.YesPriceBps()
}

// GetPosition returns a user's current outcome shares, LP shares, and claimable LP fees.
func GetPosition(marketID string, addr address) (yesShares, noShares, lpShares, pendingFees int64) {
	m := mustMarket(marketID)
	v := m.Positions.Get(addr.String())
	if v == nil {
		return 0, 0, 0, 0
	}
	pos := v.(*Position)
	earned, err := m.Pool.PendingLPFee(pos.LPShares, pos.FeeDebt)
	if err != nil {
		earned = 0
	}
	return pos.YesShares, pos.NoShares, pos.LPShares, pos.PendingFees + earned
}

// CheckSolvency checks the live 1:1 complete-set backing invariant for a market.
func CheckSolvency(marketID string) (ok bool, collateral int64, totalYes int64, totalNo int64) {
	m := mustMarket(marketID)
	totY := m.Pool.YesReserve + m.TotalUserYes
	totN := m.Pool.NoReserve + m.TotalUserNo
	if m.Status == MarketOpen {
		return totY == m.Pool.Collateral && totN == m.Pool.Collateral, m.Pool.Collateral, totY, totN
	}
	// After resolution, vault collateral must cover all remaining winning / invalid claims.
	switch m.FinalOutcome {
	case oracle.OutcomeYes:
		return m.Pool.Collateral >= totY, m.Pool.Collateral, totY, totN
	case oracle.OutcomeNo:
		return m.Pool.Collateral >= totN, m.Pool.Collateral, totY, totN
	case oracle.OutcomeInvalid:
		return m.Pool.Collateral >= (totY+totN)/2, m.Pool.Collateral, totY, totN
	default:
		return false, m.Pool.Collateral, totY, totN
	}
}

// VaultStats returns aggregate collateral, LP fee pool, and market count across the realm.
func VaultStats() (collateral int64, lpFees int64, numMarkets int) {
	return totalCollateral, totalLPFees, marketMap.Size()
}

func mustMarket(id string) *Market {
	v := marketMap.Get(id)
	if v == nil {
		panic(ufmt.Sprintf("markets: unknown market %q", id))
	}
	return v.(*Market)
}
