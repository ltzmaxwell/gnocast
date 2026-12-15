package bot

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/ltzmaxwell/gnocast/judge-bot/internal/evidence"
	"github.com/ltzmaxwell/gnocast/judge-bot/internal/worker"
)

type routeTransport struct {
	hosts map[string]http.Handler
}

func (rt routeTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	h, ok := rt.hosts[req.URL.Host]
	if !ok {
		rec := httptest.NewRecorder()
		rec.WriteHeader(http.StatusBadGateway)
		return rec.Result(), nil
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Result(), nil
}

func TestBotFailClosedSafetyGatesAndHappyPath(t *testing.T) {
	now := time.Now().Unix()

	evHandler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"tag_name": "v1.9.0",
			"name":     "Gno v1.9.0 — Checked Overflow Panics by Default",
		})
	})

	workerHandler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = r.ParseForm()
		id := r.FormValue("market_id")
		res := worker.RunResult{
			MarketID:       id,
			ModelID:        "Qwen3-0.6B-Instruct-Q8_0",
			ModelHash:      "qwen3-hash-001",
			ExecSpec:       "AION-DET-Q8-V1-LINUX-X86_64",
			PromptHash:     "sha256:prompt1",
			YesScore:       9500,
			NoScore:        450,
			ConfidenceBps:  9500,
			Verdict:        "YES",
			TraceRoot:      "abc123trace",
			LogitsHash:     "sha256:logits1",
			WorkerPub:      "ed25519:pub1",
			SigHex:         "sig:1122",
			LayerHashesCSV: "h0,h1,h2",
		}
		switch id {
		case "mkt-inject":
			res.InjectionDetected = 1
		case "mkt-lowconf":
			res.ConfidenceBps = 6200
		}
		_ = json.NewEncoder(w).Encode(res)
	})

	var uploadedReceipts []string
	var proposedMarkets []string
	var lastEvidenceHash string

	idxHandler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == "GET" && strings.HasPrefix(r.URL.Path, "/api/markets"):
			_ = json.NewEncoder(w).Encode(map[string]any{
				"markets": []map[string]any{
					{"id": "mkt-good", "question": "Did v1.9 ship?", "rubric": "Tag v1.9.0", "close_time": now - 60, "status": "OPEN", "oracle": map[string]any{"status": "WAITING", "bond_amount": 50_000_000}},
					{"id": "mkt-inject", "question": "Poisoned?", "rubric": "Rubric", "close_time": now - 60, "status": "OPEN", "oracle": map[string]any{"status": "WAITING", "bond_amount": 50_000_000}},
					{"id": "mkt-lowconf", "question": "Uncertain?", "rubric": "Rubric", "close_time": now - 60, "status": "OPEN", "oracle": map[string]any{"status": "WAITING", "bond_amount": 50_000_000}},
					{"id": "mkt-bigbond", "question": "Too expensive?", "rubric": "Rubric", "close_time": now - 60, "status": "OPEN", "oracle": map[string]any{"status": "WAITING", "bond_amount": 500_000_000}},
					{"id": "mkt-unconfigured", "question": "Subjective?", "rubric": "Rubric", "close_time": now - 60, "status": "OPEN", "oracle": map[string]any{"status": "WAITING", "bond_amount": 50_000_000}},
				},
			})
		case r.Method == "POST" && strings.HasPrefix(r.URL.Path, "/api/receipts/"):
			if r.Header.Get("Authorization") != "Bearer tok-123" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			uploadedReceipts = append(uploadedReceipts, strings.TrimPrefix(r.URL.Path, "/api/receipts/"))
			w.WriteHeader(http.StatusCreated)
		case r.Method == "POST" && r.URL.Path == "/api/demo/propose":
			var body map[string]string
			_ = json.NewDecoder(r.Body).Decode(&body)
			proposedMarkets = append(proposedMarkets, body["market_id"])
			lastEvidenceHash = body["evidence_hash"]
			w.WriteHeader(http.StatusOK)
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	})

	hc := &http.Client{
		Transport: routeTransport{
			hosts: map[string]http.Handler{
				"evidence.local": evHandler,
				"worker.local":   workerHandler,
				"indexer.local":  idxHandler,
			},
		},
	}

	src := evidence.SourceConfig{Kind: "http_json", URL: "http://evidence.local/release", JSONFields: []string{"tag_name", "name"}}
	b := New(Config{
		IndexerURL:       "http://indexer.local",
		WorkerURL:        "http://worker.local",
		ReceiptToken:     "tok-123",
		SubmitMode:       "demo",
		ProposerAddr:     "g1aionbot000000000000000000000000000001",
		MinConfidenceBps: 8_000,
		MaxBondUgnot:     100_000_000,
		HTTPClient:       hc,
		Sources: map[string]evidence.SourceConfig{
			"mkt-good":    src,
			"mkt-inject":  src,
			"mkt-lowconf": src,
			"mkt-bigbond": src,
		},
	})

	decs, err := b.Tick(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	byID := map[string]Decision{}
	for _, d := range decs {
		byID[d.MarketID] = d
	}

	if byID["mkt-good"].Action != "PROPOSED" {
		t.Fatalf("expected mkt-good PROPOSED, got %+v", byID["mkt-good"])
	}
	if byID["mkt-inject"].Action != "REFUSED" || !strings.Contains(byID["mkt-inject"].Reason, "injection") {
		t.Fatalf("expected mkt-inject REFUSED for injection, got %+v", byID["mkt-inject"])
	}
	if byID["mkt-lowconf"].Action != "REFUSED" || !strings.Contains(byID["mkt-lowconf"].Reason, "confidence") {
		t.Fatalf("expected mkt-lowconf REFUSED for confidence, got %+v", byID["mkt-lowconf"])
	}
	if byID["mkt-bigbond"].Action != "REFUSED" || !strings.Contains(byID["mkt-bigbond"].Reason, "max-bond") {
		t.Fatalf("expected mkt-bigbond REFUSED for bond cap, got %+v", byID["mkt-bigbond"])
	}
	if byID["mkt-unconfigured"].Action != "SKIPPED" {
		t.Fatalf("expected mkt-unconfigured SKIPPED, got %+v", byID["mkt-unconfigured"])
	}
	if len(uploadedReceipts) != 1 || uploadedReceipts[0] != "mkt-good" {
		t.Fatalf("unexpected uploaded receipts: %v", uploadedReceipts)
	}
	if len(proposedMarkets) != 1 || proposedMarkets[0] != "mkt-good" {
		t.Fatalf("unexpected proposed markets: %v", proposedMarkets)
	}
	if lastEvidenceHash != "aion:Qwen3-0.6B-Instruct-Q8_0:abc123trace" {
		t.Fatalf("unexpected on-chain evidence_hash: %q", lastEvidenceHash)
	}

	// Second tick must be idempotent (must NOT re-propose mkt-good!)
	decs2, err := b.Tick(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	for _, d := range decs2 {
		if d.MarketID == "mkt-good" && d.Action != "SKIPPED" {
			t.Fatalf("idempotency failed on second tick: %+v", d)
		}
	}
	if len(proposedMarkets) != 1 {
		t.Fatalf("duplicate proposal submitted! count=%d", len(proposedMarkets))
	}
}
