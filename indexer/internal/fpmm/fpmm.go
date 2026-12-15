// Package fpmm is a bit-exact Go mirror of gno.land/p/ltzmaxwell/gnocast/fpmm
// so indexer quotes, portfolio mark-to-market exits, and demo mode match
// on-chain GnoVM execution down to the last ugnot.
package fpmm

import (
	"errors"
	"math/bits"
)

const (
	FeeScale            int64  = 10_000
	MaxFeeBps           int64  = 500
	DefaultFeeBps       int64  = 100
	MinInitialLiquidity int64  = 1_000_000
	MinTradeAmount      int64  = 1_000
	MaxPoolReserve      int64  = 1_000_000_000_000_000
	FeeAccScale         uint64 = 1_000_000_000
)

var (
	ErrInvalidSide      = errors.New("fpmm: invalid side")
	ErrAmountTooSmall   = errors.New("fpmm: amount below minimum")
	ErrInsufficientLiq  = errors.New("fpmm: insufficient liquidity")
	ErrReserveTooLarge  = errors.New("fpmm: reserve exceeds max")
	ErrZeroOutput       = errors.New("fpmm: zero output")
	ErrArithmetic       = errors.New("fpmm: arithmetic overflow")
)

type u128 struct{ hi, lo uint64 }

func u128Mul64(a, b uint64) u128 { hi, lo := bits.Mul64(a, b); return u128{hi, lo} }
func u128Add(a, b u128) (u128, uint64) {
	lo, c := bits.Add64(a.lo, b.lo, 0)
	hi, c2 := bits.Add64(a.hi, b.hi, c)
	return u128{hi, lo}, c2
}
func u128Cmp(a, b u128) int {
	if a.hi != b.hi {
		if a.hi < b.hi {
			return -1
		}
		return 1
	}
	if a.lo != b.lo {
		if a.lo < b.lo {
			return -1
		}
		return 1
	}
	return 0
}
func u128Div64(a u128, d uint64) (u128, uint64) {
	qHi, rHi := bits.Div64(0, a.hi, d)
	qLo, rem := bits.Div64(rHi, a.lo, d)
	return u128{qHi, qLo}, rem
}
func mulDivFloor(a, b, d uint64) (uint64, error) {
	if d == 0 {
		return 0, ErrArithmetic
	}
	q, _ := u128Div64(u128Mul64(a, b), d)
	if q.hi != 0 {
		return 0, ErrArithmetic
	}
	return q.lo, nil
}
func mulDivCeil(a, b, d uint64) (uint64, error) {
	if d == 0 {
		return 0, ErrArithmetic
	}
	q, rem := u128Div64(u128Mul64(a, b), d)
	if rem > 0 {
		var c uint64
		q, c = u128Add(q, u128{lo: 1})
		if c != 0 {
			return 0, ErrArithmetic
		}
	}
	if q.hi != 0 {
		return 0, ErrArithmetic
	}
	return q.lo, nil
}
func isqrt128Ceil(n u128) uint64 {
	if n.hi == 0 && n.lo == 0 {
		return 0
	}
	var lo uint64 = 1
	var hi uint64
	if n.hi == 0 {
		hi = uint64(1) << uint((bits.Len64(n.lo)+1)/2)
	} else {
		shift := uint((64 + bits.Len64(n.hi) + 1) / 2)
		if shift >= 64 {
			hi = ^uint64(0)
		} else {
			hi = uint64(1) << shift
		}
	}
	for lo < hi {
		mid := lo + (hi-lo+1)/2
		if u128Cmp(u128Mul64(mid, mid), n) <= 0 {
			lo = mid
		} else {
			hi = mid - 1
		}
	}
	if u128Cmp(u128Mul64(lo, lo), n) < 0 {
		lo++
	}
	return lo
}

func YesPriceBps(yesRes, noRes int64) int64 {
	sum := yesRes + noRes
	if sum <= 0 {
		return 5000
	}
	v, err := mulDivFloor(uint64(noRes), uint64(FeeScale), uint64(sum))
	if err != nil {
		return 5000
	}
	return int64(v)
}

type Quote struct {
	Action          string `json:"action"`
	Side            string `json:"side"`
	InputAmount     int64  `json:"input_amount"`
	OutputAmount    int64  `json:"output_amount"`
	Fee             int64  `json:"fee"`
	NetCollateral   int64  `json:"net_collateral"`
	NewYesReserve   int64  `json:"new_yes_reserve"`
	NewNoReserve    int64  `json:"new_no_reserve"`
	SpotBeforeBps   int64  `json:"spot_before_bps"`
	SpotAfterBps    int64  `json:"spot_after_bps"`
	AvgPriceBps     int64  `json:"avg_price_bps"`
	PriceImpactBps  int64  `json:"price_impact_bps"`
}

func QuoteBuy(yesRes, noRes, collateral, feeBps int64, side string, gross int64) (Quote, error) {
	if side != "YES" && side != "NO" {
		return Quote{}, ErrInvalidSide
	}
	if gross < MinTradeAmount {
		return Quote{}, ErrAmountTooSmall
	}
	if yesRes <= 0 || noRes <= 0 {
		return Quote{}, ErrInsufficientLiq
	}
	if collateral > MaxPoolReserve-gross {
		return Quote{}, ErrReserveTooLarge
	}
	var fee int64
	if feeBps > 0 {
		f, err := mulDivCeil(uint64(gross), uint64(feeBps), uint64(FeeScale))
		if err != nil {
			return Quote{}, err
		}
		fee = int64(f)
	}
	net := gross - fee
	if net <= 0 {
		return Quote{}, ErrAmountTooSmall
	}
	var newY, newN, sharesOut int64
	if side == "YES" {
		newN = noRes + net
		ny, err := mulDivCeil(uint64(yesRes), uint64(noRes), uint64(newN))
		if err != nil {
			return Quote{}, err
		}
		newY = int64(ny)
		sharesOut = net + (yesRes - newY)
	} else {
		newY = yesRes + net
		nn, err := mulDivCeil(uint64(yesRes), uint64(noRes), uint64(newY))
		if err != nil {
			return Quote{}, err
		}
		newN = int64(nn)
		sharesOut = net + (noRes - newN)
	}
	if sharesOut <= 0 {
		return Quote{}, ErrZeroOutput
	}
	before := YesPriceBps(yesRes, noRes)
	after := YesPriceBps(newY, newN)
	avgPrice, _ := mulDivFloor(uint64(gross), uint64(FeeScale), uint64(sharesOut))
	sideBefore := before
	sideAfter := after
	if side == "NO" {
		sideBefore = FeeScale - before
		sideAfter = FeeScale - after
	}
	impact := sideAfter - sideBefore
	if impact < 0 {
		impact = -impact
	}
	return Quote{
		Action:         "BUY",
		Side:           side,
		InputAmount:    gross,
		OutputAmount:   sharesOut,
		Fee:            fee,
		NetCollateral:  net,
		NewYesReserve:  newY,
		NewNoReserve:   newN,
		SpotBeforeBps:  before,
		SpotAfterBps:   after,
		AvgPriceBps:    int64(avgPrice),
		PriceImpactBps: impact,
	}, nil
}

func QuoteSell(yesRes, noRes, collateral, feeBps int64, side string, sharesIn int64) (Quote, error) {
	if side != "YES" && side != "NO" {
		return Quote{}, ErrInvalidSide
	}
	if sharesIn < MinTradeAmount {
		return Quote{}, ErrAmountTooSmall
	}
	if yesRes <= 0 || noRes <= 0 {
		return Quote{}, ErrInsufficientLiq
	}
	aRes, bRes := uint64(yesRes), uint64(noRes)
	if side == "NO" {
		aRes, bRes = uint64(noRes), uint64(yesRes)
	}
	s := uint64(sharesIn)
	bTerm := aRes + bRes + s
	var diff uint64
	if aRes+s >= bRes {
		diff = (aRes + s) - bRes
	} else {
		diff = bRes - (aRes + s)
	}
	disc, c := u128Add(u128Mul64(diff, diff), u128Mul64(4*aRes, bRes))
	if c != 0 {
		return Quote{}, ErrArithmetic
	}
	sq := isqrt128Ceil(disc)
	if sq > bTerm {
		return Quote{}, ErrZeroOutput
	}
	r := (bTerm - sq) / 2
	origK := u128Mul64(aRes, bRes)
	if r >= bRes {
		r = bRes - 1
	}
	for r > 0 {
		if u128Cmp(u128Mul64(aRes+s-r, bRes-r), origK) >= 0 {
			break
		}
		r--
	}
	grossOut := int64(r)
	if grossOut <= 0 || grossOut > collateral {
		return Quote{}, ErrZeroOutput
	}
	var fee int64
	if feeBps > 0 {
		f, err := mulDivCeil(uint64(grossOut), uint64(feeBps), uint64(FeeScale))
		if err != nil {
			return Quote{}, err
		}
		fee = int64(f)
	}
	netOut := grossOut - fee
	if netOut <= 0 {
		return Quote{}, ErrZeroOutput
	}
	var newY, newN int64
	if side == "YES" {
		newY = int64(aRes + s - r)
		newN = int64(bRes - r)
	} else {
		newN = int64(aRes + s - r)
		newY = int64(bRes - r)
	}
	before := YesPriceBps(yesRes, noRes)
	after := YesPriceBps(newY, newN)
	avgPrice, _ := mulDivFloor(uint64(netOut), uint64(FeeScale), uint64(sharesIn))
	sideBefore := before
	sideAfter := after
	if side == "NO" {
		sideBefore = FeeScale - before
		sideAfter = FeeScale - after
	}
	impact := sideBefore - sideAfter
	if impact < 0 {
		impact = -impact
	}
	return Quote{
		Action:         "SELL",
		Side:           side,
		InputAmount:    sharesIn,
		OutputAmount:   netOut,
		Fee:            fee,
		NetCollateral:  grossOut,
		NewYesReserve:  newY,
		NewNoReserve:   newN,
		SpotBeforeBps:  before,
		SpotAfterBps:   after,
		AvgPriceBps:    int64(avgPrice),
		PriceImpactBps: impact,
	}, nil
}

func InitReserves(seed, initYesBps int64) (yesRes, noRes, refundYes, refundNo int64) {
	switch {
	case initYesBps == 5000:
		return seed, seed, 0, 0
	case initYesBps > 5000:
		n := seed
		yU, _ := mulDivFloor(uint64(seed), uint64(FeeScale-initYesBps), uint64(initYesBps))
		y := int64(yU)
		return y, n, seed - y, 0
	default:
		y := seed
		nU, _ := mulDivFloor(uint64(seed), uint64(initYesBps), uint64(FeeScale-initYesBps))
		n := int64(nU)
		return y, n, 0, seed - n
	}
}
