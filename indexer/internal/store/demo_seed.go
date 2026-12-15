package store

import (
	"fmt"
	"strconv"
	"time"

	"github.com/ltzmaxwell/gnocast/indexer/internal/fpmm"
)

const (
	DemoUserAddr     = "g1xnv893735y5ef0we0e8w3empa55lnvkfcmn3qs"
	DemoTraderAlice  = "g1alice7x9k2m4p6q8r0s2t4u6v8w0x2y4z6a8c"
	DemoTraderBob    = "g1bob4m2n8p5q7r9s1t3u5v7w9x1y3z5a7b9d2e"
	DemoTraderCarol  = "g1carol9f1g3h5j7k9l1m3n5p7q9r1s3t5u7v9w"
	DemoTraderDave   = "g1dave2w4x6y8z0a2b4c6d8e0f2g4h6j8k0m2n4"
	DemoArbiterAddr2 = "g1arb2a4b6c8d0e2f4g6h8j0k2m4n6p8q0r2s4t"
)

// SeedDemo populates realistic gnoland-1 ecosystem markets, trade histories,
// an active optimistic proposal, an active dispute under Arbiter Council review,
// and a resolved market ready for redemption (only if the store is empty).
func (s *Store) SeedDemo() error {
	if s.Health().MarketCount > 0 {
		return nil
	}

	now := time.Now().Unix()
	height := int64(2_270_000)

	type demoSpec struct {
		question        string
		rubric          string
		category        string
		closeOffset     int64
		seedGnot        int64
		initYesBps      int64
		bondGnot        int64
		challengeWindow int64
		trades          []struct {
			offsetSec int64
			trader    string
			action    string
			side      string
			amtGnot   int64
		}
		postState string // "" | "PROPOSED" | "DISPUTED" | "RESOLVED_YES"
	}

	specs := []demoSpec{
		{
			question:        "Will Gno v1.9 ship with integer overflow panics enabled by default (#6611)?",
			rubric:          "Resolves YES if an official gnolang/gno v1.9.x release tag or gnoland-1 upgrade proposal enables checked integer overflow panics by default before close time. Resolves NO otherwise.",
			category:        "Gno Ecosystem",
			closeOffset:     45 * 86_400,
			seedGnot:        250,
			initYesBps:      6200,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-6 * 86_400, DemoTraderAlice, "BUY", "YES", 45},
				{-5 * 86_400, DemoTraderBob, "BUY", "NO", 30},
				{-4 * 86_400, DemoTraderCarol, "BUY", "YES", 60},
				{-3 * 86_400, DemoUserAddr, "BUY", "YES", 50},
				{-2 * 86_400, DemoTraderDave, "BUY", "NO", 25},
				{-30 * 3600, DemoTraderAlice, "BUY", "YES", 35},
				{-12 * 3600, DemoTraderBob, "BUY", "NO", 20},
				{-4 * 3600, DemoTraderCarol, "BUY", "YES", 40},
				{-1 * 3600, DemoTraderDave, "BUY", "YES", 18},
			},
		},
		{
			question:        "Will GNOT trade above $0.10 on CoinGecko before March 31, 2027?",
			rubric:          "Resolves YES if GNOT's daily high or spot price on CoinGecko reaches or exceeds $0.10 USD at any timestamp prior to 2027-03-31 23:59 UTC. Verified via CoinGecko historical OHLC.",
			category:        "Crypto",
			closeOffset:     105 * 86_400,
			seedGnot:        400,
			initYesBps:      4200,
			bondGnot:        100,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-7 * 86_400, DemoTraderBob, "BUY", "YES", 80},
				{-5 * 86_400, DemoTraderCarol, "BUY", "NO", 55},
				{-4 * 86_400, DemoTraderDave, "BUY", "YES", 95},
				{-3 * 86_400, DemoTraderAlice, "BUY", "YES", 65},
				{-2 * 86_400, DemoUserAddr, "BUY", "NO", 40},
				{-18 * 3600, DemoTraderBob, "BUY", "YES", 50},
				{-6 * 3600, DemoTraderCarol, "BUY", "YES", 75},
				{-2 * 3600, DemoTraderAlice, "BUY", "NO", 35},
			},
		},
		{
			question:        "Will GovDAO pass the next validator set expansion (>40 active validators) in Q1 2027?",
			rubric:          "Resolves YES if a GovDAO proposal expanding the active gnoland-1 validator set past 40 validators is executed on-chain before 2027-04-01 00:00 UTC.",
			category:        "GovDAO",
			closeOffset:     106 * 86_400,
			seedGnot:        200,
			initYesBps:      5500,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-6 * 86_400, DemoTraderCarol, "BUY", "YES", 40},
				{-4 * 86_400, DemoTraderDave, "BUY", "YES", 35},
				{-2 * 86_400, DemoTraderBob, "BUY", "NO", 50},
				{-16 * 3600, DemoUserAddr, "BUY", "YES", 30},
				{-5 * 3600, DemoTraderAlice, "BUY", "YES", 45},
			},
		},
		{
			question:        "Will Adena MCP cross 10,000 autonomous agent transactions on gnoland-1 by Q2 2027?",
			rubric:          "Resolves YES if public GnoScan/Onbloc metrics or verifiable on-chain session-key stats confirm >=10,000 Adena MCP agent transactions before 2027-07-01 00:00 UTC.",
			category:        "AI & Tech",
			closeOffset:     190 * 86_400,
			seedGnot:        180,
			initYesBps:      4800,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-5 * 86_400, DemoTraderAlice, "BUY", "YES", 55},
				{-3 * 86_400, DemoTraderBob, "BUY", "YES", 42},
				{-28 * 3600, DemoTraderDave, "BUY", "NO", 30},
				{-8 * 3600, DemoTraderCarol, "BUY", "YES", 38},
			},
		},
		{
			question:        "Will GnoSwap exceed $25M total value locked (TVL) on gnoland-1 in Q1 2027?",
			rubric:          "Resolves YES if GnoSwap official dashboard or DeFiLlama reports >= $25,000,000 USD TVL on gnoland-1 for at least 24 consecutive hours during Q1 2027.",
			category:        "Gno Ecosystem",
			closeOffset:     105 * 86_400,
			seedGnot:        220,
			initYesBps:      3500,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-6 * 86_400, DemoTraderDave, "BUY", "NO", 40},
				{-4 * 86_400, DemoTraderAlice, "BUY", "YES", 60},
				{-2 * 86_400, DemoTraderBob, "BUY", "YES", 45},
				{-10 * 3600, DemoTraderCarol, "BUY", "NO", 22},
			},
		},
		{
			question:        "Will gnoland-1 replace manual inert package approval with automated on-chain gating by Feb 2027?",
			rubric:          "Resolves YES if gnoland-1 governance updates CodeSubmissionPolicy away from manual inert approval or deploys automated deterministic verification gating before 2027-02-28 23:59 UTC.",
			category:        "GovDAO",
			closeOffset:     74 * 86_400,
			seedGnot:        160,
			initYesBps:      5000,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-5 * 86_400, DemoTraderBob, "BUY", "YES", 35},
				{-3 * 86_400, DemoTraderCarol, "BUY", "YES", 48},
				{-20 * 3600, DemoTraderDave, "BUY", "NO", 25},
			},
		},
		{
			question:        "Did Gnome Tavern Hackathon draw more than 300 package deployments on gnoland-1 before Dec 15?",
			rubric:          "Resolves YES if gnoland-1 chain indexer records >= 300 new package deployments in the 7-day window preceding 2026-12-15 00:00 UTC.",
			category:        "Gno Ecosystem",
			closeOffset:     -14 * 3600,
			seedGnot:        150,
			initYesBps:      5500,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-5 * 86_400, DemoTraderAlice, "BUY", "YES", 40},
				{-3 * 86_400, DemoTraderBob, "BUY", "NO", 35},
				{-2 * 86_400, DemoUserAddr, "BUY", "YES", 45},
				{-20 * 3600, DemoTraderCarol, "BUY", "YES", 55},
			},
			postState: "PROPOSED",
		},
		{
			question:        "Did HTX account for over 60% of GNOT 24h CEX trading volume on Dec 14, 2026?",
			rubric:          "Resolves YES if CoinGecko 24h exchange volume breakdown on 2026-12-14 shows HTX >= 60% share of total GNOT spot volume.",
			category:        "Crypto",
			closeOffset:     -2 * 86_400,
			seedGnot:        140,
			initYesBps:      5000,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-6 * 86_400, DemoTraderDave, "BUY", "NO", 30},
				{-4 * 86_400, DemoUserAddr, "BUY", "YES", 60},
				{-3 * 86_400, DemoTraderAlice, "BUY", "YES", 50},
			},
			postState: "DISPUTED",
		},
		{
			question:        "Did GNOT list on at least two new CEXs (HTX & MEXC) before Dec 15, 2026?",
			rubric:          "Resolves YES if GNOT spot pairs are live and tracked on CoinGecko for both HTX and MEXC before 2026-12-15 00:00 UTC.",
			category:        "Crypto",
			closeOffset:     -4 * 86_400,
			seedGnot:        180,
			initYesBps:      5000,
			bondGnot:        50,
			challengeWindow: 86_400,
			trades: []struct {
				offsetSec int64
				trader    string
				action    string
				side      string
				amtGnot   int64
			}{
				{-7 * 86_400, DemoTraderBob, "BUY", "NO", 35},
				{-6 * 86_400, DemoUserAddr, "BUY", "YES", 75},
				{-5 * 86_400, DemoTraderCarol, "BUY", "YES", 65},
			},
			postState: "RESOLVED_YES",
		},
	}

	for idx, sp := range specs {
		id := fmt.Sprintf("mkt-%06d", idx+1)
		seed := sp.seedGnot * 1_000_000
		bond := sp.bondGnot * 1_000_000
		yRes, nRes, _, _ := fpmm.InitReserves(seed, sp.initYesBps)
		createdAt := now - 8*86_400 + int64(idx*1800)
		closeTime := now + sp.closeOffset

		height += 10
		if err := s.Ingest(ChainEvent{
			Height:    height,
			TxHash:    fmt.Sprintf("0xDEMO_CREATE_%02d", idx+1),
			PkgPath:   s.marketsPkg,
			Type:      "MarketCreated",
			Timestamp: createdAt,
			Attrs: map[string]string{
				"market_id":        id,
				"creator":          DemoUserAddr,
				"category":         sp.category,
				"question":         sp.question,
				"rubric":           sp.rubric,
				"close_time":       strconv.FormatInt(closeTime, 10),
				"seed":             strconv.FormatInt(seed, 10),
				"fee_bps":          strconv.FormatInt(fpmm.DefaultFeeBps, 10),
				"bond_amount":      strconv.FormatInt(bond, 10),
				"challenge_window": strconv.FormatInt(sp.challengeWindow, 10),
				"yes_price_bps":    strconv.FormatInt(fpmm.YesPriceBps(yRes, nRes), 10),
				"yes_reserve":      strconv.FormatInt(yRes, 10),
				"no_reserve":       strconv.FormatInt(nRes, 10),
				"timestamp":        strconv.FormatInt(createdAt, 10),
			},
		}); err != nil {
			return err
		}

		curY, curN, curCol, curVol := yRes, nRes, seed, int64(0)
		for tIdx, tr := range sp.trades {
			gross := tr.amtGnot * 1_000_000
			q, err := fpmm.QuoteBuy(curY, curN, curCol, fpmm.DefaultFeeBps, tr.side, gross)
			if err != nil {
				return err
			}
			curY = q.NewYesReserve
			curN = q.NewNoReserve
			curCol += q.NetCollateral
			curVol += gross
			ts := now + tr.offsetSec
			if ts < createdAt+60 {
				ts = createdAt + int64((tIdx+1)*120)
			}
			height += 5
			if err := s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_TR_%02d_%02d", idx+1, tIdx+1),
				PkgPath:   s.marketsPkg,
				Type:      "Trade",
				Timestamp: ts,
				Attrs: map[string]string{
					"action":        "BUY",
					"market_id":     id,
					"trader":        tr.trader,
					"side":          tr.side,
					"collateral":    strconv.FormatInt(gross, 10),
					"fee":           strconv.FormatInt(q.Fee, 10),
					"shares":        strconv.FormatInt(q.OutputAmount, 10),
					"yes_price_bps": strconv.FormatInt(q.SpotAfterBps, 10),
					"yes_reserve":   strconv.FormatInt(curY, 10),
					"no_reserve":    strconv.FormatInt(curN, 10),
					"volume":        strconv.FormatInt(curVol, 10),
					"timestamp":     strconv.FormatInt(ts, 10),
				},
			}); err != nil {
				return err
			}
		}

		switch sp.postState {
		case "PROPOSED":
			height += 5
			traceRoot := "9f84c2e1b7a3d9104e22c8ab71f0e3a16d4c91b2e8f0a5c3d7b1e4a9c2f60812"
			evText := "gnoland-1 chain indexer summary (blocks 2,095,636..2,267,905): 347 new packages deployed (238 realms, 109 libraries) from 82 distinct deployers in the 7 days preceding 2026-12-15 00:00 UTC (>= 300 threshold met)."
			_ = s.SaveReceipt(AIReceipt{
				MarketID:          id,
				ModelID:           "Qwen3-0.6B-Instruct-Q8_0",
				ModelHash:         "qwen3-0.6b-q8_0:a8c4e12f9b037d61",
				ExecSpec:          "AION-DET-Q8-V1-LINUX-X86_64",
				PromptHash:        "sha256:6b21e8f9a40c3d15e7a2b94c10f8d3e6",
				Verdict:           "YES",
				YesScore:          9420,
				NoScore:           510,
				ConfidenceBps:     9420,
				InjectionDetected: 0,
				TraceRoot:         traceRoot,
				LogitsHash:        "sha256:41f0b8c9d2e7a314",
				WorkerPub:         "ed25519:a10f9c2e8b4d7160a3e5c9f1b2d8047e",
				SigHex:            "sig:8e4c19a2f7b0d531c6e8a940b1d2f3c4e5a6b7c8d9e0f1a2b3c4d5e6f708192a",
				EvidenceSource:    "https://gnoscan.io/packages?window=7d",
				EvidenceText:      evText,
				EvidenceSHA256:    "sha256:c3f8a19d4e72b6058a1c3e9f2d4b7081",
				FetchedAt:         now - 6*3600 - 15,
				ReverifyCmd:       fmt.Sprintf(`./bin/aion-judge-worker --dir models --model Qwen3-0.6B-Q8_0.gguf --once --question %q --rubric %q --evidence %q`, sp.question, sp.rubric, evText),
			})
			_ = s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_PROP_%02d", idx+1),
				PkgPath:   s.oraclePkg,
				Type:      "OutcomeProposed",
				Timestamp: now - 6*3600,
				Attrs: map[string]string{
					"market_id":          id,
					"proposer":           DemoTraderAlice,
					"outcome":            "YES",
					"bond":               strconv.FormatInt(bond, 10),
					"evidence_url":       "/api/receipts/" + id,
					"evidence_hash":      "aion:Qwen3-0.6B-Instruct-Q8_0:" + traceRoot,
					"challenge_deadline": strconv.FormatInt(now+18*3600, 10),
				},
			})

		case "DISPUTED":
			height += 5
			_ = s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_PROP_%02d", idx+1),
				PkgPath:   s.oraclePkg,
				Type:      "OutcomeProposed",
				Timestamp: now - 30*3600,
				Attrs: map[string]string{
					"market_id":          id,
					"proposer":           DemoTraderDave,
					"outcome":            "NO",
					"bond":               strconv.FormatInt(bond, 10),
					"evidence_url":       "https://www.coingecko.com/en/coins/gno-land",
					"evidence_hash":      "sha256:1122aa33bb44cc55",
					"challenge_deadline": strconv.FormatInt(now-6*3600, 10),
				},
			})
			height += 5
			_ = s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_DISP_%02d", idx+1),
				PkgPath:   s.oraclePkg,
				Type:      "OutcomeDisputed",
				Timestamp: now - 18*3600,
				Attrs: map[string]string{
					"market_id":        id,
					"challenger":       DemoTraderAlice,
					"counter_outcome":  "YES",
					"bond":             strconv.FormatInt(bond, 10),
					"counter_evidence": "https://www.coingecko.com/en/coins/gno-land (HTX $1.56M / $2.41M = 64.7%)",
					"dispute_deadline": strconv.FormatInt(now+6*86_400, 10),
				},
			})
			height += 2
			_ = s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_VOTE_%02d", idx+1),
				PkgPath:   s.oraclePkg,
				Type:      "ArbiterVoted",
				Timestamp: now - 8*3600,
				Attrs: map[string]string{
					"market_id": id,
					"arbiter":   DemoArbiterAddr2,
					"vote":      "YES",
					"note":      "Verified CoinGecko 24h snapshot: HTX carried 64.7% ($1.56M of $2.41M).",
				},
			})

		case "RESOLVED_YES":
			height += 5
			_ = s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_PROP_%02d", idx+1),
				PkgPath:   s.oraclePkg,
				Type:      "OutcomeProposed",
				Timestamp: now - 3*86_400,
				Attrs: map[string]string{
					"market_id":          id,
					"proposer":           DemoTraderCarol,
					"outcome":            "YES",
					"bond":               strconv.FormatInt(bond, 10),
					"evidence_url":       "https://www.coingecko.com/en/coins/gno-land",
					"evidence_hash":      "sha256:7d3b2194f019ce42",
					"challenge_deadline": strconv.FormatInt(now-2*86_400, 10),
				},
			})
			height += 5
			_ = s.Ingest(ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("0xDEMO_FIN_%02d", idx+1),
				PkgPath:   s.oraclePkg,
				Type:      "OutcomeResolved",
				Timestamp: now - 2*86_400 + 120,
				Attrs: map[string]string{
					"market_id":   id,
					"outcome":     "YES",
					"mode":        "UNCHALLENGED",
					"slashed":     "",
					"resolved_at": strconv.FormatInt(now-2*86_400+120, 10),
				},
			})
		}
	}
	return nil
}
