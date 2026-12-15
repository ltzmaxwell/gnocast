package api

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/ltzmaxwell/gnocast/indexer/internal/fpmm"
	"github.com/ltzmaxwell/gnocast/indexer/internal/store"
)

type Server struct {
	store        *store.Store
	demoMode     bool
	staticDir    string
	receiptToken string
	mux          *http.ServeMux
}

func NewServer(st *store.Store, demoMode bool) *Server {
	return NewServerWithOptions(st, demoMode, "", "")
}

func NewServerWithStatic(st *store.Store, demoMode bool, staticDir string) *Server {
	return NewServerWithOptions(st, demoMode, staticDir, "")
}

func NewServerWithOptions(st *store.Store, demoMode bool, staticDir, receiptToken string) *Server {
	s := &Server{
		store:        st,
		demoMode:     demoMode,
		staticDir:    staticDir,
		receiptToken: receiptToken,
		mux:          http.NewServeMux(),
	}
	s.routes()
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Access-Control-Allow-Origin", "*")
	w.Header().Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
	w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
	if r.Method == http.MethodOptions {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	s.mux.ServeHTTP(w, r)
}

func (s *Server) routes() {
	s.mux.HandleFunc("GET /api/health", s.handleHealth)
	s.mux.HandleFunc("GET /api/markets", s.handleListMarkets)
	s.mux.HandleFunc("GET /api/markets/{id}", s.handleGetMarket)
	s.mux.HandleFunc("GET /api/markets/{id}/candles", s.handleGetCandles)
	s.mux.HandleFunc("GET /api/markets/{id}/trades", s.handleGetTrades)
	s.mux.HandleFunc("GET /api/users/{addr}/portfolio", s.handlePortfolio)
	s.mux.HandleFunc("GET /api/leaderboard", s.handleLeaderboard)
	s.mux.HandleFunc("GET /api/quote", s.handleQuote)
	s.mux.HandleFunc("GET /api/stream", s.handleStream)
	s.mux.HandleFunc("GET /api/receipts/{id}", s.handleGetReceipt)
	s.mux.HandleFunc("POST /api/receipts/{id}", s.handleSaveReceipt)

	if s.demoMode {
		s.mux.HandleFunc("POST /api/demo/trade", s.handleDemoTrade)
		s.mux.HandleFunc("POST /api/demo/create", s.handleDemoCreate)
		s.mux.HandleFunc("POST /api/demo/propose", s.handleDemoPropose)
		s.mux.HandleFunc("POST /api/demo/dispute", s.handleDemoDispute)
		s.mux.HandleFunc("POST /api/demo/redeem", s.handleDemoRedeem)
	}

	if s.staticDir != "" {
		fs := http.FileServer(http.Dir(s.staticDir))
		s.mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
			if strings.HasPrefix(r.URL.Path, "/api/") {
				writeErr(w, http.StatusNotFound, "not found")
				return
			}
			clean := filepath.Clean(strings.TrimPrefix(r.URL.Path, "/"))
			target := filepath.Join(s.staticDir, clean)
			if st, err := os.Stat(target); err == nil && !st.IsDir() {
				fs.ServeHTTP(w, r)
				return
			}
			http.ServeFile(w, r, filepath.Join(s.staticDir, "index.html"))
		})
	}
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.store.Health())
}

func (s *Server) handleListMarkets(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	list := s.store.ListMarkets(q.Get("category"), q.Get("status"), q.Get("q"), q.Get("sort"))
	writeJSON(w, http.StatusOK, map[string]any{"markets": list, "count": len(list)})
}

func (s *Server) handleGetMarket(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	m, ok := s.store.GetMarket(id)
	if !ok {
		writeErr(w, http.StatusNotFound, "market not found")
		return
	}
	writeJSON(w, http.StatusOK, m)
}

func (s *Server) handleGetCandles(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	tf := r.URL.Query().Get("tf")
	pts, ok := s.store.GetCandles(id, tf)
	if !ok {
		writeErr(w, http.StatusNotFound, "market not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"market_id": id, "tf": tf, "points": pts})
}

func (s *Server) handleGetTrades(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	trs, ok := s.store.GetTrades(id, limit)
	if !ok {
		writeErr(w, http.StatusNotFound, "market not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"market_id": id, "trades": trs})
}

func (s *Server) handlePortfolio(w http.ResponseWriter, r *http.Request) {
	addr := r.PathValue("addr")
	writeJSON(w, http.StatusOK, s.store.GetPortfolio(addr))
}

func (s *Server) handleLeaderboard(w http.ResponseWriter, r *http.Request) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	writeJSON(w, http.StatusOK, map[string]any{"entries": s.store.Leaderboard(limit)})
}

func (s *Server) handleQuote(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	amt, err := strconv.ParseInt(q.Get("amount"), 10, 64)
	if err != nil || amt <= 0 {
		writeErr(w, http.StatusBadRequest, "invalid positive integer amount (ugnot)")
		return
	}
	res, err := s.store.Quote(q.Get("market_id"), q.Get("action"), q.Get("side"), amt)
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) handleGetReceipt(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	rcpt, ok := s.store.GetReceipt(id)
	if !ok {
		writeErr(w, http.StatusNotFound, "receipt not found")
		return
	}
	writeJSON(w, http.StatusOK, rcpt)
}

func (s *Server) handleSaveReceipt(w http.ResponseWriter, r *http.Request) {
	if s.receiptToken != "" {
		want := "Bearer " + s.receiptToken
		if r.Header.Get("Authorization") != want {
			writeErr(w, http.StatusUnauthorized, "unauthorized receipt upload")
			return
		}
	}
	r.Body = http.MaxBytesReader(w, r.Body, 128*1024)
	var rcpt store.AIReceipt
	if err := json.NewDecoder(r.Body).Decode(&rcpt); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid receipt JSON")
		return
	}
	rcpt.MarketID = r.PathValue("id")
	if err := s.store.SaveReceipt(rcpt); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, rcpt)
}

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "streaming unsupported")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	ch := s.store.Subscribe()
	defer s.store.Unsubscribe(ch)

	_, _ = fmt.Fprintf(w, "event: connected\ndata: {\"ok\":true}\n\n")
	flusher.Flush()

	ping := time.NewTicker(20 * time.Second)
	defer ping.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-ping.C:
			_, _ = fmt.Fprintf(w, ": ping\n\n")
			flusher.Flush()
		case ev, open := <-ch:
			if !open {
				return
			}
			b, err := json.Marshal(ev)
			if err != nil {
				continue
			}
			_, _ = fmt.Fprintf(w, "event: %s\ndata: %s\n\n", ev.Kind, b)
			flusher.Flush()
		}
	}
}

// --- Interactive Demo Mode Endpoints (matches on-chain 128-bit FPMM exactly) ---

func (s *Server) handleDemoTrade(w http.ResponseWriter, r *http.Request) {
	var req struct {
		MarketID string `json:"market_id"`
		Trader   string `json:"trader"`
		Action   string `json:"action"` // BUY | SELL
		Side     string `json:"side"`   // YES | NO
		Amount   int64  `json:"amount"` // ugnot for BUY, shares for SELL
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.Trader == "" {
		req.Trader = store.DemoUserAddr
	}
	req.Action = strings.ToUpper(req.Action)
	req.Side = strings.ToUpper(req.Side)

	m, ok := s.store.GetMarket(req.MarketID)
	if !ok {
		writeErr(w, http.StatusNotFound, "market not found")
		return
	}
	if m.Status != "OPEN" {
		writeErr(w, http.StatusBadRequest, "market already resolved")
		return
	}

	if req.Action == "SELL" {
		pf := s.store.GetPortfolio(req.Trader)
		var held int64
		for _, p := range pf.Positions {
			if p.MarketID == req.MarketID {
				if req.Side == "YES" {
					held = p.YesShares
				} else {
					held = p.NoShares
				}
			}
		}
		if held < req.Amount {
			writeErr(w, http.StatusBadRequest, "insufficient outcome shares")
			return
		}
	}

	q, err := s.store.Quote(req.MarketID, req.Action, req.Side, req.Amount)
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}

	now := time.Now().Unix()
	h := s.store.SyncedHeight() + 1
	var colAttr, sharesAttr int64
	if req.Action == "BUY" {
		colAttr = q.InputAmount
		sharesAttr = q.OutputAmount
	} else {
		colAttr = q.OutputAmount
		sharesAttr = q.InputAmount
	}

	ev := store.ChainEvent{
		Height:    h,
		TxHash:    fmt.Sprintf("0xDEMO_%d", now),
		PkgPath:   s.store.Health().MarketsPkg,
		Type:      "Trade",
		Timestamp: now,
		Attrs: map[string]string{
			"action":        req.Action,
			"market_id":     req.MarketID,
			"trader":        req.Trader,
			"side":          req.Side,
			"collateral":    strconv.FormatInt(colAttr, 10),
			"fee":           strconv.FormatInt(q.Fee, 10),
			"shares":        strconv.FormatInt(sharesAttr, 10),
			"yes_price_bps": strconv.FormatInt(q.SpotAfterBps, 10),
			"yes_reserve":   strconv.FormatInt(q.NewYesReserve, 10),
			"no_reserve":    strconv.FormatInt(q.NewNoReserve, 10),
			"volume":        strconv.FormatInt(m.TotalVolume+q.InputAmount, 10),
			"timestamp":     strconv.FormatInt(now, 10),
		},
	}
	if req.Action == "SELL" {
		ev.Attrs["volume"] = strconv.FormatInt(m.TotalVolume+q.NetCollateral, 10)
	}
	if err := s.store.Ingest(ev); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	updated, _ := s.store.GetMarket(req.MarketID)
	writeJSON(w, http.StatusOK, map[string]any{"quote": q, "market": updated, "tx_hash": ev.TxHash})
}

func (s *Server) handleDemoCreate(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Creator         string `json:"creator"`
		Question        string `json:"question"`
		Rubric          string `json:"rubric"`
		Category        string `json:"category"`
		CloseTime       int64  `json:"close_time"`
		Seed            int64  `json:"seed"`
		InitYesBps      int64  `json:"init_yes_bps"`
		FeeBps          int64  `json:"fee_bps"`
		BondAmount      int64  `json:"bond_amount"`
		ChallengeWindow int64  `json:"challenge_window"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if strings.TrimSpace(req.Question) == "" || strings.TrimSpace(req.Rubric) == "" {
		writeErr(w, http.StatusBadRequest, "question and rubric are required")
		return
	}
	if req.Creator == "" {
		req.Creator = store.DemoUserAddr
	}
	if req.Category == "" {
		req.Category = "General"
	}
	if req.Seed < fpmm.MinInitialLiquidity {
		req.Seed = 50_000_000
	}
	if req.InitYesBps < 500 || req.InitYesBps > 9500 {
		req.InitYesBps = 5000
	}
	if req.FeeBps <= 0 || req.FeeBps > fpmm.MaxFeeBps {
		req.FeeBps = fpmm.DefaultFeeBps
	}
	if req.BondAmount < 1_000_000 {
		req.BondAmount = 50_000_000
	}
	if req.ChallengeWindow < 60 {
		req.ChallengeWindow = 86_400
	}
	now := time.Now().Unix()
	if req.CloseTime <= now+60 {
		req.CloseTime = now + 14*86_400
	}

	id := s.store.NextDemoMarketID()
	yRes, nRes, _, _ := fpmm.InitReserves(req.Seed, req.InitYesBps)
	h := s.store.SyncedHeight() + 1
	ev := store.ChainEvent{
		Height:    h,
		TxHash:    fmt.Sprintf("0xDEMO_CREATE_%s", id),
		PkgPath:   s.store.Health().MarketsPkg,
		Type:      "MarketCreated",
		Timestamp: now,
		Attrs: map[string]string{
			"market_id":        id,
			"creator":          req.Creator,
			"category":         req.Category,
			"question":         strings.TrimSpace(req.Question),
			"rubric":           strings.TrimSpace(req.Rubric),
			"close_time":       strconv.FormatInt(req.CloseTime, 10),
			"seed":             strconv.FormatInt(req.Seed, 10),
			"fee_bps":          strconv.FormatInt(req.FeeBps, 10),
			"bond_amount":      strconv.FormatInt(req.BondAmount, 10),
			"challenge_window": strconv.FormatInt(req.ChallengeWindow, 10),
			"yes_price_bps":    strconv.FormatInt(fpmm.YesPriceBps(yRes, nRes), 10),
			"yes_reserve":      strconv.FormatInt(yRes, 10),
			"no_reserve":       strconv.FormatInt(nRes, 10),
			"timestamp":        strconv.FormatInt(now, 10),
		},
	}
	if err := s.store.Ingest(ev); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	m, _ := s.store.GetMarket(id)
	writeJSON(w, http.StatusCreated, map[string]any{"market": m, "tx_hash": ev.TxHash})
}

func (s *Server) handleDemoPropose(w http.ResponseWriter, r *http.Request) {
	var req struct {
		MarketID     string `json:"market_id"`
		Proposer     string `json:"proposer"`
		Outcome      string `json:"outcome"`
		EvidenceURL  string `json:"evidence_url"`
		EvidenceHash string `json:"evidence_hash"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	m, ok := s.store.GetMarket(req.MarketID)
	if !ok {
		writeErr(w, http.StatusNotFound, "market not found")
		return
	}
	if req.Proposer == "" {
		req.Proposer = store.DemoUserAddr
	}
	now := time.Now().Unix()
	ev := store.ChainEvent{
		Height:    s.store.SyncedHeight() + 1,
		TxHash:    fmt.Sprintf("0xDEMO_PROP_%d", now),
		PkgPath:   s.store.Health().OraclePkg,
		Type:      "OutcomeProposed",
		Timestamp: now,
		Attrs: map[string]string{
			"market_id":          req.MarketID,
			"proposer":           req.Proposer,
			"outcome":            strings.ToUpper(req.Outcome),
			"bond":               strconv.FormatInt(m.Oracle.BondAmount, 10),
			"evidence_url":       req.EvidenceURL,
			"evidence_hash":      req.EvidenceHash,
			"challenge_deadline": strconv.FormatInt(now+m.Oracle.ChallengeWindow, 10),
		},
	}
	if err := s.store.Ingest(ev); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	updated, _ := s.store.GetMarket(req.MarketID)
	writeJSON(w, http.StatusOK, map[string]any{"market": updated, "tx_hash": ev.TxHash})
}

func (s *Server) handleDemoDispute(w http.ResponseWriter, r *http.Request) {
	var req struct {
		MarketID        string `json:"market_id"`
		Challenger      string `json:"challenger"`
		CounterOutcome  string `json:"counter_outcome"`
		CounterEvidence string `json:"counter_evidence"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	m, ok := s.store.GetMarket(req.MarketID)
	if !ok {
		writeErr(w, http.StatusNotFound, "market not found")
		return
	}
	if req.Challenger == "" {
		req.Challenger = store.DemoUserAddr
	}
	now := time.Now().Unix()
	ev := store.ChainEvent{
		Height:    s.store.SyncedHeight() + 1,
		TxHash:    fmt.Sprintf("0xDEMO_DISP_%d", now),
		PkgPath:   s.store.Health().OraclePkg,
		Type:      "OutcomeDisputed",
		Timestamp: now,
		Attrs: map[string]string{
			"market_id":        req.MarketID,
			"challenger":       req.Challenger,
			"counter_outcome":  strings.ToUpper(req.CounterOutcome),
			"bond":             strconv.FormatInt(m.Oracle.BondAmount, 10),
			"counter_evidence": req.CounterEvidence,
			"dispute_deadline": strconv.FormatInt(now+7*86_400, 10),
		},
	}
	if err := s.store.Ingest(ev); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	updated, _ := s.store.GetMarket(req.MarketID)
	writeJSON(w, http.StatusOK, map[string]any{"market": updated, "tx_hash": ev.TxHash})
}

func (s *Server) handleDemoRedeem(w http.ResponseWriter, r *http.Request) {
	var req struct {
		MarketID string `json:"market_id"`
		User     string `json:"user"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.User == "" {
		req.User = store.DemoUserAddr
	}
	pf := s.store.GetPortfolio(req.User)
	var pos *store.UserPosition
	for i := range pf.Positions {
		if pf.Positions[i].MarketID == req.MarketID {
			pos = &pf.Positions[i]
			break
		}
	}
	if pos == nil || pos.Claimable <= 0 {
		writeErr(w, http.StatusBadRequest, "nothing claimable for this user/market")
		return
	}
	now := time.Now().Unix()
	ev := store.ChainEvent{
		Height:    s.store.SyncedHeight() + 1,
		TxHash:    fmt.Sprintf("0xDEMO_REDEEM_%d", now),
		PkgPath:   s.store.Health().MarketsPkg,
		Type:      "Redeemed",
		Timestamp: now,
		Attrs: map[string]string{
			"market_id":  req.MarketID,
			"user":       req.User,
			"outcome":    pos.FinalOutcome,
			"yes_burned": strconv.FormatInt(pos.YesShares, 10),
			"no_burned":  strconv.FormatInt(pos.NoShares, 10),
			"payout":     strconv.FormatInt(pos.Claimable, 10),
		},
	}
	if err := s.store.Ingest(ev); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"payout": pos.Claimable, "tx_hash": ev.TxHash})
}
