package rpc

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/ltzmaxwell/gnocast/indexer/internal/store"
)

// Poller syncs GnoEvents emitted by GnoCast's markets and oracle realms from a
// Tendermint2 / gnoland-1 JSON-RPC node.
type Poller struct {
	rpcURL     string
	marketsPkg string
	oraclePkg  string
	store      *store.Store
	client     *http.Client
	pollEvery  time.Duration
}

func NewPoller(rpcURL, marketsPkg, oraclePkg string, st *store.Store) *Poller {
	return &Poller{
		rpcURL:     strings.TrimRight(rpcURL, "/"),
		marketsPkg: marketsPkg,
		oraclePkg:  oraclePkg,
		store:      st,
		client:     &http.Client{Timeout: 10 * time.Second},
		pollEvery:  2 * time.Second,
	}
}

type statusResp struct {
	Result struct {
		SyncInfo struct {
			LatestBlockHeight string `json:"latest_block_height"`
		} `json:"sync_info"`
	} `json:"result"`
}

type blockResultsResp struct {
	Result struct {
		Height  string `json:"height"`
		Results struct {
			DeliverTx []struct {
				ResponseBase struct {
					Error  any               `json:"Error"`
					Events []json.RawMessage `json:"Events"`
				} `json:"ResponseBase"`
			} `json:"deliver_tx"`
		} `json:"results"`
	} `json:"result"`
}

type rawGnoEvent struct {
	Type    string `json:"type"`
	PkgPath string `json:"pkg_path"`
	Attrs   []struct {
		Key   string `json:"key"`
		Value string `json:"value"`
	} `json:"attrs"`
}

type wrappedAminoEvent struct {
	Type  string      `json:"@type"`
	Value rawGnoEvent `json:"value"`
}

// DecodeBlockResultsEvents parses Tendermint2 /block_results JSON and extracts
// normalized ChainEvents matching marketsPkg or oraclePkg.
func DecodeBlockResultsEvents(body []byte, marketsPkg, oraclePkg string) (int64, []store.ChainEvent, error) {
	var br blockResultsResp
	if err := json.Unmarshal(body, &br); err != nil {
		return 0, nil, err
	}
	height, _ := strconv.ParseInt(br.Result.Height, 10, 64)
	var out []store.ChainEvent

	for txIdx, dtx := range br.Result.Results.DeliverTx {
		if dtx.ResponseBase.Error != nil {
			continue // skip failed txs
		}
		for _, raw := range dtx.ResponseBase.Events {
			ev, ok := parseEvent(raw)
			if !ok {
				continue
			}
			if ev.PkgPath != marketsPkg && ev.PkgPath != oraclePkg {
				continue
			}
			attrs := make(map[string]string, len(ev.Attrs))
			for _, a := range ev.Attrs {
				attrs[a.Key] = a.Value
			}
			ts, _ := strconv.ParseInt(attrs["timestamp"], 10, 64)
			out = append(out, store.ChainEvent{
				Height:    height,
				TxHash:    fmt.Sprintf("block-%d-tx-%d", height, txIdx),
				PkgPath:   ev.PkgPath,
				Type:      ev.Type,
				Timestamp: ts,
				Attrs:     attrs,
			})
		}
	}
	return height, out, nil
}

func parseEvent(raw json.RawMessage) (rawGnoEvent, bool) {
	var direct rawGnoEvent
	if err := json.Unmarshal(raw, &direct); err == nil && direct.Type != "" && direct.PkgPath != "" {
		return direct, true
	}
	var wrapped wrappedAminoEvent
	if err := json.Unmarshal(raw, &wrapped); err == nil && wrapped.Value.Type != "" && wrapped.Value.PkgPath != "" {
		return wrapped.Value, true
	}
	return rawGnoEvent{}, false
}

func (p *Poller) latestHeight(ctx context.Context) (int64, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, p.rpcURL+"/status", nil)
	if err != nil {
		return 0, err
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return 0, err
	}
	var sr statusResp
	if err := json.Unmarshal(body, &sr); err != nil {
		return 0, err
	}
	return strconv.ParseInt(sr.Result.SyncInfo.LatestBlockHeight, 10, 64)
}

func (p *Poller) syncBlock(ctx context.Context, h int64) error {
	url := fmt.Sprintf("%s/block_results?height=%d", p.rpcURL, h)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return err
	}
	_, events, err := DecodeBlockResultsEvents(body, p.marketsPkg, p.oraclePkg)
	if err != nil {
		return err
	}
	for _, ev := range events {
		if err := p.store.Ingest(ev); err != nil {
			return err
		}
	}
	p.store.SetSyncedHeight(h)
	return nil
}

// Run polls the RPC endpoint until ctx is cancelled.
func (p *Poller) Run(ctx context.Context, startHeight int64) {
	next := p.store.SyncedHeight() + 1
	if startHeight > next {
		next = startHeight
	}
	if next < 1 {
		next = 1
	}

	ticker := time.NewTicker(p.pollEvery)
	defer ticker.Stop()

	for {
		latest, err := p.latestHeight(ctx)
		if err != nil {
			log.Printf("[rpc] status error: %v", err)
		} else {
			for next <= latest {
				if err := p.syncBlock(ctx, next); err != nil {
					log.Printf("[rpc] sync height %d error: %v", next, err)
					break
				}
				next++
			}
		}

		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}
