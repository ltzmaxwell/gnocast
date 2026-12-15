// Package oracle implements a UMA-style optimistic bond resolver with multi-sig
// arbiter dispute escalation and a 7-day liveness failsafe for GnoCast markets.
//
// Security properties:
//   - Every crossing entrypoint enforces cur.IsCurrent() to block forged/stale realm handles.
//   - Admin and Arbiter Council actions reject session keys via runtime.GetSessionInfo()
//     while scoped session keys may still submit bonded optimistic proposals/disputes.
//   - Payable calls enforce runtime.AssertOriginCall() + cur.Previous().IsUserCall()
//     and exact single-denom ugnot bond payment; non-payable calls refuse attached coins.
//   - Banker instances are never persisted across transactions.
//   - Checks-Effects-Interactions is enforced before every SendCoins payout.
//   - activeBonds and feePool are accounted separately so admin withdrawals can
//     never touch user bonds.
package oracle

import (
	"chain"
	"chain/banker"
	"chain/runtime"
	"chain/runtime/unsafe"
	"strconv"
	"strings"
	"time"

	"gno.land/p/nt/avl/v0"
	"gno.land/p/nt/ownable/v0"
	"gno.land/p/nt/ufmt/v0"
)

// Outcome represents a market's final resolution.
const (
	OutcomePending uint8 = 0
	OutcomeYes     uint8 = 1
	OutcomeNo      uint8 = 2
	OutcomeInvalid uint8 = 3
)

// Status represents an oracle case lifecycle state.
const (
	StatusWaiting  uint8 = 0
	StatusProposed uint8 = 1
	StatusDisputed uint8 = 2
	StatusResolved uint8 = 3
)

const (
	// DefaultOwnerAddr is ltzmaxwell's deployer/admin address.
	DefaultOwnerAddr address = "g1xnv893735y5ef0we0e8w3empa55lnvkfcmn3qs"
	// DefaultMarketsPkg is the trusted GnoCast markets realm path.
	DefaultMarketsPkg string = "gno.land/r/ltzmaxwell/gnocast/markets"

	// MinBondAmount is 1 GNOT (1_000_000 ugnot).
	MinBondAmount int64 = 1_000_000
	// DefaultBondAmount is 50 GNOT (50_000_000 ugnot).
	DefaultBondAmount int64 = 50_000_000
	// MinChallengeWindowSec is 60 seconds (allows fast testnet trials; mainnet defaults to 24h).
	MinChallengeWindowSec int64 = 60
	// DefaultChallengeWindowSec is 24 hours.
	DefaultChallengeWindowSec int64 = 86_400
	// MaxChallengeWindowSec is 14 days.
	MaxChallengeWindowSec int64 = 14 * 86_400
	// DisputeTimeoutSec is 7 days before permissionless ExpireToInvalid unlocks funds.
	DisputeTimeoutSec int64 = 7 * 86_400

	// WinnerSlashShareBps gives 80% of the slashed loser bond to the honest party;
	// 20% goes to the oracle fee pool to discourage wash-disputing.
	WinnerSlashShareBps int64 = 8_000
	bpsScale            int64 = 10_000

	maxEvidenceLen = 512
	maxNoteLen     = 512
	maxQuestionLen = 280
	maxRubricLen   = 1000
)

// Case holds all state for one market's optimistic resolution lifecycle.
type Case struct {
	MarketID        string
	Question        string
	Rubric          string
	CloseTime       int64
	BondAmount      int64
	ChallengeWindow int64

	Status uint8

	Proposer          address
	ProposedOutcome   uint8
	EvidenceURL       string
	EvidenceHash      string
	ProposedAt        int64
	ChallengeDeadline int64

	Challenger      address
	CounterOutcome  uint8
	CounterEvidence string
	CounterHash     string
	DisputedAt      int64
	DisputeDeadline int64

	// Arbiter council votes for disputed cases: addr -> uint8 outcome
	ArbiterVotes *avl.Tree
	YesVotes     int
	NoVotes      int
	InvalidVotes int

	FinalOutcome uint8
	ResolvedAt   int64
	RulingNote   string
	SlashedParty address
	BondSettled  bool
}

var (
	owner          = ownable.NewWithAddress(DefaultOwnerAddr)
	marketsPkgPath = DefaultMarketsPkg

	arbiters      = avl.NewTree() // addr string -> bool
	arbiterQuorum = 1

	cases       = avl.NewTree() // marketID -> *Case
	activeBonds int64           // total ugnot currently locked in open proposer/challenger bonds
	feePool     int64           // accumulated slash fees withdrawable by owner
)

func init() {
	arbiters.Set(DefaultOwnerAddr.String(), true)
}

// OutcomeName returns the canonical uppercase string for an outcome code.
func OutcomeName(o uint8) string {
	switch o {
	case OutcomeYes:
		return "YES"
	case OutcomeNo:
		return "NO"
	case OutcomeInvalid:
		return "INVALID"
	default:
		return "PENDING"
	}
}

// StatusName returns the canonical uppercase string for a case status code.
func StatusName(s uint8) string {
	switch s {
	case StatusWaiting:
		return "WAITING"
	case StatusProposed:
		return "PROPOSED"
	case StatusDisputed:
		return "DISPUTED"
	case StatusResolved:
		return "RESOLVED"
	default:
		return "UNKNOWN"
	}
}

func isValidFinalOutcome(o uint8) bool {
	return o == OutcomeYes || o == OutcomeNo || o == OutcomeInvalid
}

func parseOutcome(s string) uint8 {
	switch strings.ToUpper(strings.TrimSpace(s)) {
	case "YES":
		return OutcomeYes
	case "NO":
		return OutcomeNo
	case "INVALID":
		return OutcomeInvalid
	default:
		panic("oracle: outcome must be YES, NO, or INVALID")
	}
}

func assertCurrent(cur realm) {
	if !cur.IsCurrent() {
		panic("oracle: stale or forged realm handle")
	}
}

func assertNotSessionKey() {
	_, _, _, isSession := runtime.GetSessionInfo()
	if isSession {
		panic("oracle: session keys cannot perform admin or arbiter actions")
	}
}

func assertNoCoins(cur realm) {
	if cur.Previous().IsUserCall() && len(unsafe.OriginSend()) > 0 {
		panic("oracle: non-payable call refuses attached coins")
	}
}

func assertAdmin(cur realm) {
	assertCurrent(cur)
	assertNotSessionKey()
	assertNoCoins(cur)
	owner.AssertOwnedBy(cur.Previous().Address())
}

func assertExactBondPayment(cur realm, expected int64) address {
	assertCurrent(cur)
	prev := cur.Previous()
	if !prev.IsUserCall() {
		panic("oracle: payable calls must come directly from an EOA")
	}
	sent := unsafe.OriginSend()
	if len(sent) != 1 || sent[0].Denom != "ugnot" || sent[0].Amount != expected {
		panic(ufmt.Sprintf("oracle: must send exact bond of %d ugnot", expected))
	}
	return prev.Address()
}

// SetMarketsPkg updates the authorized markets realm path (admin only).
func SetMarketsPkg(cur realm, pkgPath string) {
	assertAdmin(cur)
	pkgPath = strings.TrimSpace(pkgPath)
	if pkgPath == "" {
		panic("oracle: empty markets package path")
	}
	marketsPkgPath = pkgPath
}

// AddArbiter adds a council arbiter address (admin only).
func AddArbiter(cur realm, addr address) {
	assertAdmin(cur)
	if !addr.IsValid() {
		panic("oracle: invalid arbiter address")
	}
	arbiters.Set(addr.String(), true)
}

// RemoveArbiter removes an arbiter, preserving quorum <= arbiter count (admin only).
func RemoveArbiter(cur realm, addr address) {
	assertAdmin(cur)
	if !arbiters.Has(addr.String()) {
		panic("oracle: address is not an arbiter")
	}
	if arbiters.Size()-1 < arbiterQuorum {
		panic("oracle: cannot drop arbiter count below quorum")
	}
	arbiters.Remove(addr.String())
}

// SetArbiterQuorum configures how many arbiter votes finalize a dispute (admin only).
func SetArbiterQuorum(cur realm, q int) {
	assertAdmin(cur)
	if q < 1 || q > arbiters.Size() {
		panic(ufmt.Sprintf("oracle: quorum must be in [1, %d]", arbiters.Size()))
	}
	arbiterQuorum = q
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

// RegisterMarket registers a market's resolution parameters.
// Callable only by the configured markets realm or the oracle admin.
func RegisterMarket(
	cur realm,
	marketID string,
	closeTime int64,
	bondAmount int64,
	challengeWindow int64,
	question string,
	rubric string,
) {
	assertCurrent(cur)
	prev := cur.Previous()
	isMarketsRealm := prev.IsCode() && !prev.IsEphemeral() && prev.PkgPath() == marketsPkgPath
	if !isMarketsRealm {
		assertNotSessionKey()
		assertNoCoins(cur)
		if !owner.OwnedBy(prev.Address()) {
			panic("oracle: unauthorized caller for RegisterMarket")
		}
	}
	marketID = strings.TrimSpace(marketID)
	if marketID == "" {
		panic("oracle: empty marketID")
	}
	if cases.Has(marketID) {
		panic("oracle: market already registered")
	}
	if bondAmount < MinBondAmount {
		panic(ufmt.Sprintf("oracle: bondAmount must be >= %d ugnot", MinBondAmount))
	}
	if challengeWindow < MinChallengeWindowSec || challengeWindow > MaxChallengeWindowSec {
		panic(ufmt.Sprintf("oracle: challengeWindow must be in [%d, %d]s", MinChallengeWindowSec, MaxChallengeWindowSec))
	}
	question = strings.TrimSpace(question)
	rubric = strings.TrimSpace(rubric)
	if len(question) == 0 || len(question) > maxQuestionLen {
		panic("oracle: invalid question length")
	}
	if len(rubric) == 0 || len(rubric) > maxRubricLen {
		panic("oracle: invalid rubric length")
	}

	c := &Case{
		MarketID:        marketID,
		Question:        question,
		Rubric:          rubric,
		CloseTime:       closeTime,
		BondAmount:      bondAmount,
		ChallengeWindow: challengeWindow,
		Status:          StatusWaiting,
		ArbiterVotes:    avl.NewTree(),
	}
	cases.Set(marketID, c)

	chain.Emit(
		"OracleRegistered",
		"market_id", marketID,
		"close_time", strconv.FormatInt(closeTime, 10),
		"bond_amount", strconv.FormatInt(bondAmount, 10),
		"challenge_window", strconv.FormatInt(challengeWindow, 10),
	)
}

// ProposeOutcome submits an optimistic outcome after closeTime, locking the exact bond.
func ProposeOutcome(cur realm, marketID string, outcomeStr string, evidenceURL string, evidenceHash string) {
	assertCurrent(cur)
	c := mustCase(marketID)
	if c.Status != StatusWaiting {
		panic("oracle: case is not awaiting proposal")
	}
	now := time.Now().Unix()
	if now < c.CloseTime {
		panic("oracle: market has not closed yet")
	}
	outcome := parseOutcome(outcomeStr)
	evidenceURL = strings.TrimSpace(evidenceURL)
	evidenceHash = strings.TrimSpace(evidenceHash)
	if len(evidenceURL) == 0 || len(evidenceURL) > maxEvidenceLen {
		panic("oracle: evidenceURL must be 1..512 bytes")
	}
	if len(evidenceHash) > maxEvidenceLen {
		panic("oracle: evidenceHash too long")
	}

	runtime.AssertOriginCall()
	caller := assertExactBondPayment(cur, c.BondAmount)

	c.Status = StatusProposed
	c.Proposer = caller
	c.ProposedOutcome = outcome
	c.EvidenceURL = evidenceURL
	c.EvidenceHash = evidenceHash
	c.ProposedAt = now
	c.ChallengeDeadline = now + c.ChallengeWindow
	activeBonds += c.BondAmount

	chain.Emit(
		"OutcomeProposed",
		"market_id", marketID,
		"proposer", caller.String(),
		"outcome", OutcomeName(outcome),
		"bond", strconv.FormatInt(c.BondAmount, 10),
		"evidence_url", evidenceURL,
		"evidence_hash", evidenceHash,
		"challenge_deadline", strconv.FormatInt(c.ChallengeDeadline, 10),
	)
}

// DisputeOutcome challenges a proposed outcome within the challenge window by locking a matching bond.
func DisputeOutcome(cur realm, marketID string, counterOutcomeStr string, counterEvidence string, counterHash string) {
	assertCurrent(cur)
	c := mustCase(marketID)
	if c.Status != StatusProposed {
		panic("oracle: case is not in PROPOSED state")
	}
	now := time.Now().Unix()
	if now >= c.ChallengeDeadline {
		panic("oracle: challenge window has elapsed")
	}
	counterOutcome := parseOutcome(counterOutcomeStr)
	if counterOutcome == c.ProposedOutcome {
		panic("oracle: counter-outcome must differ from proposed outcome")
	}
	counterEvidence = strings.TrimSpace(counterEvidence)
	counterHash = strings.TrimSpace(counterHash)
	if len(counterEvidence) == 0 || len(counterEvidence) > maxEvidenceLen {
		panic("oracle: counterEvidence must be 1..512 bytes")
	}
	if len(counterHash) > maxEvidenceLen {
		panic("oracle: counterHash too long")
	}
	if cur.Previous().Address() == c.Proposer {
		panic("oracle: proposer cannot dispute own proposal")
	}

	runtime.AssertOriginCall()
	caller := assertExactBondPayment(cur, c.BondAmount)

	c.Status = StatusDisputed
	c.Challenger = caller
	c.CounterOutcome = counterOutcome
	c.CounterEvidence = counterEvidence
	c.CounterHash = counterHash
	c.DisputedAt = now
	c.DisputeDeadline = now + DisputeTimeoutSec
	activeBonds += c.BondAmount

	chain.Emit(
		"OutcomeDisputed",
		"market_id", marketID,
		"challenger", caller.String(),
		"counter_outcome", OutcomeName(counterOutcome),
		"bond", strconv.FormatInt(c.BondAmount, 10),
		"counter_evidence", counterEvidence,
		"dispute_deadline", strconv.FormatInt(c.DisputeDeadline, 10),
	)
}

// Finalize settles an unchallenged proposal once challengeDeadline has passed and refunds the proposer bond.
func Finalize(cur realm, marketID string) uint8 {
	assertCurrent(cur)
	assertNoCoins(cur)
	c := mustCase(marketID)
	if c.Status != StatusProposed {
		panic("oracle: case is not in PROPOSED state")
	}
	now := time.Now().Unix()
	if now < c.ChallengeDeadline {
		panic("oracle: challenge window still open")
	}
	if c.BondSettled {
		panic("oracle: bond already settled")
	}

	// Effects first before external coin send.
	c.Status = StatusResolved
	c.FinalOutcome = c.ProposedOutcome
	c.ResolvedAt = now
	c.RulingNote = "Finalized unchallenged after challenge window"
	c.BondSettled = true
	activeBonds -= c.BondAmount

	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	b.SendCoins(cur.Address(), c.Proposer, chain.Coins{{Denom: "ugnot", Amount: c.BondAmount}})

	chain.Emit(
		"OutcomeResolved",
		"market_id", marketID,
		"outcome", OutcomeName(c.FinalOutcome),
		"mode", "UNCHALLENGED",
		"slashed", "",
		"resolved_at", strconv.FormatInt(now, 10),
	)
	return c.FinalOutcome
}

// VoteDispute lets an Arbiter Council member vote on a disputed case.
// Once any outcome reaches arbiterQuorum, the case resolves immediately and bonds settle.
func VoteDispute(cur realm, marketID string, outcomeStr string, rulingNote string) uint8 {
	assertCurrent(cur)
	assertNotSessionKey()
	assertNoCoins(cur)
	c := mustCase(marketID)
	if c.Status != StatusDisputed {
		panic("oracle: case is not in DISPUTED state")
	}
	caller := cur.Previous().Address()
	if !arbiters.Has(caller.String()) {
		panic("oracle: caller is not an authorized arbiter")
	}
	if c.ArbiterVotes.Has(caller.String()) {
		panic("oracle: arbiter already voted on this case")
	}
	rulingNote = strings.TrimSpace(rulingNote)
	if len(rulingNote) > maxNoteLen {
		panic("oracle: rulingNote too long")
	}

	vote := parseOutcome(outcomeStr)
	c.ArbiterVotes.Set(caller.String(), vote)
	switch vote {
	case OutcomeYes:
		c.YesVotes++
	case OutcomeNo:
		c.NoVotes++
	case OutcomeInvalid:
		c.InvalidVotes++
	}

	chain.Emit(
		"ArbiterVoted",
		"market_id", marketID,
		"arbiter", caller.String(),
		"vote", OutcomeName(vote),
		"note", rulingNote,
	)

	var winning uint8
	switch {
	case c.YesVotes >= arbiterQuorum:
		winning = OutcomeYes
	case c.NoVotes >= arbiterQuorum:
		winning = OutcomeNo
	case c.InvalidVotes >= arbiterQuorum:
		winning = OutcomeInvalid
	default:
		return OutcomePending
	}

	now := time.Now().Unix()
	totalLocked := c.BondAmount * 2

	// Effects strictly before minting banker or calling SendCoins.
	c.Status = StatusResolved
	c.FinalOutcome = winning
	c.ResolvedAt = now
	c.RulingNote = rulingNote
	c.BondSettled = true
	activeBonds -= totalLocked

	var winner address
	var winnerPayout int64
	switch {
	case winning == c.ProposedOutcome:
		c.SlashedParty = c.Challenger
		bonus := (c.BondAmount * WinnerSlashShareBps) / bpsScale
		feePool += c.BondAmount - bonus
		winner = c.Proposer
		winnerPayout = c.BondAmount + bonus
	case winning == c.CounterOutcome:
		c.SlashedParty = c.Proposer
		bonus := (c.BondAmount * WinnerSlashShareBps) / bpsScale
		feePool += c.BondAmount - bonus
		winner = c.Challenger
		winnerPayout = c.BondAmount + bonus
	}

	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	selfAddr := cur.Address()
	if winner != "" {
		b.SendCoins(selfAddr, winner, chain.Coins{{Denom: "ugnot", Amount: winnerPayout}})
	} else {
		// Third outcome (e.g. proposer=YES, challenger=NO, arbiters=INVALID): refund both bonds.
		b.SendCoins(selfAddr, c.Proposer, chain.Coins{{Denom: "ugnot", Amount: c.BondAmount}})
		b.SendCoins(selfAddr, c.Challenger, chain.Coins{{Denom: "ugnot", Amount: c.BondAmount}})
	}

	chain.Emit(
		"OutcomeResolved",
		"market_id", marketID,
		"outcome", OutcomeName(winning),
		"mode", "ARBITER_COUNCIL",
		"slashed", c.SlashedParty.String(),
		"resolved_at", strconv.FormatInt(now, 10),
	)
	return winning
}

// ExpireToInvalid is a permissionless liveness failsafe: if arbiters fail to resolve
// a dispute within 7 days, both bonds are refunded and the market settles to INVALID (50/50 redeem).
func ExpireToInvalid(cur realm, marketID string) uint8 {
	assertCurrent(cur)
	assertNoCoins(cur)
	c := mustCase(marketID)
	if c.Status != StatusDisputed {
		panic("oracle: case is not in DISPUTED state")
	}
	now := time.Now().Unix()
	if now < c.DisputeDeadline {
		panic("oracle: dispute timeout has not elapsed yet")
	}
	if c.BondSettled {
		panic("oracle: bonds already settled")
	}

	totalLocked := c.BondAmount * 2
	c.Status = StatusResolved
	c.FinalOutcome = OutcomeInvalid
	c.ResolvedAt = now
	c.RulingNote = "Expired after 7-day arbiter timeout (liveness failsafe)"
	c.BondSettled = true
	activeBonds -= totalLocked

	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	selfAddr := cur.Address()
	b.SendCoins(selfAddr, c.Proposer, chain.Coins{{Denom: "ugnot", Amount: c.BondAmount}})
	b.SendCoins(selfAddr, c.Challenger, chain.Coins{{Denom: "ugnot", Amount: c.BondAmount}})

	chain.Emit(
		"OracleExpiredInvalid",
		"market_id", marketID,
		"resolved_at", strconv.FormatInt(now, 10),
	)
	return OutcomeInvalid
}

// WithdrawFees withdraws accumulated slash fees (never activeBonds) to `to` (admin only).
func WithdrawFees(cur realm, to address) int64 {
	assertAdmin(cur)
	if !to.IsValid() {
		panic("oracle: invalid recipient address")
	}
	amt := feePool
	if amt <= 0 {
		panic("oracle: no fees to withdraw")
	}
	feePool = 0
	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	b.SendCoins(cur.Address(), to, chain.Coins{{Denom: "ugnot", Amount: amt}})
	return amt
}

// GetResolution returns read-only resolution status for markets realm & external queries.
func GetResolution(marketID string) (status uint8, outcome uint8, proposer address, resolvedAt int64) {
	v := cases.Get(marketID)
	if v == nil {
		return StatusWaiting, OutcomePending, "", 0
	}
	c := v.(*Case)
	return c.Status, c.FinalOutcome, c.Proposer, c.ResolvedAt
}

// IsArbiter reports whether addr is currently in the Arbiter Council.
func IsArbiter(addr address) bool {
	return arbiters.Has(addr.String())
}

// ArbiterQuorum returns the current required quorum.
func ArbiterQuorum() int {
	return arbiterQuorum
}

// VaultStats returns live bond and fee accounting figures.
func VaultStats() (lockedBonds int64, accruedFees int64, totalCases int) {
	return activeBonds, feePool, cases.Size()
}

func mustCase(marketID string) *Case {
	v := cases.Get(marketID)
	if v == nil {
		panic("oracle: unknown marketID " + marketID)
	}
	return v.(*Case)
}
