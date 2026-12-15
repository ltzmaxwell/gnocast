// Package fpmm implements a pure, zero-floating-point, 128-bit exact
// Fixed Product Market Maker (complete-set CPMM) for binary prediction markets.
//
// Core Conservation Theorem:
// Every complete set (1 YES + 1 NO) is backed 1:1 by 1 unit of collateral (ugnot).
// Trading fees are tracked in an isolated LP fee pool via a cumulative fee-per-LP
// accumulator (AccFeePerLP), so at every block:
//
//	pool.YesReserve + sum(userYES) == pool.NoReserve + sum(userNO) == pool.Collateral
//
// All rounding strictly favors pool solvency (k_after >= k_before).
package fpmm

import "errors"

// Side identifies an outcome in a binary market.
type Side uint8

const (
	SideYes Side = 1
	SideNo  Side = 2
)

func (s Side) String() string {
	switch s {
	case SideYes:
		return "YES"
	case SideNo:
		return "NO"
	default:
		return "UNKNOWN"
	}
}

const (
	// FeeScale is 100% in basis points.
	FeeScale int64 = 10_000
	// MaxFeeBps caps the trading fee at 5.00%.
	MaxFeeBps int64 = 500
	// DefaultFeeBps is 1.00% (100 bps), 100% allocated to liquidity providers.
	DefaultFeeBps int64 = 100

	// MinInitialYesBps and MaxInitialYesBps bound initial odds to [5%, 95%].
	MinInitialYesBps int64 = 500
	MaxInitialYesBps int64 = 9_500

	// MinInitialLiquidity is 1 GNOT (1_000_000 ugnot).
	MinInitialLiquidity int64 = 1_000_000
	// MinTradeAmount is 0.001 GNOT (1_000 ugnot) to prevent dust rounding spam.
	MinTradeAmount int64 = 1_000
	// MinPoolReserve is the minimum non-zero reserve kept when partial LP remains.
	MinPoolReserve int64 = 10_000
	// MaxPoolReserve caps reserves at 1e15 ugnot (1B GNOT), guaranteeing all
	// intermediate 128-bit products stay far below 2^128.
	MaxPoolReserve int64 = 1_000_000_000_000_000

	// FeeAccScale scales AccFeePerLP to preserve sub-ugnot fee precision.
	FeeAccScale uint64 = 1_000_000_000 // 1e9
)

var (
	ErrInvalidSide      = errors.New("fpmm: invalid outcome side")
	ErrInvalidAmount    = errors.New("fpmm: amount must be positive and within bounds")
	ErrAmountTooSmall   = errors.New("fpmm: amount below minimum threshold")
	ErrInvalidFee       = errors.New("fpmm: feeBps out of range [0, 500]")
	ErrInvalidInitProb  = errors.New("fpmm: initial YES probability must be in [500, 9500] bps")
	ErrInsufficientLiq  = errors.New("fpmm: insufficient pool liquidity")
	ErrSlippageExceeded = errors.New("fpmm: output below slippage limit")
	ErrReserveTooLarge  = errors.New("fpmm: reserve would exceed maximum bound")
	ErrZeroOutput       = errors.New("fpmm: trade produces zero output")
)

// Pool holds the exact accounting state of one binary FPMM pool.
type Pool struct {
	YesReserve  int64   // YES outcome shares held by AMM pool
	NoReserve   int64   // NO outcome shares held by AMM pool
	Collateral  int64   // Backing collateral (ugnot) for all outstanding complete sets
	TotalLP     int64   // Total LP shares minted
	FeeBps      int64   // Trading fee in basis points (0..500)
	LPFeePool   int64   // Unclaimed LP fees held in vault (isolated from Collateral)
	AccFeePerLP Uint128 // Cumulative fee per LP share scaled by FeeAccScale
	TotalVolume int64   // Cumulative gross collateral traded
	TotalFees   int64   // Cumulative fees collected
}

// BuyQuote describes the exact outcome of buying outcome shares with gross collateral.
type BuyQuote struct {
	GrossCollateral int64
	Fee             int64
	NetCollateral   int64
	SharesOut       int64
	NewYesReserve   int64
	NewNoReserve    int64
}

// SellQuote describes the exact outcome of selling outcome shares back to the pool.
type SellQuote struct {
	SharesIn          int64
	GrossCollateral   int64
	Fee               int64
	NetCollateralOut  int64
	NewYesReserve     int64
	NewNoReserve      int64
}

// AddLiquidityQuote describes LP shares minted and any surplus outcome shares returned.
type AddLiquidityQuote struct {
	CollateralIn  int64
	DeltaYes      int64
	DeltaNo       int64
	RefundYes     int64
	RefundNo      int64
	LPMinted      int64
	NewYesReserve int64
	NewNoReserve  int64
}

// RemoveLiquidityQuote describes collateral merged and unpaired shares returned on LP exit.
type RemoveLiquidityQuote struct {
	LPBurned        int64
	PoolYesOut      int64
	PoolNoOut       int64
	CollateralOut   int64 // Merged complete sets returned directly as collateral
	UnpairedYesOut  int64
	UnpairedNoOut   int64
	NewYesReserve   int64
	NewNoReserve    int64
}

// NewPool initializes a new FPMM pool with seed collateral and initial YES probability
// in basis points (500..9500, where 5000 == 50%).
// Returns the initialized pool plus any surplus outcome shares credited to the initial LP
// when initYesBps != 5000 (preserving totalYES == totalNO == seed).
func NewPool(seed int64, initYesBps int64, feeBps int64) (*Pool, int64, int64, error) {
	if seed < MinInitialLiquidity || seed > MaxPoolReserve {
		return nil, 0, 0, ErrInvalidAmount
	}
	if initYesBps < MinInitialYesBps || initYesBps > MaxInitialYesBps {
		return nil, 0, 0, ErrInvalidInitProb
	}
	if feeBps < 0 || feeBps > MaxFeeBps {
		return nil, 0, 0, ErrInvalidFee
	}

	var yRes, nRes, refundYes, refundNo int64
	switch {
	case initYesBps == 5000:
		yRes = seed
		nRes = seed
	case initYesBps > 5000:
		// P(YES) = N / (Y + N) = p  =>  Y / N = (1 - p) / p
		nRes = seed
		yU64, err := mulDivFloor64(uint64(seed), uint64(FeeScale-initYesBps), uint64(initYesBps))
		if err != nil {
			return nil, 0, 0, err
		}
		yRes = int64(yU64)
		if yRes < MinPoolReserve {
			return nil, 0, 0, ErrInsufficientLiq
		}
		refundYes = seed - yRes
	default:
		// initYesBps < 5000 => Y > N, N / Y = p / (1 - p)
		yRes = seed
		nU64, err := mulDivFloor64(uint64(seed), uint64(initYesBps), uint64(FeeScale-initYesBps))
		if err != nil {
			return nil, 0, 0, err
		}
		nRes = int64(nU64)
		if nRes < MinPoolReserve {
			return nil, 0, 0, ErrInsufficientLiq
		}
		refundNo = seed - nRes
	}

	p := &Pool{
		YesReserve: yRes,
		NoReserve:  nRes,
		Collateral: seed,
		TotalLP:    seed,
		FeeBps:     feeBps,
	}
	return p, refundYes, refundNo, nil
}

// YesPriceBps returns the current implied YES probability in basis points (0..10000).
// P(YES) = NoReserve / (YesReserve + NoReserve).
func (p *Pool) YesPriceBps() int64 {
	sum := p.YesReserve + p.NoReserve
	if sum <= 0 {
		return 5000
	}
	v, err := mulDivFloor64(uint64(p.NoReserve), uint64(FeeScale), uint64(sum))
	if err != nil {
		return 5000
	}
	return int64(v)
}

// NoPriceBps returns the current implied NO probability in basis points (10000 - YesPriceBps).
func (p *Pool) NoPriceBps() int64 {
	return FeeScale - p.YesPriceBps()
}

// QuoteBuy calculates the exact shares received for grossCollateral without mutating state.
func (p *Pool) QuoteBuy(side Side, grossCollateral int64) (BuyQuote, error) {
	if side != SideYes && side != SideNo {
		return BuyQuote{}, ErrInvalidSide
	}
	if grossCollateral < MinTradeAmount {
		return BuyQuote{}, ErrAmountTooSmall
	}
	if p.YesReserve <= 0 || p.NoReserve <= 0 {
		return BuyQuote{}, ErrInsufficientLiq
	}
	if p.Collateral > MaxPoolReserve-grossCollateral {
		return BuyQuote{}, ErrReserveTooLarge
	}

	var fee int64
	if p.FeeBps > 0 {
		fU64, err := mulDivCeil64(uint64(grossCollateral), uint64(p.FeeBps), uint64(FeeScale))
		if err != nil {
			return BuyQuote{}, err
		}
		fee = int64(fU64)
	}
	net := grossCollateral - fee
	if net <= 0 {
		return BuyQuote{}, ErrAmountTooSmall
	}

	var newY, newN, sharesOut int64
	if side == SideYes {
		// User mints net YES + net NO, swaps net NO into pool -> newN = N + net.
		// Preserve newY * newN >= Y * N by rounding newY UP.
		newN = p.NoReserve + net
		if newN > MaxPoolReserve {
			return BuyQuote{}, ErrReserveTooLarge
		}
		newYU64, err := mulDivCeil64(uint64(p.YesReserve), uint64(p.NoReserve), uint64(newN))
		if err != nil {
			return BuyQuote{}, err
		}
		newY = int64(newYU64)
		if newY <= 0 || newY > p.YesReserve {
			return BuyQuote{}, ErrInsufficientLiq
		}
		sharesOut = net + (p.YesReserve - newY)
	} else {
		newY = p.YesReserve + net
		if newY > MaxPoolReserve {
			return BuyQuote{}, ErrReserveTooLarge
		}
		newNU64, err := mulDivCeil64(uint64(p.YesReserve), uint64(p.NoReserve), uint64(newY))
		if err != nil {
			return BuyQuote{}, err
		}
		newN = int64(newNU64)
		if newN <= 0 || newN > p.NoReserve {
			return BuyQuote{}, ErrInsufficientLiq
		}
		sharesOut = net + (p.NoReserve - newN)
	}

	if sharesOut <= 0 {
		return BuyQuote{}, ErrZeroOutput
	}

	return BuyQuote{
		GrossCollateral: grossCollateral,
		Fee:             fee,
		NetCollateral:   net,
		SharesOut:       sharesOut,
		NewYesReserve:   newY,
		NewNoReserve:    newN,
	}, nil
}

// ExecuteBuy applies a buy to the pool, checking slippage and updating LP fees.
func (p *Pool) ExecuteBuy(side Side, grossCollateral int64, minSharesOut int64) (BuyQuote, error) {
	q, err := p.QuoteBuy(side, grossCollateral)
	if err != nil {
		return BuyQuote{}, err
	}
	if q.SharesOut < minSharesOut {
		return BuyQuote{}, ErrSlippageExceeded
	}
	p.YesReserve = q.NewYesReserve
	p.NoReserve = q.NewNoReserve
	p.Collateral += q.NetCollateral
	p.TotalVolume += q.GrossCollateral
	if err := p.accrueFee(q.Fee); err != nil {
		return BuyQuote{}, err
	}
	return q, nil
}

// QuoteSell calculates the exact collateral received for selling sharesIn outcome shares.
func (p *Pool) QuoteSell(side Side, sharesIn int64) (SellQuote, error) {
	if side != SideYes && side != SideNo {
		return SellQuote{}, ErrInvalidSide
	}
	if sharesIn < MinTradeAmount {
		return SellQuote{}, ErrAmountTooSmall
	}
	if p.YesReserve <= 0 || p.NoReserve <= 0 {
		return SellQuote{}, ErrInsufficientLiq
	}

	// Map to (A, B) where user sells s shares of A back into pool.
	// Solve (A + s - r)(B - r) >= A * B for max integer r < B.
	var aRes, bRes uint64
	if side == SideYes {
		aRes = uint64(p.YesReserve)
		bRes = uint64(p.NoReserve)
	} else {
		aRes = uint64(p.NoReserve)
		bRes = uint64(p.YesReserve)
	}
	s := uint64(sharesIn)
	if aRes+s > uint64(MaxPoolReserve) {
		return SellQuote{}, ErrReserveTooLarge
	}

	// b = A + B + s
	// D = (A + s - B)^2 + 4 * A * B  (exact identity for b^2 - 4*s*B, always >= 0)
	bTerm := aRes + bRes + s
	var diff uint64
	if aRes+s >= bRes {
		diff = (aRes + s) - bRes
	} else {
		diff = bRes - (aRes + s)
	}
	diffSq := U128Mul64(diff, diff)
	fourAB := U128Mul64(4*aRes, bRes)
	disc, carry := U128Add(diffSq, fourAB)
	if carry != 0 {
		return SellQuote{}, errOverflow
	}

	sqCeil, err := isqrt128Ceil(disc)
	if err != nil {
		return SellQuote{}, err
	}
	if sqCeil > bTerm {
		return SellQuote{}, ErrZeroOutput
	}
	r := (bTerm - sqCeil) / 2

	// Defense-in-depth exact invariant verification: guarantee (A+s-r)*(B-r) >= A*B and r < B.
	origK := U128Mul64(aRes, bRes)
	if r >= bRes {
		r = bRes - 1
	}
	for r > 0 {
		newK := U128Mul64(aRes+s-r, bRes-r)
		if U128Cmp(newK, origK) >= 0 {
			break
		}
		r--
	}

	grossOut := int64(r)
	if grossOut <= 0 || grossOut > p.Collateral {
		return SellQuote{}, ErrZeroOutput
	}

	var fee int64
	if p.FeeBps > 0 {
		fU64, err := mulDivCeil64(uint64(grossOut), uint64(p.FeeBps), uint64(FeeScale))
		if err != nil {
			return SellQuote{}, err
		}
		fee = int64(fU64)
	}
	netOut := grossOut - fee
	if netOut <= 0 {
		return SellQuote{}, ErrZeroOutput
	}

	var newY, newN int64
	if side == SideYes {
		newY = int64(aRes + s - r)
		newN = int64(bRes - r)
	} else {
		newN = int64(aRes + s - r)
		newY = int64(bRes - r)
	}
	if newY <= 0 || newN <= 0 {
		return SellQuote{}, ErrInsufficientLiq
	}

	return SellQuote{
		SharesIn:         sharesIn,
		GrossCollateral:  grossOut,
		Fee:              fee,
		NetCollateralOut: netOut,
		NewYesReserve:    newY,
		NewNoReserve:     newN,
	}, nil
}

// ExecuteSell applies a sell to the pool, checking slippage and updating LP fees.
func (p *Pool) ExecuteSell(side Side, sharesIn int64, minCollateralOut int64) (SellQuote, error) {
	q, err := p.QuoteSell(side, sharesIn)
	if err != nil {
		return SellQuote{}, err
	}
	if q.NetCollateralOut < minCollateralOut {
		return SellQuote{}, ErrSlippageExceeded
	}
	p.YesReserve = q.NewYesReserve
	p.NoReserve = q.NewNoReserve
	p.Collateral -= q.GrossCollateral
	p.TotalVolume += q.GrossCollateral
	if err := p.accrueFee(q.Fee); err != nil {
		return SellQuote{}, err
	}
	return q, nil
}

// QuoteAddLiquidity computes proportional reserve deposit, LP shares minted,
// and surplus shares returned to the LP.
func (p *Pool) QuoteAddLiquidity(amount int64) (AddLiquidityQuote, error) {
	if amount < MinTradeAmount {
		return AddLiquidityQuote{}, ErrAmountTooSmall
	}
	if p.YesReserve <= 0 || p.NoReserve <= 0 || p.TotalLP <= 0 {
		return AddLiquidityQuote{}, ErrInsufficientLiq
	}
	if p.Collateral > MaxPoolReserve-amount {
		return AddLiquidityQuote{}, ErrReserveTooLarge
	}

	var dY, dN, refY, refN, lpMinted int64
	if p.YesReserve >= p.NoReserve {
		dY = amount
		dNU64, err := mulDivCeil64(uint64(amount), uint64(p.NoReserve), uint64(p.YesReserve))
		if err != nil {
			return AddLiquidityQuote{}, err
		}
		dN = int64(dNU64)
		if dN > amount {
			dN = amount
		}
		refN = amount - dN
		lpU64, err := mulDivFloor64(uint64(amount), uint64(p.TotalLP), uint64(p.YesReserve))
		if err != nil {
			return AddLiquidityQuote{}, err
		}
		lpMinted = int64(lpU64)
	} else {
		dN = amount
		dYU64, err := mulDivCeil64(uint64(amount), uint64(p.YesReserve), uint64(p.NoReserve))
		if err != nil {
			return AddLiquidityQuote{}, err
		}
		dY = int64(dYU64)
		if dY > amount {
			dY = amount
		}
		refY = amount - dY
		lpU64, err := mulDivFloor64(uint64(amount), uint64(p.TotalLP), uint64(p.NoReserve))
		if err != nil {
			return AddLiquidityQuote{}, err
		}
		lpMinted = int64(lpU64)
	}

	if lpMinted <= 0 {
		return AddLiquidityQuote{}, ErrZeroOutput
	}
	if p.YesReserve+dY > MaxPoolReserve || p.NoReserve+dN > MaxPoolReserve {
		return AddLiquidityQuote{}, ErrReserveTooLarge
	}

	return AddLiquidityQuote{
		CollateralIn:  amount,
		DeltaYes:      dY,
		DeltaNo:       dN,
		RefundYes:     refY,
		RefundNo:      refN,
		LPMinted:      lpMinted,
		NewYesReserve: p.YesReserve + dY,
		NewNoReserve:  p.NoReserve + dN,
	}, nil
}

// ExecuteAddLiquidity applies liquidity addition to the pool.
func (p *Pool) ExecuteAddLiquidity(amount int64, minLPMinted int64) (AddLiquidityQuote, error) {
	q, err := p.QuoteAddLiquidity(amount)
	if err != nil {
		return AddLiquidityQuote{}, err
	}
	if q.LPMinted < minLPMinted {
		return AddLiquidityQuote{}, ErrSlippageExceeded
	}
	p.YesReserve = q.NewYesReserve
	p.NoReserve = q.NewNoReserve
	p.Collateral += q.CollateralIn
	p.TotalLP += q.LPMinted
	return q, nil
}

// QuoteRemoveLiquidity computes proportional pool share withdrawal and automatic
// complete-set merging into collateral.
func (p *Pool) QuoteRemoveLiquidity(lpShares int64) (RemoveLiquidityQuote, error) {
	if lpShares <= 0 || lpShares > p.TotalLP {
		return RemoveLiquidityQuote{}, ErrInvalidAmount
	}
	if p.TotalLP <= 0 {
		return RemoveLiquidityQuote{}, ErrInsufficientLiq
	}

	var outY, outN int64
	if lpShares == p.TotalLP {
		outY = p.YesReserve
		outN = p.NoReserve
	} else {
		yU64, err := mulDivFloor64(uint64(lpShares), uint64(p.YesReserve), uint64(p.TotalLP))
		if err != nil {
			return RemoveLiquidityQuote{}, err
		}
		nU64, err := mulDivFloor64(uint64(lpShares), uint64(p.NoReserve), uint64(p.TotalLP))
		if err != nil {
			return RemoveLiquidityQuote{}, err
		}
		outY = int64(yU64)
		outN = int64(nU64)
		if p.YesReserve-outY < MinPoolReserve || p.NoReserve-outN < MinPoolReserve {
			return RemoveLiquidityQuote{}, ErrInsufficientLiq
		}
	}

	merged := outY
	if outN < merged {
		merged = outN
	}
	return RemoveLiquidityQuote{
		LPBurned:       lpShares,
		PoolYesOut:     outY,
		PoolNoOut:      outN,
		CollateralOut:  merged,
		UnpairedYesOut: outY - merged,
		UnpairedNoOut:  outN - merged,
		NewYesReserve:  p.YesReserve - outY,
		NewNoReserve:   p.NoReserve - outN,
	}, nil
}

// ExecuteRemoveLiquidity removes liquidity from the pool, automatically merging
// complete pairs back into collateral.
func (p *Pool) ExecuteRemoveLiquidity(lpShares int64) (RemoveLiquidityQuote, error) {
	q, err := p.QuoteRemoveLiquidity(lpShares)
	if err != nil {
		return RemoveLiquidityQuote{}, err
	}
	p.YesReserve = q.NewYesReserve
	p.NoReserve = q.NewNoReserve
	p.Collateral -= q.CollateralOut
	p.TotalLP -= q.LPBurned
	return q, nil
}

// Split mints amount complete sets (amount YES + amount NO) backed by amount collateral.
func (p *Pool) Split(amount int64) error {
	if amount < MinTradeAmount {
		return ErrAmountTooSmall
	}
	if p.Collateral > MaxPoolReserve-amount {
		return ErrReserveTooLarge
	}
	p.Collateral += amount
	return nil
}

// Merge burns amount complete sets (amount YES + amount NO) and releases amount collateral.
func (p *Pool) Merge(amount int64) error {
	if amount <= 0 || amount > p.Collateral {
		return ErrInvalidAmount
	}
	p.Collateral -= amount
	return nil
}

// accrueFee updates LPFeePool and AccFeePerLP in O(1).
func (p *Pool) accrueFee(fee int64) error {
	if fee <= 0 {
		return nil
	}
	p.LPFeePool += fee
	p.TotalFees += fee
	if p.TotalLP > 0 {
		delta, _, err := U128Div64(U128Mul64(uint64(fee), FeeAccScale), uint64(p.TotalLP))
		if err != nil {
			return err
		}
		next, carry := U128Add(p.AccFeePerLP, delta)
		if carry != 0 {
			return errOverflow
		}
		p.AccFeePerLP = next
	}
	return nil
}

// PendingLPFee returns the fee accrued for lpShares since feeDebt.
func (p *Pool) PendingLPFee(lpShares int64, feeDebt Uint128) (int64, error) {
	if lpShares <= 0 {
		return 0, nil
	}
	if U128Cmp(p.AccFeePerLP, feeDebt) <= 0 {
		return 0, nil
	}
	diff, borrow := U128Sub(p.AccFeePerLP, feeDebt)
	if borrow != 0 {
		return 0, nil
	}
	amt, err := U128MulDiv64(diff, uint64(lpShares), FeeAccScale)
	if err != nil {
		return 0, err
	}
	res := int64(amt)
	if res > p.LPFeePool {
		res = p.LPFeePool
	}
	return res, nil
}

// DeductLPFee debits claimed fees from LPFeePool safely.
func (p *Pool) DeductLPFee(amount int64) error {
	if amount < 0 || amount > p.LPFeePool {
		return ErrInvalidAmount
	}
	p.LPFeePool -= amount
	return nil
}
