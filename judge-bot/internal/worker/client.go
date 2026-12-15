// Package worker talks directly to ltzmaxwell/aion's deterministic
// aion-judge-worker HTTP service (POST /ai/judge/run, GET /health).
package worker

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// RunResult matches llm.judge_result_to_json in ltzmaxwell/aion/packages/llm/judge.ao 1:1.
type RunResult struct {
	MarketID          string `json:"market_id"`
	ModelID           string `json:"model_id"`
	ModelHash         string `json:"model_hash"`
	ExecSpec          string `json:"exec_spec"`
	PromptHash        string `json:"prompt_hash"`
	EvidenceTag       string `json:"evidence_tag"`
	InjectionDetected int64  `json:"injection_detected"`
	YesScore          int64  `json:"yes_score"`
	NoScore           int64  `json:"no_score"`
	ConfidenceBps     int64  `json:"confidence_bps"`
	Verdict           string `json:"verdict"`
	OutToken          int64  `json:"out_token"`
	TraceRoot         string `json:"trace_root"`
	LogitsHash        string `json:"logits_hash"`
	WorkerPub         string `json:"worker_pub"`
	SigHex            string `json:"sig_hex"`
	LayerHashesCSV    string `json:"layer_hashes"`
}

type Health struct {
	OK        bool   `json:"ok"`
	ModelID   string `json:"model_id"`
	NLayers   int64  `json:"n_layers"`
	ExecSpec  string `json:"exec_spec"`
	ModelHash string `json:"model_hash"`
}

type Client struct {
	baseURL string
	http    *http.Client
}

func NewClient(baseURL string) *Client {
	return NewClientWithHTTP(baseURL, &http.Client{Timeout: 60 * time.Second})
}

func NewClientWithHTTP(baseURL string, hc *http.Client) *Client {
	if hc == nil {
		hc = &http.Client{Timeout: 60 * time.Second}
	}
	return &Client{
		baseURL: strings.TrimRight(baseURL, "/"),
		http:    hc,
	}
}

func (c *Client) Health(ctx context.Context) (Health, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/health", nil)
	if err != nil {
		return Health{}, err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return Health{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return Health{}, fmt.Errorf("worker health HTTP %d", resp.StatusCode)
	}
	var h Health
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64*1024)).Decode(&h); err != nil {
		return Health{}, err
	}
	return h, nil
}

// Run invokes POST /ai/judge/run with URL-encoded form parameters matching
// apps/judge-worker/main.ao (`query_get_jw`).
func (c *Client) Run(ctx context.Context, marketID, question, rubric, evidence string, bond int64) (RunResult, error) {
	form := url.Values{}
	form.Set("market_id", marketID)
	form.Set("question", question)
	form.Set("rubric", rubric)
	form.Set("evidence", evidence)
	form.Set("bond", fmt.Sprintf("%d", bond))
	form.Set("cheat", "0")

	req, err := http.NewRequestWithContext(
		ctx,
		http.MethodPost,
		c.baseURL+"/ai/judge/run",
		strings.NewReader(form.Encode()),
	)
	if err != nil {
		return RunResult{}, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")

	resp, err := c.http.Do(req)
	if err != nil {
		return RunResult{}, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 512*1024))
	if err != nil {
		return RunResult{}, err
	}
	if resp.StatusCode != http.StatusOK {
		return RunResult{}, fmt.Errorf("worker /ai/judge/run HTTP %d: %s", resp.StatusCode, string(body))
	}

	var res RunResult
	if err := json.Unmarshal(body, &res); err != nil {
		return RunResult{}, fmt.Errorf("decode worker result: %w", err)
	}
	if res.Verdict == "" || res.TraceRoot == "" {
		return RunResult{}, fmt.Errorf("worker returned incomplete result (verdict=%q trace_root=%q)", res.Verdict, res.TraceRoot)
	}
	return res, nil
}
