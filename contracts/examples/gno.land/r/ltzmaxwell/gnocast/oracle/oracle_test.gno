package oracle

import (
	"chain"
	"chain/banker"
	"strings"
	"testing"
	"time"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	alice    = testutils.TestAddress("alice")
	bob      = testutils.TestAddress("bob")
	arbiter2 = testutils.TestAddress("arbiter2")
	arbiter3 = testutils.TestAddress("arbiter3")
	treasury = testutils.TestAddress("treasury")
)

func advanceTime(sec int64) {
	ctx := testing.GetContext()
	ctx.Time = ctx.Time.Add(time.Duration(sec) * time.Second)
	ctx.Height++
	testing.SetContext(ctx)
}

func TestOracleUnchallengedLifecycle(cur realm, t *testing.T) {
	now := time.Now().Unix()
	realmAddr := cur.Address()
	bond := int64(50_000_000)

	// Unauthorized user cannot register a market.
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "oracle: unauthorized caller for RegisterMarket", func() {
		RegisterMarket(cross(cur), "mkt-unchallenged", now+100, bond, 3600, "Will Gno v1.9 ship?", "Official release tag")
	})

	// Admin registers market.
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{})
	RegisterMarket(cross(cur), "mkt-unchallenged", now+100, bond, 3600, "Will Gno v1.9 ship?", "Official release tag")

	// Cannot propose before closeTime.
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	uassert.AbortsWithMessage(t, cur, "oracle: market has not closed yet", func() {
		ProposeOutcome(cross(cur), "mkt-unchallenged", "YES", "https://github.com/gnolang/gno/releases", "sha256:abc")
	})

	ro := banker.NewReadonlyBanker()
	aliceBefore := ro.GetCoin(alice, "ugnot")

	// Advance past closeTime and propose with exact bond.
	advanceTime(120)
	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	ProposeOutcome(cross(cur), "mkt-unchallenged", "YES", "https://github.com/gnolang/gno/releases", "sha256:abc")

	st, out, prop, _ := GetResolution("mkt-unchallenged")
	uassert.Equal(t, StatusProposed, st)
	uassert.Equal(t, OutcomePending, out)
	uassert.Equal(t, alice, prop)

	// Cannot finalize before challenge window ends.
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "oracle: challenge window still open", func() {
		Finalize(cross(cur), "mkt-unchallenged")
	})

	// Advance past 3600s challenge window and finalize permissionlessly as bob.
	advanceTime(3601)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{})
	finalOut := Finalize(cross(cur), "mkt-unchallenged")
	uassert.Equal(t, OutcomeYes, finalOut)

	st, out, _, _ = GetResolution("mkt-unchallenged")
	uassert.Equal(t, StatusResolved, st)
	uassert.Equal(t, OutcomeYes, out)
	uassert.Equal(t, aliceBefore+bond, ro.GetCoin(alice, "ugnot"))

	rendered := Render("case/mkt-unchallenged")
	uassert.True(t, strings.Contains(rendered, "RESOLVED"))
	uassert.True(t, strings.Contains(rendered, "**YES**"))
}

func TestOracleDisputeAndMultiSigSlashing(cur realm, t *testing.T) {
	now := time.Now().Unix()
	realmAddr := cur.Address()
	bond := int64(100_000_000) // 100 GNOT

	// Expand council to 3 arbiters with quorum=2.
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{})
	AddArbiter(cross(cur), arbiter2)
	AddArbiter(cross(cur), arbiter3)
	SetArbiterQuorum(cross(cur), 2)
	uassert.Equal(t, 2, ArbiterQuorum())
	uassert.True(t, IsArbiter(arbiter2))

	RegisterMarket(cross(cur), "mkt-dispute", now+10, bond, 3600, "Did Prop #10 pass?", "GovDAO execution tx")
	advanceTime(20)

	// Alice proposes dishonest NO.
	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	ProposeOutcome(cross(cur), "mkt-dispute", "NO", "https://fake.example", "sha256:fake")

	// Alice cannot dispute her own proposal.
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	uassert.AbortsWithMessage(t, cur, "oracle: proposer cannot dispute own proposal", func() {
		DisputeOutcome(cross(cur), "mkt-dispute", "YES", "https://real.example", "sha256:real")
	})

	// Bob disputes with counter-outcome YES.
	ro := banker.NewReadonlyBanker()
	bobBefore := ro.GetCoin(bob, "ugnot")
	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	DisputeOutcome(cross(cur), "mkt-dispute", "YES", "https://gno.land/r/gov/dao", "sha256:real")

	st, _, _, _ := GetResolution("mkt-dispute")
	uassert.Equal(t, StatusDisputed, st)

	// Unauthorized user cannot vote.
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "oracle: caller is not an authorized arbiter", func() {
		VoteDispute(cross(cur), "mkt-dispute", "NO", "trying to cheat")
	})

	// First arbiter vote (1 of 2): stays DISPUTED.
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	v1 := VoteDispute(cross(cur), "mkt-dispute", "YES", "Verified on GovDAO")
	uassert.Equal(t, OutcomePending, v1)

	// Double vote rejected.
	uassert.AbortsWithMessage(t, cur, "oracle: arbiter already voted on this case", func() {
		VoteDispute(cross(cur), "mkt-dispute", "YES", "duplicate")
	})

	// Second arbiter vote reaches quorum=2 -> resolves YES, slashes Alice!
	testing.SetRealm(testing.NewUserRealm(arbiter2))
	v2 := VoteDispute(cross(cur), "mkt-dispute", "YES", "Confirmed YES")
	uassert.Equal(t, OutcomeYes, v2)

	// Bob receives own 100 GNOT + 80% of Alice's 100 GNOT = 180 GNOT; 20 GNOT to feePool.
	uassert.Equal(t, bobBefore+180_000_000, ro.GetCoin(bob, "ugnot"))
	_, fees, _ := VaultStats()
	uassert.Equal(t, int64(20_000_000), fees)

	// Admin withdraws feePool cleanly.
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	withdrawn := WithdrawFees(cross(cur), treasury)
	uassert.Equal(t, int64(20_000_000), withdrawn)
	uassert.Equal(t, int64(20_000_000), ro.GetCoin(treasury, "ugnot"))
}

func TestOracle7DayLivenessFailsafe(cur realm, t *testing.T) {
	now := time.Now().Unix()
	realmAddr := cur.Address()
	bond := int64(25_000_000)

	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{})
	RegisterMarket(cross(cur), "mkt-expire", now+10, bond, 3600, "Ambiguous event?", "Rubric")
	advanceTime(20)

	ro := banker.NewReadonlyBanker()
	aliceBefore := ro.GetCoin(alice, "ugnot")
	bobBefore := ro.GetCoin(bob, "ugnot")

	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	ProposeOutcome(cross(cur), "mkt-expire", "YES", "https://a.example", "sha256:a")

	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: bond}})
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: bond}})
	DisputeOutcome(cross(cur), "mkt-expire", "NO", "https://b.example", "sha256:b")

	// Cannot expire before 7 days.
	advanceTime(6 * 86_400)
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "oracle: dispute timeout has not elapsed yet", func() {
		ExpireToInvalid(cross(cur), "mkt-expire")
	})

	// After 7 days, anyone triggers ExpireToInvalid -> both bonds refunded & outcome=INVALID!
	advanceTime(86_400 + 10)
	testing.SetRealm(testing.NewUserRealm(treasury))
	testing.SetOriginSend(chain.Coins{})
	out := ExpireToInvalid(cross(cur), "mkt-expire")
	uassert.Equal(t, OutcomeInvalid, out)
	uassert.Equal(t, aliceBefore+bond, ro.GetCoin(alice, "ugnot"))
	uassert.Equal(t, bobBefore+bond, ro.GetCoin(bob, "ugnot"))
}

func TestOracleRejectsCoinsOnNonPayableAndSanitizesRender(cur realm, t *testing.T) {
	now := time.Now().Unix()
	bond := int64(10_000_000)

	// Non-payable admin call rejects accidental attached coins.
	testing.SetRealm(testing.NewUserRealm(DefaultOwnerAddr))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 1_000}})
	uassert.AbortsWithMessage(t, cur, "oracle: non-payable call refuses attached coins", func() {
		AddArbiter(cross(cur), treasury)
	})

	// Register a market with markdown/HTML injection attempts and verify sanitized Render().
	testing.SetOriginSend(chain.Coins{})
	RegisterMarket(
		cross(cur),
		"mkt-inject",
		now+60,
		bond,
		3600,
		"Q | [phish](https://evil.example) <gno-button>Click</gno-button>",
		"Rule line\n\n<script>alert(1)</script>\n[evil](javascript:alert(1))",
	)
	home := Render("")
	uassert.True(t, strings.Contains(home, `\<gno`))
	uassert.True(t, strings.Contains(home, `\[phish\]`))

	detail := Render("case/mkt-inject")
	uassert.True(t, strings.Contains(detail, `\<gno`))
	uassert.True(t, strings.Contains(detail, `\<script>`))

	// 404 path wraps embedded backticks safely inside an inline code span.
	notFound := Render("case/`[evil](https://evil.example)`")
	uassert.True(t, strings.Contains(notFound, "``"))
}
