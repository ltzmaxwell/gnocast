package fpmm

import (
	"errors"
	"math/bits"
)

var (
	errOverflow  = errors.New("fpmm: arithmetic overflow")
	errDivByZero = errors.New("fpmm: division by zero")
)

// Uint128 is an exact unsigned 128-bit integer used for overflow-free
// constant-product math and cumulative fee accounting.
type Uint128 struct {
	Hi uint64
	Lo uint64
}

func U128From64(x uint64) Uint128 {
	return Uint128{Lo: x}
}

func (a Uint128) IsZero() bool {
	return a.Hi == 0 && a.Lo == 0
}

func U128Add(a, b Uint128) (Uint128, uint64) {
	lo, carry := bits.Add64(a.Lo, b.Lo, 0)
	hi, carry2 := bits.Add64(a.Hi, b.Hi, carry)
	return Uint128{Hi: hi, Lo: lo}, carry2
}

func U128Sub(a, b Uint128) (Uint128, uint64) {
	lo, borrow := bits.Sub64(a.Lo, b.Lo, 0)
	hi, borrow2 := bits.Sub64(a.Hi, b.Hi, borrow)
	return Uint128{Hi: hi, Lo: lo}, borrow2
}

func U128Cmp(a, b Uint128) int {
	if a.Hi < b.Hi {
		return -1
	}
	if a.Hi > b.Hi {
		return 1
	}
	if a.Lo < b.Lo {
		return -1
	}
	if a.Lo > b.Lo {
		return 1
	}
	return 0
}

func U128Mul64(a, b uint64) Uint128 {
	hi, lo := bits.Mul64(a, b)
	return Uint128{Hi: hi, Lo: lo}
}

// U128Div64 divides a 128-bit unsigned integer by a non-zero 64-bit divisor.
func U128Div64(a Uint128, d uint64) (Uint128, uint64, error) {
	if d == 0 {
		return Uint128{}, 0, errDivByZero
	}
	qHi, rHi := bits.Div64(0, a.Hi, d)
	qLo, rem := bits.Div64(rHi, a.Lo, d)
	return Uint128{Hi: qHi, Lo: qLo}, rem, nil
}

// U128MulDiv64 computes floor((a * m) / d) using an exact 192-bit intermediate,
// returning an error if the quotient overflows uint64 or d == 0.
func U128MulDiv64(a Uint128, m, d uint64) (uint64, error) {
	if d == 0 {
		return 0, errDivByZero
	}
	if a.IsZero() || m == 0 {
		return 0, nil
	}
	// 192-bit product p2:p1:p0 = (a.Hi * 2^64 + a.Lo) * m
	p1a, p0 := bits.Mul64(a.Lo, m)
	p2, p1b := bits.Mul64(a.Hi, m)
	p1, carry := bits.Add64(p1a, p1b, 0)
	p2 += carry

	// Long division by d:
	q2, r2 := bits.Div64(0, p2, d)
	if q2 > 0 {
		return 0, errOverflow
	}
	q1, r1 := bits.Div64(r2, p1, d)
	if q1 > 0 {
		return 0, errOverflow
	}
	q0, _ := bits.Div64(r1, p0, d)
	return q0, nil
}

// mulDivFloor64 computes floor((a * b) / d) with 128-bit intermediate precision.
func mulDivFloor64(a, b, d uint64) (uint64, error) {
	if d == 0 {
		return 0, errDivByZero
	}
	prod := U128Mul64(a, b)
	q, _, err := U128Div64(prod, d)
	if err != nil {
		return 0, err
	}
	if q.Hi != 0 {
		return 0, errOverflow
	}
	return q.Lo, nil
}

// mulDivCeil64 computes ceil((a * b) / d) with 128-bit intermediate precision.
func mulDivCeil64(a, b, d uint64) (uint64, error) {
	if d == 0 {
		return 0, errDivByZero
	}
	prod := U128Mul64(a, b)
	q, rem, err := U128Div64(prod, d)
	if err != nil {
		return 0, err
	}
	if rem > 0 {
		var carry uint64
		q, carry = U128Add(q, U128From64(1))
		if carry != 0 {
			return 0, errOverflow
		}
	}
	if q.Hi != 0 {
		return 0, errOverflow
	}
	return q.Lo, nil
}

// isqrt128Floor returns floor(sqrt(n)) for any 128-bit unsigned integer n.
func isqrt128Floor(n Uint128) uint64 {
	if n.IsZero() {
		return 0
	}
	var lo uint64 = 1
	var hi uint64
	if n.Hi == 0 {
		bitLen := bits.Len64(n.Lo)
		hi = uint64(1) << uint((bitLen+1)/2)
	} else {
		bitLen := 64 + bits.Len64(n.Hi)
		shift := uint((bitLen + 1) / 2)
		if shift >= 64 {
			hi = ^uint64(0)
		} else {
			hi = uint64(1) << shift
		}
	}

	for lo < hi {
		mid := lo + (hi-lo+1)/2
		sq := U128Mul64(mid, mid)
		if U128Cmp(sq, n) <= 0 {
			lo = mid
		} else {
			hi = mid - 1
		}
	}
	return lo
}

// isqrt128Ceil returns ceil(sqrt(n)) for n <= (2^64-1)^2.
func isqrt128Ceil(n Uint128) (uint64, error) {
	r := isqrt128Floor(n)
	if U128Cmp(U128Mul64(r, r), n) < 0 {
		if r == ^uint64(0) {
			return 0, errOverflow
		}
		r++
	}
	return r, nil
}
