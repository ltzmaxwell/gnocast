// Package evidence fetches bounded, frozen evidence snapshots with canonical
// SHA-256 hashes so any verifier can reproduce the exact aion-judge-worker trace_root.
package evidence

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

const maxSnapshotBytes = 32 * 1024 // 32 KiB cap to protect context window & RAM

// SourceConfig configures a deterministic evidence source for a specific marketID.
type SourceConfig struct {
	Kind       string   `json:"kind"`        // "http_json" | "http_text" | "inline"
	URL        string   `json:"url"`         // Source URL for http_json / http_text
	JSONFields []string `json:"json_fields"` // Optional top-level keys to extract from http_json
	InlineText string   `json:"inline_text"` // Curated static text for inline mode
	Note       string   `json:"note"`        // Human-readable source label
}

type Snapshot struct {
	SourceURL string
	Text      string
	SHA256    string
	FetchedAt int64
}

type Fetcher struct {
	http *http.Client
}

func NewFetcher() *Fetcher {
	return NewFetcherWithHTTP(&http.Client{Timeout: 15 * time.Second})
}

func NewFetcherWithHTTP(hc *http.Client) *Fetcher {
	if hc == nil {
		hc = &http.Client{Timeout: 15 * time.Second}
	}
	return &Fetcher{http: hc}
}

func LoadSourcesFile(path string) (map[string]SourceConfig, error) {
	if path == "" {
		return map[string]SourceConfig{}, nil
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var out map[string]SourceConfig
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil, err
	}
	return out, nil
}

func (f *Fetcher) Fetch(ctx context.Context, cfg SourceConfig) (Snapshot, error) {
	now := time.Now().Unix()
	var text string
	srcURL := cfg.URL

	switch strings.ToLower(strings.TrimSpace(cfg.Kind)) {
	case "inline":
		text = strings.TrimSpace(cfg.InlineText)
		if srcURL == "" {
			srcURL = "inline:operator-snapshot"
		}
	case "http_text", "http_json":
		if srcURL == "" {
			return Snapshot{}, fmt.Errorf("evidence source requires url")
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, srcURL, nil)
		if err != nil {
			return Snapshot{}, err
		}
		req.Header.Set("User-Agent", "GnoCast-JudgeBot/1.0")
		resp, err := f.http.Do(req)
		if err != nil {
			return Snapshot{}, err
		}
		defer resp.Body.Close()
		if resp.StatusCode < 200 || resp.StatusCode >= 300 {
			return Snapshot{}, fmt.Errorf("evidence HTTP %d from %s", resp.StatusCode, srcURL)
		}
		raw, err := io.ReadAll(io.LimitReader(resp.Body, maxSnapshotBytes))
		if err != nil {
			return Snapshot{}, err
		}
		if strings.EqualFold(cfg.Kind, "http_json") && len(cfg.JSONFields) > 0 {
			var obj map[string]any
			if err := json.Unmarshal(raw, &obj); err != nil {
				return Snapshot{}, fmt.Errorf("parse evidence JSON: %w", err)
			}
			var parts []string
			for _, k := range cfg.JSONFields {
				if v, ok := obj[k]; ok {
					b, _ := json.Marshal(v)
					parts = append(parts, fmt.Sprintf("%s=%s", k, string(b)))
				}
			}
			text = strings.Join(parts, "; ")
		} else {
			text = strings.TrimSpace(string(raw))
		}
	default:
		return Snapshot{}, fmt.Errorf("unsupported evidence kind %q", cfg.Kind)
	}

	if text == "" {
		return Snapshot{}, fmt.Errorf("fetched evidence snapshot is empty")
	}
	if len(text) > 4096 {
		text = text[:4096]
	}

	sum := sha256.Sum256([]byte(text))
	return Snapshot{
		SourceURL: srcURL,
		Text:      text,
		SHA256:    "sha256:" + hex.EncodeToString(sum[:]),
		FetchedAt: now,
	}, nil
}
