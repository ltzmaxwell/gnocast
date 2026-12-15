// Package bot implements the fail-closed GnoCast Verifiable AI Proposer Bot.
//
// Safety gates enforced BEFORE staking a single ugnot bond:
//  1. Explicit structured-source allowlist (never guesses open-ended subjective markets).
//  2. Market must be past close_time and oracle status == WAITING.
//  3. Bond amount must be <= MaxBondUgnot, and daily proposal count < MaxDailyProposals.
//  4. aion-judge-worker must report injection_detected == 0.
//  5. Verdict must be YES/NO (unless AllowInvalid) with confidence_bps >= MinConfidenceBps.
//  6. Frozen evidence snapshot + full AIReceipt are uploaded before submitting ProposeOutcome.
package bot

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os/exec"
	"strings"
	"sync"
	"time"

	"github.com/ltzmaxwell/gnocast/judge-bot/internal/evidence"
	"github.com/ltzmaxwell/gnocast/judge-bot/internal/worker"
)

type Config struct {
	IndexerURL       string
	PublicReceiptURL string // Public base URL written into on-chain evidenceURL (defaults to IndexerURL)
	WorkerURL        string
	ReceiptToken     string
	OraclePkg        string
	SubmitMode       string // "dry-run" | "demo" | "gnokey"
	ProposerAddr     string // Used in demo mode
	KeyName          string // Used in gnokey mode
	ChainID          string
	RemoteRPC        string
	GasFee           string
	GasWanted        string

	MinConfidenceBps  int64
	MaxBondUgnot      int64
	MaxDailyProposals int
	AllowInvalid      bool
	Sources           map[string]evidence.SourceConfig
	HTTPClient        *http.Client // Optional custom client (for testing / custom TLS)
}

type marketItem struct {
	ID        string `json:"id"`
	Question  string `json:"question"`
	Rubric    string `json:"rubric"`
	CloseTime int64  `json:"close_time"`
	Status    string `json:"status"`
	Oracle    struct {
		Status     string `json:"status"`
		BondAmount int64  `json:"bond_amount"`
	} `json:"oracle"`
}

type aiReceiptPayload struct {
	MarketID          string   `json:"market_id"`
	ModelID           string   `json:"model_id"`
	ModelHash         string   `json:"model_hash"`
	ExecSpec          string   `json:"exec_spec"`
	PromptHash        string   `json:"prompt_hash"`
	Verdict           string   `json:"verdict"`
	YesScore          int64    `json:"yes_score"`
	NoScore           int64    `json:"no_score"`
	ConfidenceBps     int64    `json:"confidence_bps"`
	InjectionDetected int64    `json:"injection_detected"`
	TraceRoot         string   `json:"trace_root"`
	LogitsHash        string   `json:"logits_hash"`
	WorkerPub         string   `json:"worker_pub"`
	SigHex            string   `json:"sig_hex"`
	LayerHashes       []string `json:"layer_hashes,omitempty"`
	EvidenceSource    string   `json:"evidence_source"`
	EvidenceText      string   `json:"evidence_text"`
	EvidenceSHA256    string   `json:"evidence_sha256"`
	FetchedAt         int64    `json:"fetched_at"`
	ReverifyCmd       string   `json:"reverify_cmd"`
}

// Decision records the auditable outcome of evaluating one market.
type Decision struct {
	MarketID   string
	Action     string // "PROPOSED" | "DRY_RUN" | "SKIPPED" | "REFUSED"
	Reason     string
	Verdict    string
	Confidence int64
	TraceRoot  string
}

type Bot struct {
	cfg     Config
	worker  *worker.Client
	fetcher *evidence.Fetcher
	http    *http.Client

	mu        sync.Mutex
	proposed  map[string]bool
	dayKey    string
	dailyUsed int
}

func New(cfg Config) *Bot {
	if cfg.OraclePkg == "" {
		cfg.OraclePkg = "gno.land/r/ltzmaxwell/gnocast/oracle"
	}
	if cfg.PublicReceiptURL == "" {
		cfg.PublicReceiptURL = strings.TrimRight(cfg.IndexerURL, "/")
	}
	if cfg.MinConfidenceBps <= 0 {
		cfg.MinConfidenceBps = 8_000
	}
	if cfg.MaxBondUgnot <= 0 {
		cfg.MaxBondUgnot = 100_000_000 // 100 GNOT default cap
	}
	if cfg.MaxDailyProposals <= 0 {
		cfg.MaxDailyProposals = 10
	}
	if cfg.GasFee == "" {
		cfg.GasFee = "1000000ugnot"
	}
	if cfg.GasWanted == "" {
		cfg.GasWanted = "6000000"
	}
	hc := cfg.HTTPClient
	if hc == nil {
		hc = &http.Client{Timeout: 15 * time.Second}
	}
	return &Bot{
		cfg:      cfg,
		worker:   worker.NewClientWithHTTP(cfg.WorkerURL, cfg.HTTPClient),
		fetcher:  evidence.NewFetcherWithHTTP(cfg.HTTPClient),
		http:     hc,
		proposed: make(map[string]bool),
	}
}

func (b *Bot) listOpenMarkets(ctx context.Context) ([]marketItem, error) {
	url := strings.TrimRight(b.cfg.IndexerURL, "/") + "/api/markets?status=OPEN"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	resp, err := b.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("indexer HTTP %d", resp.StatusCode)
	}
	var payload struct {
		Markets []marketItem `json:"markets"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 2*1024*1024)).Decode(&payload); err != nil {
		return nil, err
	}
	return payload.Markets, nil
}

func (b *Bot) uploadReceipt(ctx context.Context, r aiReceiptPayload) error {
	url := strings.TrimRight(b.cfg.IndexerURL, "/") + "/api/receipts/" + r.MarketID
	body, err := json.Marshal(r)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if b.cfg.ReceiptToken != "" {
		req.Header.Set("Authorization", "Bearer "+b.cfg.ReceiptToken)
	}
	resp, err := b.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("upload receipt HTTP %d: %s", resp.StatusCode, string(raw))
	}
	return nil
}

func (b *Bot) submitProposal(ctx context.Context, m marketItem, verdict, evidenceURL, evidenceHash string) error {
	switch strings.ToLower(b.cfg.SubmitMode) {
	case "dry-run", "":
		return nil
	case "demo":
		url := strings.TrimRight(b.cfg.IndexerURL, "/") + "/api/demo/propose"
		payload := map[string]string{
			"market_id":     m.ID,
			"proposer":      b.cfg.ProposerAddr,
			"outcome":       verdict,
			"evidence_url":  evidenceURL,
			"evidence_hash": evidenceHash,
		}
		raw, _ := json.Marshal(payload)
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(raw))
		if err != nil {
			return err
		}
		req.Header.Set("Content-Type", "application/json")
		resp, err := b.http.Do(req)
		if err != nil {
			return err
		}
		defer resp.Body.Close()
		if resp.StatusCode < 200 || resp.StatusCode >= 300 {
			out, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
			return fmt.Errorf("demo propose HTTP %d: %s", resp.StatusCode, string(out))
		}
		return nil
	case "gnokey":
		if b.cfg.KeyName == "" || b.cfg.ChainID == "" || b.cfg.RemoteRPC == "" {
			return fmt.Errorf("gnokey mode requires key-name, chain-id, and remote")
		}
		cmd := exec.CommandContext(
			ctx,
			"gnokey", "maketx", "call",
			"-pkgpath", b.cfg.OraclePkg,
			"-func", "ProposeOutcome",
			"-args", m.ID,
			"-args", verdict,
			"-args", evidenceURL,
			"-args", evidenceHash,
			"-send", fmt.Sprintf("%dugnot", m.Oracle.BondAmount),
			"-gas-fee", b.cfg.GasFee,
			"-gas-wanted", b.cfg.GasWanted,
			"-chainid", b.cfg.ChainID,
			"-remote", b.cfg.RemoteRPC,
			"-broadcast",
			b.cfg.KeyName,
		)
		out, err := cmd.CombinedOutput()
		if err != nil {
			return fmt.Errorf("gnokey ProposeOutcome failed: %w: %s", err, string(out))
		}
		return nil
	default:
		return fmt.Errorf("unknown submit-mode %q", b.cfg.SubmitMode)
	}
}

// Tick performs one full fail-closed scan and proposal pass.
func (b *Bot) Tick(ctx context.Context) ([]Decision, error) {
	markets, err := b.listOpenMarkets(ctx)
	if err != nil {
		return nil, err
	}

	now := time.Now().Unix()
	today := time.Now().UTC().Format("2006-01-02")

	b.mu.Lock()
	if b.dayKey != today {
		b.dayKey = today
		b.dailyUsed = 0
	}
	b.mu.Unlock()

	var decisions []Decision
	for _, m := range markets {
		if m.Oracle.Status != "WAITING" {
			continue
		}
		if now < m.CloseTime {
			continue
		}
		srcCfg, configured := b.cfg.Sources[m.ID]
		if !configured {
			decisions = append(decisions, Decision{
				MarketID: m.ID,
				Action:   "SKIPPED",
				Reason:   "no deterministic evidence source configured (manual resolution only)",
			})
			continue
		}

		b.mu.Lock()
		already := b.proposed[m.ID]
		used := b.dailyUsed
		b.mu.Unlock()
		if already {
			decisions = append(decisions, Decision{MarketID: m.ID, Action: "SKIPPED", Reason: "already proposed"})
			continue
		}
		if used >= b.cfg.MaxDailyProposals {
			decisions = append(decisions, Decision{MarketID: m.ID, Action: "REFUSED", Reason: "daily proposal budget reached"})
			continue
		}
		if m.Oracle.BondAmount > b.cfg.MaxBondUgnot {
			decisions = append(decisions, Decision{
				MarketID: m.ID,
				Action:   "REFUSED",
				Reason:   fmt.Sprintf("bond %d exceeds max-bond cap %d", m.Oracle.BondAmount, b.cfg.MaxBondUgnot),
			})
			continue
		}

		snap, err := b.fetcher.Fetch(ctx, srcCfg)
		if err != nil {
			decisions = append(decisions, Decision{MarketID: m.ID, Action: "REFUSED", Reason: "evidence fetch error: " + err.Error()})
			continue
		}

		res, err := b.worker.Run(ctx, m.ID, m.Question, m.Rubric, snap.Text, m.Oracle.BondAmount)
		if err != nil {
			decisions = append(decisions, Decision{MarketID: m.ID, Action: "REFUSED", Reason: "worker error: " + err.Error()})
			continue
		}

		// Gate 1: Prompt injection detection
		if res.InjectionDetected != 0 {
			decisions = append(decisions, Decision{
				MarketID:   m.ID,
				Action:     "REFUSED",
				Reason:     "prompt injection detected by aion-judge-worker",
				Verdict:    res.Verdict,
				Confidence: res.ConfidenceBps,
				TraceRoot:  res.TraceRoot,
			})
			continue
		}

		// Gate 2: Valid actionable verdict
		verdict := strings.ToUpper(strings.TrimSpace(res.Verdict))
		if verdict != "YES" && verdict != "NO" && (!b.cfg.AllowInvalid || verdict != "INVALID") {
			decisions = append(decisions, Decision{
				MarketID:   m.ID,
				Action:     "REFUSED",
				Reason:     fmt.Sprintf("verdict %q excluded from automatic bond staking", verdict),
				Verdict:    verdict,
				Confidence: res.ConfidenceBps,
				TraceRoot:  res.TraceRoot,
			})
			continue
		}

		// Gate 3: Confidence threshold
		if res.ConfidenceBps < b.cfg.MinConfidenceBps {
			decisions = append(decisions, Decision{
				MarketID:   m.ID,
				Action:     "REFUSED",
				Reason:     fmt.Sprintf("confidence %d bps below threshold %d bps", res.ConfidenceBps, b.cfg.MinConfidenceBps),
				Verdict:    verdict,
				Confidence: res.ConfidenceBps,
				TraceRoot:  res.TraceRoot,
			})
			continue
		}

		var layers []string
		if res.LayerHashesCSV != "" {
			for _, h := range strings.Split(res.LayerHashesCSV, ",") {
				if h = strings.TrimSpace(h); h != "" {
					layers = append(layers, h)
				}
			}
		}

		receipt := aiReceiptPayload{
			MarketID:          m.ID,
			ModelID:           res.ModelID,
			ModelHash:         res.ModelHash,
			ExecSpec:          res.ExecSpec,
			PromptHash:        res.PromptHash,
			Verdict:           verdict,
			YesScore:          res.YesScore,
			NoScore:           res.NoScore,
			ConfidenceBps:     res.ConfidenceBps,
			InjectionDetected: res.InjectionDetected,
			TraceRoot:         res.TraceRoot,
			LogitsHash:        res.LogitsHash,
			WorkerPub:         res.WorkerPub,
			SigHex:            res.SigHex,
			LayerHashes:       layers,
			EvidenceSource:    snap.SourceURL,
			EvidenceText:      snap.Text,
			EvidenceSHA256:    snap.SHA256,
			FetchedAt:         snap.FetchedAt,
			ReverifyCmd:       fmt.Sprintf(`./bin/aion-judge-worker --dir models --model Qwen3-0.6B-Q8_0.gguf --once --question %q --rubric %q --evidence %q`, m.Question, m.Rubric, snap.Text),
		}

		if strings.EqualFold(b.cfg.SubmitMode, "dry-run") || b.cfg.SubmitMode == "" {
			decisions = append(decisions, Decision{
				MarketID:   m.ID,
				Action:     "DRY_RUN",
				Reason:     "all 5 safety gates passed (dry-run)",
				Verdict:    verdict,
				Confidence: res.ConfidenceBps,
				TraceRoot:  res.TraceRoot,
			})
			continue
		}

		if err := b.uploadReceipt(ctx, receipt); err != nil {
			decisions = append(decisions, Decision{MarketID: m.ID, Action: "REFUSED", Reason: "receipt upload failed: " + err.Error()})
			continue
		}

		evidenceURL := strings.TrimRight(b.cfg.PublicReceiptURL, "/") + "/api/receipts/" + m.ID
		evidenceHash := fmt.Sprintf("aion:%s:%s", res.ModelID, res.TraceRoot)
		if err := b.submitProposal(ctx, m, verdict, evidenceURL, evidenceHash); err != nil {
			decisions = append(decisions, Decision{MarketID: m.ID, Action: "REFUSED", Reason: "proposal tx failed: " + err.Error()})
			continue
		}

		b.mu.Lock()
		b.proposed[m.ID] = true
		b.dailyUsed++
		b.mu.Unlock()

		log.Printf("[judge-bot] PROPOSED market=%s verdict=%s conf=%dbps trace=%s", m.ID, verdict, res.ConfidenceBps, res.TraceRoot)
		decisions = append(decisions, Decision{
			MarketID:   m.ID,
			Action:     "PROPOSED",
			Reason:     "receipt uploaded & ProposeOutcome submitted",
			Verdict:    verdict,
			Confidence: res.ConfidenceBps,
			TraceRoot:  res.TraceRoot,
		})
	}
	return decisions, nil
}
