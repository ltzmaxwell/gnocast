package fpmm

import "testing"

func TestMath128BasicAndSqrt(t *testing.T) {
	// Test exact 128-bit mulDiv beyond uint64 range.
	a := uint64(1_000_000_000_000) // 1e12
	b := uint64(1_000_000_000_000) // 1e12
	d := uint64(1_000_000_000_000)
	q, err := mulDivFloor64(a, b, d)
	if err != nil || q != a {
		t.Fatalf("mulDivFloor64(1e12, 1e12, 1e12) = (%d, %v), want %d", q, err, a)
	}

	qc, err := mulDivCeil64(10, 1, 3)
	if err != nil || qc != 4 {
		t.Fatalf("mulDivCeil64(10, 1, 3) = (%d, %v), want 4", qc, err)
	}
	qf, err := mulDivFloor64(10, 1, 3)
	if err != nil || qf != 3 {
		t.Fatalf("mulDivFloor64(10, 1, 3) = (%d, %v), want 3", qf, err)
	}

	// Test isqrt128Floor / Ceil on exact squares and non-squares across >64-bit values.
	roots := []uint64{0, 1, 2, 3, 17, 1_000_000, 1_000_000_000_000, 3_000_000_000_000_000}
	for _, r := range roots {
		sq := U128Mul64(r, r)
		gotF := isqrt128Floor(sq)
		if gotF != r {
			t.Fatalf("isqrt128Floor(%d^2) = %d, want %d", r, gotF, r)
		}
		gotC, err := isqrt128Ceil(sq)
		if err != nil || gotC != r {
			t.Fatalf("isqrt128Ceil(%d^2) = (%d, %v), want %d", r, gotC, err, r)
		}
		if r > 0 {
			plus1, _ := U128Add(sq, U128From64(1))
			gotF1 := isqrt128Floor(plus1)
			if gotF1 != r {
				t.Fatalf("isqrt128Floor(%d^2+1) = %d, want %d", r, gotF1, r)
			}
			gotC1, err := isqrt128Ceil(plus1)
			if err != nil || gotC1 != r+1 {
				t.Fatalf("isqrt128Ceil(%d^2+1) = (%d, %v), want %d", r, gotC1, err, r+1)
			}
		}
	}
}

func TestPoolInitProbabilities(t *testing.T) {
	// 50/50 pool
	p, refY, refN, err := NewPool(100_000_000, 5000, 100)
	if err != nil {
		t.Fatalf("NewPool 50/50 failed: %v", err)
	}
	if refY != 0 || refN != 0 || p.YesPriceBps() != 5000 || p.NoPriceBps() != 5000 {
		t.Fatalf("unexpected 50/50 init: ref=(%d,%d) price=%d", refY, refN, p.YesPriceBps())
	}

	// 75/25 pool
	p75, refY, refN, err := NewPool(100_000_000, 7500, 100)
	if err != nil {
		t.Fatalf("NewPool 75/25 failed: %v", err)
	}
	if p75.YesReserve+refY != 100_000_000 || p75.NoReserve+refN != 100_000_000 {
		t.Fatalf("conservation broken on 75/25 init")
	}
	if p75.YesPriceBps() < 7499 || p75.YesPriceBps() > 7501 {
		t.Fatalf("expected ~7500 bps, got %d", p75.YesPriceBps())
	}

	// 20/80 pool
	p20, refY, refN, err := NewPool(100_000_000, 2000, 100)
	if err != nil {
		t.Fatalf("NewPool 20/80 failed: %v", err)
	}
	if p20.YesReserve+refY != 100_000_000 || p20.NoReserve+refN != 100_000_000 {
		t.Fatalf("conservation broken on 20/80 init")
	}
	if p20.YesPriceBps() < 1999 || p20.YesPriceBps() > 2001 {
		t.Fatalf("expected ~2000 bps, got %d", p20.YesPriceBps())
	}
}

func TestBuyAndSellRoundTripCannotProfit(t *testing.T) {
	// Zero-fee and 1%-fee pools: buying then immediately selling the exact same
	// shares must NEVER yield more collateral than put in (no rounding exploit).
	for _, feeBps := range []int64{0, 100, 300} {
		p, _, _, err := NewPool(100_000_000, 5000, feeBps)
		if err != nil {
			t.Fatalf("NewPool failed: %v", err)
		}
		for _, side := range []Side{SideYes, SideNo} {
			for _, amt := range []int64{1_000, 10_000, 1_234_567, 50_000_000, 200_000_000} {
				kBefore := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
				bq, err := p.ExecuteBuy(side, amt, 1)
				if err != nil {
					t.Fatalf("Buy(%v, %d) failed: %v", side, amt, err)
				}
				kMid := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
				if U128Cmp(kMid, kBefore) < 0 {
					t.Fatalf("k decreased on Buy: before=%v mid=%v", kBefore, kMid)
				}

				sq, err := p.ExecuteSell(side, bq.SharesOut, 1)
				if err != nil {
					t.Fatalf("Sell(%v, %d) failed: %v", side, bq.SharesOut, err)
				}
				kAfter := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
				if U128Cmp(kAfter, kMid) < 0 {
					t.Fatalf("k decreased on Sell: mid=%v after=%v", kMid, kAfter)
				}
				if sq.NetCollateralOut > amt {
					t.Fatalf("EXPLOIT: round-trip profit! fee=%d in=%d out=%d", feeBps, amt, sq.NetCollateralOut)
				}
			}
		}
	}
}

func TestSlippageAndValidation(t *testing.T) {
	p, _, _, err := NewPool(50_000_000, 5000, 100)
	if err != nil {
		t.Fatal(err)
	}
	q, err := p.QuoteBuy(SideYes, 10_000_000)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := p.ExecuteBuy(SideYes, 10_000_000, q.SharesOut+1); err != ErrSlippageExceeded {
		t.Fatalf("expected ErrSlippageExceeded, got %v", err)
	}
	if _, err := p.ExecuteBuy(SideYes, 999, 1); err != ErrAmountTooSmall {
		t.Fatalf("expected ErrAmountTooSmall, got %v", err)
	}
	if _, err := p.ExecuteBuy(Side(99), 10_000, 1); err != ErrInvalidSide {
		t.Fatalf("expected ErrInvalidSide, got %v", err)
	}
}

// TestFuzzConservation10000Steps simulates 10,000 randomized actions across
// multiple traders and LPs (Buy, Sell, AddLiquidity, RemoveLiquidity, Split, Merge,
// ClaimLPFee) and verifies exact vault conservation and k-monotonicity at EVERY step.
func TestFuzzConservation10000Steps(t *testing.T) {
	p, initRefY, initRefN, err := NewPool(200_000_000, 6000, 100)
	if err != nil {
		t.Fatal(err)
	}

	const numUsers = 5
	var userYes [numUsers]int64
	var userNo [numUsers]int64
	var userLP [numUsers]int64
	var feeDebt [numUsers]Uint128

	// User 0 is initial LP.
	userLP[0] = p.TotalLP
	userYes[0] = initRefY
	userNo[0] = initRefN

	assertInvariants := func(step int) {
		var sumY, sumN, sumLP int64
		for i := 0; i < numUsers; i++ {
			if userYes[i] < 0 || userNo[i] < 0 || userLP[i] < 0 {
				t.Fatalf("step %d: negative user balance u=%d (%d,%d,%d)", step, i, userYes[i], userNo[i], userLP[i])
			}
			sumY += userYes[i]
			sumN += userNo[i]
			sumLP += userLP[i]
		}
		if p.YesReserve+sumY != p.Collateral {
			t.Fatalf("step %d: YES conservation failed: pool=%d + users=%d != collateral=%d", step, p.YesReserve, sumY, p.Collateral)
		}
		if p.NoReserve+sumN != p.Collateral {
			t.Fatalf("step %d: NO conservation failed: pool=%d + users=%d != collateral=%d", step, p.NoReserve, sumN, p.Collateral)
		}
		if sumLP != p.TotalLP {
			t.Fatalf("step %d: LP sum %d != TotalLP %d", step, sumLP, p.TotalLP)
		}
		if p.LPFeePool < 0 {
			t.Fatalf("step %d: negative LPFeePool %d", step, p.LPFeePool)
		}
	}

	// Deterministic SplitMix64 PRNG (zero external imports).
	var rng uint64 = 0x9e3779b97f4a7c15
	nextU64 := func() uint64 {
		rng += 0x9e3779b97f4a7c15
		z := rng
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		return z ^ (z >> 31)
	}

	assertInvariants(0)

	var totalClaimedFees int64
	for step := 1; step <= 10_000; step++ {
		u := int(nextU64() % numUsers)
		action := nextU64() % 100

		switch {
		case action < 38: // Buy YES or NO
			side := SideYes
			if nextU64()%2 == 1 {
				side = SideNo
			}
			amt := int64(1_000 + (nextU64() % 25_000_000))
			kBefore := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
			q, err := p.ExecuteBuy(side, amt, 1)
			if err == nil {
				kAfter := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
				if U128Cmp(kAfter, kBefore) < 0 {
					t.Fatalf("step %d: Buy decreased k", step)
				}
				if side == SideYes {
					userYes[u] += q.SharesOut
				} else {
					userNo[u] += q.SharesOut
				}
			}

		case action < 70: // Sell YES or NO
			side := SideYes
			bal := userYes[u]
			if nextU64()%2 == 1 {
				side = SideNo
				bal = userNo[u]
			}
			if bal >= MinTradeAmount {
				sellAmt := int64(MinTradeAmount) + int64(nextU64()%uint64(bal-MinTradeAmount+1))
				kBefore := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
				_, err := p.ExecuteSell(side, sellAmt, 1)
				if err == nil {
					kAfter := U128Mul64(uint64(p.YesReserve), uint64(p.NoReserve))
					if U128Cmp(kAfter, kBefore) < 0 {
						t.Fatalf("step %d: Sell decreased k", step)
					}
					if side == SideYes {
						userYes[u] -= sellAmt
					} else {
						userNo[u] -= sellAmt
					}
				}
			}

		case action < 80: // AddLiquidity
			// First settle pending LP fees before changing LP balance.
			if userLP[u] > 0 {
				pf, err := p.PendingLPFee(userLP[u], feeDebt[u])
				if err != nil {
					t.Fatalf("step %d: PendingLPFee err: %v", step, err)
				}
				if pf > 0 {
					if err := p.DeductLPFee(pf); err != nil {
						t.Fatalf("step %d: DeductLPFee err: %v", step, err)
					}
					totalClaimedFees += pf
				}
			}
			amt := int64(1_000_000 + (nextU64() % 40_000_000))
			q, err := p.ExecuteAddLiquidity(amt, 1)
			if err == nil {
				userLP[u] += q.LPMinted
				userYes[u] += q.RefundYes
				userNo[u] += q.RefundNo
				feeDebt[u] = p.AccFeePerLP
			}

		case action < 88: // RemoveLiquidity (partial)
			if userLP[u] > 10_000 && userLP[u] < p.TotalLP {
				pf, err := p.PendingLPFee(userLP[u], feeDebt[u])
				if err != nil {
					t.Fatalf("step %d: PendingLPFee err: %v", step, err)
				}
				if pf > 0 {
					if err := p.DeductLPFee(pf); err != nil {
						t.Fatalf("step %d: DeductLPFee err: %v", step, err)
					}
					totalClaimedFees += pf
				}
				rm := int64(1 + (nextU64() % uint64(userLP[u]/2)))
				q, err := p.ExecuteRemoveLiquidity(rm)
				if err == nil {
					userLP[u] -= q.LPBurned
					userYes[u] += q.UnpairedYesOut
					userNo[u] += q.UnpairedNoOut
					feeDebt[u] = p.AccFeePerLP
				}
			}

		case action < 94: // Split
			amt := int64(1_000 + (nextU64() % 5_000_000))
			if err := p.Split(amt); err == nil {
				userYes[u] += amt
				userNo[u] += amt
			}

		default: // Merge
			m := userYes[u]
			if userNo[u] < m {
				m = userNo[u]
			}
			if m > 0 {
				mergeAmt := int64(1 + (nextU64() % uint64(m)))
				if err := p.Merge(mergeAmt); err != nil {
					t.Fatalf("step %d: Merge failed: %v", step, err)
				}
				userYes[u] -= mergeAmt
				userNo[u] -= mergeAmt
			}
		}

		assertInvariants(step)
	}

	// Drain all remaining LP positions and verify exact fee + collateral solvency!
	for i := 0; i < numUsers; i++ {
		if userLP[i] > 0 {
			pf, err := p.PendingLPFee(userLP[i], feeDebt[i])
			if err != nil {
				t.Fatalf("final PendingLPFee err: %v", err)
			}
			if pf > 0 {
				if err := p.DeductLPFee(pf); err != nil {
					t.Fatalf("final DeductLPFee err: %v", err)
				}
				totalClaimedFees += pf
			}
			q, err := p.ExecuteRemoveLiquidity(userLP[i])
			if err != nil {
				t.Fatalf("final RemoveLiquidity u=%d failed: %v", i, err)
			}
			userLP[i] -= q.LPBurned
			userYes[i] += q.UnpairedYesOut
			userNo[i] += q.UnpairedNoOut
			feeDebt[i] = p.AccFeePerLP
		}
	}
	assertInvariants(10_001)
	if p.YesReserve != 0 || p.NoReserve != 0 || p.TotalLP != 0 {
		t.Fatalf("expected drained pool, got (%d, %d, LP=%d)", p.YesReserve, p.NoReserve, p.TotalLP)
	}
	if totalClaimedFees+p.LPFeePool != p.TotalFees {
		t.Fatalf("fee conservation mismatch: claimed=%d + remaining=%d != total=%d",
			totalClaimedFees, p.LPFeePool, p.TotalFees)
	}
}
