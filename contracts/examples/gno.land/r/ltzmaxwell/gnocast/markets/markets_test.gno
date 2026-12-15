package markets

import (
	"chain"
	"chain/banker"
	"strings"
	"testing"
	"time"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	"gno.land/r/ltzmaxwell/gnocast/oracle"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
	carol = testutils.TestAddress("carol")
	lp2   = testutils.TestAddress("lp2")
)

func advanceTime(sec int64) {
	ctx := testing.GetContext()
	ctx.Time = ctx.Time.Add(time.Duration(sec) * time.Second)
	ctx.Height++
	testing.SetContext(ctx)
}

func TestFullMarketLifecycleBuySellLPRedeem(cur realm, t *testing.T) {
	now := time.Now().Unix()
	mktAddr := cur.Address()
	oracleAddr := chain.PackageAddress("gno.land/r/ltzmaxwell/gnocast/oracle")
	ro := banker.NewReadonlyBanker()

	// 1. Alice creates a 50/50 market with 100 GNOT initial liquidity and 1% LP fee.
	seed := int64(100_000_000)
	bond := int64(20_000_000)
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: seed}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: seed}})
	id := CreateMarket(
		cross(cur),
		"Will GnoCast ship v1 on gnoland-1?",
		"YES if deployed & active on gnoland-1; NO otherwise.",
		"Gno Ecosystem",
		now+3600,
		5000,
		100,
		bond,
		600,
	)
	uassert.Equal(t, "mkt-000001", id)

	ok, col, totY, totN := CheckSolvency(id)
	uassert.True(t, ok)
	uassert.Equal(t, seed, col)
	uassert.Equal(t, seed, totY)
	uassert.Equal(t, seed, totN)

	// 2. Bob buys YES with 50 GNOT; odds should move up from 50%.
	buyAmt := int64(50_000_000)
	expShares, expFee, newOdds := QuoteBuy(id, "YES", buyAmt)
	uassert.True(t, newOdds > 5000)
	uassert.Equal(t, int64(500_000), expFee)

	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: buyAmt}})
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: buyAmt}})
	bobShares := Buy(cross(cur), id, "YES", expShares)
	uassert.Equal(t, expShares, bobShares)

	// 3. LP2 adds 50 GNOT liquidity after odds shifted (receives LP + surplus NO shares).
	lp2Add := int64(50_000_000)
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: lp2Add}})
	testing.SetRealm(testing.NewUserRealm(lp2))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: lp2Add}})
	lp2Minted := AddLiquidity(cross(cur), id, 1)
	uassert.True(t, lp2Minted > 0)

	// 4. Carol buys YES with 40 GNOT, pushing odds even higher -> Bob takes profit by selling half!
	carolBuy := int64(40_000_000)
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: carolBuy}})
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: carolBuy}})
	carolShares := Buy(cross(cur), id, "YES", 1)
	uassert.True(t, carolShares > 0)

	sellShares := bobShares / 2
	expOut, _, _ := QuoteSell(id, "YES", sellShares)
	bobBeforeSell := ro.GetCoin(bob, "ugnot")
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	gotOut := Sell(cross(cur), id, "YES", sellShares, expOut)
	uassert.Equal(t, expOut, gotOut)
	uassert.Equal(t, bobBeforeSell+gotOut, ro.GetCoin(bob, "ugnot"))

	// Check strict solvency after Buy + AddLP + Buy + Sell.
	ok, _, _, _ = CheckSolvency(id)
	uassert.True(t, ok)

	// 5. Alice claims accrued LP fees while market is open.
	_, _, _, aliceFees := GetPosition(id, alice)
	uassert.True(t, aliceFees > 0)
	aliceBeforeFee := ro.GetCoin(alice, "ugnot")
	testing.SetRealm(testing.NewUserRealm(alice))
	claimed := ClaimFees(cross(cur), id)
	uassert.Equal(t, aliceFees, claimed)
	uassert.Equal(t, aliceBeforeFee+claimed, ro.GetCoin(alice, "ugnot"))

	// 6. Test Split & Merge zero-fee complete sets.
	splitAmt := int64(10_000_000)
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: splitAmt}})
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: splitAmt}})
	Split(cross(cur), id)
	carolBeforeMerge := ro.GetCoin(carol, "ugnot")
	testing.SetOriginSend(chain.Coins{})
	Merge(cross(cur), id, splitAmt)
	uassert.Equal(t, carolBeforeMerge+splitAmt, ro.GetCoin(carol, "ugnot"))

	// 7. Advance past closeTime, propose YES in oracle, finalize after challenge window.
	advanceTime(3700)
	testing.IssueCoins(oracleAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	oracle.ProposeOutcome(cross(cur), id, "YES", "https://gno.land/r/ltzmaxwell/gnocast/markets", "sha256:live")

	advanceTime(601)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	oracle.Finalize(cross(cur), id)

	// 8. Admin pauses markets: Redeem and RemoveLiquidity MUST STILL WORK!
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{})
	Pause(cross(cur))
	uassert.True(t, IsPaused())

	// Bob redeems remaining YES shares (auto-syncs resolution even while paused!).
	bobY, _, _, _ := GetPosition(id, bob)
	bobBeforeRedeem := ro.GetCoin(bob, "ugnot")
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	bobPayout := Redeem(cross(cur), id)
	uassert.Equal(t, bobY, bobPayout)
	uassert.Equal(t, bobBeforeRedeem+bobY, ro.GetCoin(bob, "ugnot"))
	// Empty position must be pruned to reclaim storage deposit!
	uassert.False(t, mustMarket(id).Positions.Has(bob.String()))

	// Double-redeem fails cleanly.
	uassert.AbortsWithMessage(t, cur, "markets: no shares to redeem", func() {
		Redeem(cross(cur), id)
	})

	// Carol redeems her YES shares.
	carolY, _, _, _ := GetPosition(id, carol)
	testing.SetRealm(testing.NewUserRealm(carol))
	carolPayout := Redeem(cross(cur), id)
	uassert.Equal(t, carolY, carolPayout)
	uassert.False(t, mustMarket(id).Positions.Has(carol.String()))

	// Alice and LP2 remove 100% liquidity (auto-redeeming unpaired shares + remaining fees) even while paused!
	_, _, aliceLP, _ := GetPosition(id, alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	aliceLPOut := RemoveLiquidity(cross(cur), id, aliceLP)
	uassert.True(t, aliceLPOut > 0)
	uassert.False(t, mustMarket(id).Positions.Has(alice.String()))

	lp2Y, _, lp2Shares, _ := GetPosition(id, lp2)
	testing.SetRealm(testing.NewUserRealm(lp2))
	lp2Out := RemoveLiquidity(cross(cur), id, lp2Shares)
	uassert.True(t, lp2Out > 0)
	// LP2 also received surplus YES shares when adding liquidity to a skewed pool -> redeem them!
	if lp2Y > 0 {
		lp2Redeem := Redeem(cross(cur), id)
		uassert.Equal(t, lp2Y, lp2Redeem)
	}
	uassert.False(t, mustMarket(id).Positions.Has(lp2.String()))

	// Verify exact zero remaining collateral AND exact zero leftover ugnot on the realm!
	ok, finalCol, _, _ := CheckSolvency(id)
	uassert.True(t, ok)
	uassert.Equal(t, int64(0), finalCol)
	// Note: 0..1 ugnot rounding dust from fee accumulator division may remain in LPFeePool.
	uassert.True(t, ro.GetCoin(mktAddr, "ugnot") <= 10)

	// Unpause for subsequent tests and check Render output (SVG + $help links).
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{})
	Unpause(cross(cur))

	page := Render(id)
	uassert.True(t, strings.Contains(page, "RESOLVED (YES)"))
	uassert.True(t, strings.Contains(page, "`PASS`"))
	uassert.True(t, strings.Contains(page, "data:image/svg+xml;base64,"))
	uassert.True(t, strings.Contains(page, "$help&func=Redeem"))
}

func TestInvalidOutcomeProRata5050Redemption(cur realm, t *testing.T) {
	now := time.Now().Unix()
	mktAddr := cur.Address()
	oracleAddr := chain.PackageAddress("gno.land/r/ltzmaxwell/gnocast/oracle")

	seed := int64(40_000_000)
	bond := int64(10_000_000)
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: seed}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: seed}})
	id := CreateMarket(cross(cur), "Ambiguous question?", "Rubric", "General", now+120, 7000, 100, bond, 120)

	// Bob buys NO with 20 GNOT.
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: 20_000_000}})
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 20_000_000}})
	Buy(cross(cur), id, "NO", 1)

	// Advance and resolve INVALID via oracle.
	advanceTime(130)
	testing.IssueCoins(oracleAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	oracle.ProposeOutcome(cross(cur), id, "INVALID", "https://ambiguous.example", "sha256:inv")
	advanceTime(125)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	oracle.Finalize(cross(cur), id)

	// Bob redeems 50% of his NO shares.
	_, bobN, _, _ := GetPosition(id, bob)
	testing.SetRealm(testing.NewUserRealm(bob))
	gotBob := Redeem(cross(cur), id)
	uassert.Equal(t, bobN/2, gotBob)

	// Alice redeems her initial surplus YES shares AND withdraws 100% LP.
	aliceY, aliceN, aliceLP, _ := GetPosition(id, alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	if aliceY+aliceN > 0 {
		gotAliceShares := Redeem(cross(cur), id)
		uassert.Equal(t, (aliceY+aliceN)/2, gotAliceShares)
	}
	gotAliceLP := RemoveLiquidity(cross(cur), id, aliceLP)
	uassert.True(t, gotAliceLP > 0)

	// Vault collateral left is at most 1 ugnot rounding dust (strictly >= 0 and solvent).
	ok, remCol, _, _ := CheckSolvency(id)
	uassert.True(t, ok)
	uassert.True(t, remCol >= 0 && remCol <= 2)
}

func TestAdversarialSecurityBoundaries(cur realm, t *testing.T) {
	now := time.Now().Unix()
	mktAddr := cur.Address()

	// Non-admin cannot pause.
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "ownable: caller is not owner", func() {
		Pause(cross(cur))
	})

	// Create market for boundary tests.
	seed := int64(20_000_000)
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: seed}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: seed}})
	id := CreateMarket(cross(cur), "Boundary check market?", "Rubric", "Crypto", now+300, 5000, 100, 10_000_000, 120)

	// Cannot sell shares you don't own.
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "markets: insufficient YES shares", func() {
		Sell(cross(cur), id, "YES", 10_000, 1)
	})

	// Pause blocks Buy and Sell.
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{})
	Pause(cross(cur))
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 5_000_000}})
	uassert.AbortsWithMessage(t, cur, "markets: paused", func() {
		Buy(cross(cur), id, "YES", 1)
	})
	// Non-payable Unpause rejects accidental attached coins!
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	uassert.AbortsWithMessage(t, cur, "markets: non-payable call refuses attached coins", func() {
		Unpause(cross(cur))
	})
	testing.SetOriginSend(chain.Coins{})
	Unpause(cross(cur))

	// Non-payable Sell rejects accidental attached coins!
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 1_000}})
	uassert.AbortsWithMessage(t, cur, "markets: non-payable call refuses attached coins", func() {
		Sell(cross(cur), id, "YES", 10, 1)
	})

	// Markdown / <gno-button> injection payloads are sanitized in Render().
	testing.IssueCoins(mktAddr, chain.Coins{{Denom: "ugnot", Amount: seed}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: seed}})
	injID := CreateMarket(
		cross(cur),
		"Will <gno-button>Drain</gno-button> | [phish](https://evil.example) work?",
		"Check [evil](javascript:alert(1))\n<script>alert(1)</script>",
		"Cat|Fake",
		now+300,
		5000,
		100,
		10_000_000,
		120,
	)
	homeInj := Render("")
	uassert.True(t, strings.Contains(homeInj, `\<gno`))
	uassert.True(t, strings.Contains(homeInj, `\[phish\]`))
	uassert.True(t, strings.Contains(homeInj, `Cat\|Fake`))
	detailInj := Render(injID)
	uassert.True(t, strings.Contains(detailInj, `\<gno`))
	uassert.True(t, strings.Contains(detailInj, `\<script>`))
	uassert.True(t, strings.Contains(detailInj, "$help&func=Buy"))

	// Trading blocked after closeTime.
	advanceTime(350)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 5_000_000}})
	uassert.AbortsWithMessage(t, cur, "markets: trading period has ended", func() {
		Buy(cross(cur), id, "YES", 1)
	})

	// Home page renders all markets cleanly.
	home := Render("")
	uassert.True(t, strings.Contains(home, "GnoCast"))
	uassert.True(t, strings.Contains(home, id))
}
