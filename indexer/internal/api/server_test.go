package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/ltzmaxwell/gnocast/indexer/internal/store"
)

func TestAPIEndToEnd(t *testing.T) {
	st, err := store.New(t.TempDir(), "demo", "gnoland-1", "gno.land/r/ltzmaxwell/gnocast/markets", "gno.land/r/ltzmaxwell/gnocast/oracle")
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SeedDemo(); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(st, true)

	// 1. Health
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/api/health", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("health status %d", rec.Code)
	}

	// 2. Quote BUY
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/api/quote?market_id=mkt-000001&action=BUY&side=YES&amount=10000000", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("quote status %d: %s", rec.Code, rec.Body.String())
	}

	// 3. Demo Buy + Sell round-trip
	buyBody := []byte(`{"market_id":"mkt-000001","trader":"g1tester0000000000000000000000000000001","action":"BUY","side":"YES","amount":20000000}`)
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("POST", "/api/demo/trade", bytes.NewReader(buyBody)))
	if rec.Code != http.StatusOK {
		t.Fatalf("demo buy failed (%d): %s", rec.Code, rec.Body.String())
	}
	var buyResp struct {
		Quote struct {
			OutputAmount int64 `json:"output_amount"`
		} `json:"quote"`
		Market store.MarketView `json:"market"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &buyResp)
	if !buyResp.Market.SolvencyOK || buyResp.Quote.OutputAmount <= 0 {
		t.Fatalf("unexpected buy result: %+v", buyResp)
	}

	// 4. Portfolio reflects new position
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/api/users/g1tester0000000000000000000000000000001/portfolio", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("portfolio status %d", rec.Code)
	}
	var pf store.PortfolioResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &pf)
	if len(pf.Positions) != 1 || pf.Positions[0].YesShares != buyResp.Quote.OutputAmount {
		t.Fatalf("unexpected portfolio: %+v", pf)
	}

	// 5. Redeem resolved market mkt-000009 for DemoUserAddr
	redeemBody := []byte(`{"market_id":"mkt-000009","user":"` + store.DemoUserAddr + `"}`)
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("POST", "/api/demo/redeem", bytes.NewReader(redeemBody)))
	if rec.Code != http.StatusOK {
		t.Fatalf("redeem failed (%d): %s", rec.Code, rec.Body.String())
	}

	// 6. Demo Create Market + Sell Early + Static SPA Serving
	createBody := []byte(`{"question":"Will GnoCast hit 1,000 traders?","rubric":"On-chain unique trader count","category":"Gno Ecosystem","seed":50000000,"init_yes_bps":6000}`)
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("POST", "/api/demo/create", bytes.NewReader(createBody)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("demo create failed (%d): %s", rec.Code, rec.Body.String())
	}

	// Sell half of tester's YES shares on mkt-000001
	sellAmt := buyResp.Quote.OutputAmount / 2
	sellBody, _ := json.Marshal(map[string]any{
		"market_id": "mkt-000001",
		"trader":    "g1tester0000000000000000000000000000001",
		"action":    "SELL",
		"side":      "YES",
		"amount":    sellAmt,
	})
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("POST", "/api/demo/trade", bytes.NewReader(sellBody)))
	if rec.Code != http.StatusOK {
		t.Fatalf("demo sell failed (%d): %s", rec.Code, rec.Body.String())
	}

	// Static SPA serving (when web/dist is built)
	staticSrv := NewServerWithStatic(st, true, "../../../web/dist")
	rec = httptest.NewRecorder()
	staticSrv.ServeHTTP(rec, httptest.NewRequest("GET", "/", nil))
	if rec.Code == http.StatusOK && !bytes.Contains(rec.Body.Bytes(), []byte("GnoCast")) {
		t.Fatalf("expected GnoCast HTML from static dist")
	}
}
