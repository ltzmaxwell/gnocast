package store

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/ltzmaxwell/gnocast/indexer/internal/fpmm"
)

type marketRecord struct {
	view      MarketView
	history   []PricePoint
	trades    []TradeRecord
	positions map[string]*UserPosition
}

// Store maintains live indexed state backed by an atomic append-only JSONL WAL.
type Store struct {
	mu           sync.RWMutex
	dataDir      string
	walPath      string
	mode         string
	chainID      string
	marketsPkg   string
	oraclePkg    string
	syncedHeight int64
	demoSeq      int64

	markets    map[string]*marketRecord
	marketIDs  []string
	receipts   map[string]AIReceipt
	allTrades  []TradeRecord
	traderVol  map[string]int64
	traderCnt  map[string]int64
	traderMkts map[string]map[string]bool

	subsMu sync.Mutex
	subs   map[chan StreamEvent]struct{}
}

func New(dataDir, mode, chainID, marketsPkg, oraclePkg string) (*Store, error) {
	s := &Store{
		dataDir:    dataDir,
		mode:       mode,
		chainID:    chainID,
		marketsPkg: marketsPkg,
		oraclePkg:  oraclePkg,
		markets:    make(map[string]*marketRecord),
		receipts:   make(map[string]AIReceipt),
		traderVol:  make(map[string]int64),
		traderCnt:  make(map[string]int64),
		traderMkts: make(map[string]map[string]bool),
		subs:       make(map[chan StreamEvent]struct{}),
	}
	if dataDir != "" {
		if err := os.MkdirAll(dataDir, 0o755); err != nil {
			return nil, err
		}
		s.walPath = filepath.Join(dataDir, "events.jsonl")
		if err := s.replayWAL(); err != nil {
			return nil, err
		}
		if err := s.loadReceipts(); err != nil {
			return nil, err
		}
	}
	return s, nil
}

func (s *Store) replayWAL() error {
	f, err := os.Open(s.walPath)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" {
			continue
		}
		var ev ChainEvent
		if err := json.Unmarshal([]byte(line), &ev); err != nil {
			return fmt.Errorf("wal corrupt line: %w", err)
		}
		s.applyLocked(ev, false)
	}
	return sc.Err()
}

func (s *Store) appendWAL(ev ChainEvent) error {
	if s.walPath == "" {
		return nil
	}
	data, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	f, err := os.OpenFile(s.walPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	if _, err := f.Write(append(data, '\n')); err != nil {
		return err
	}
	return f.Sync()
}

// Subscribe registers a live SSE subscriber channel.
func (s *Store) Subscribe() chan StreamEvent {
	ch := make(chan StreamEvent, 32)
	s.subsMu.Lock()
	s.subs[ch] = struct{}{}
	s.subsMu.Unlock()
	return ch
}

// Unsubscribe removes and closes a subscriber channel.
func (s *Store) Unsubscribe(ch chan StreamEvent) {
	s.subsMu.Lock()
	if _, ok := s.subs[ch]; ok {
		delete(s.subs, ch)
		close(ch)
	}
	s.subsMu.Unlock()
}

func (s *Store) broadcast(ev StreamEvent) {
	s.subsMu.Lock()
	for ch := range s.subs {
		select {
		case ch <- ev:
		default:
		}
	}
	s.subsMu.Unlock()
}

// SyncedHeight returns the highest processed block height.
func (s *Store) SyncedHeight() int64 {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.syncedHeight
}

// SetSyncedHeight advances the cursor when empty blocks pass.
func (s *Store) SetSyncedHeight(h int64) {
	s.mu.Lock()
	if h > s.syncedHeight {
		s.syncedHeight = h
	}
	s.mu.Unlock()
}

// Ingest persists ev to the WAL and updates live indexed projections.
func (s *Store) Ingest(ev ChainEvent) error {
	s.mu.Lock()
	if err := s.appendWAL(ev); err != nil {
		s.mu.Unlock()
		return err
	}
	streamEv := s.applyLocked(ev, true)
	s.mu.Unlock()
	if streamEv != nil {
		s.broadcast(*streamEv)
	}
	return nil
}

func parseI64(m map[string]string, k string) int64 {
	v, _ := strconv.ParseInt(m[k], 10, 64)
	return v
}

func (s *Store) ensurePos(mr *marketRecord, addr string) *UserPosition {
	if p, ok := mr.positions[addr]; ok {
		return p
	}
	p := &UserPosition{MarketID: mr.view.ID, Address: addr}
	mr.positions[addr] = p
	return p
}

func (s *Store) recomputeSolvency(mr *marketRecord) {
	totY := mr.view.YesReserve + mr.view.TotalUserYes
	totN := mr.view.NoReserve + mr.view.TotalUserNo
	if mr.view.Status == "OPEN" {
		mr.view.SolvencyOK = totY == mr.view.Collateral && totN == mr.view.Collateral
		return
	}
	switch mr.view.FinalOutcome {
	case "YES":
		mr.view.SolvencyOK = mr.view.Collateral >= totY
	case "NO":
		mr.view.SolvencyOK = mr.view.Collateral >= totN
	case "INVALID":
		mr.view.SolvencyOK = mr.view.Collateral >= (totY+totN)/2
	default:
		mr.view.SolvencyOK = false
	}
}

func (s *Store) applyLocked(ev ChainEvent, emitStream bool) *StreamEvent {
	if ev.Height > s.syncedHeight {
		s.syncedHeight = ev.Height
	}
	ts := ev.Timestamp
	if ts == 0 {
		ts = parseI64(ev.Attrs, "timestamp")
	}
	if ts == 0 {
		ts = time.Now().Unix()
	}

	switch ev.Type {
	case "MarketCreated":
		id := ev.Attrs["market_id"]
		if id == "" {
			return nil
		}
		if _, exists := s.markets[id]; exists {
			return nil
		}
		seed := parseI64(ev.Attrs, "seed")
		yesRes := parseI64(ev.Attrs, "yes_reserve")
		noRes := parseI64(ev.Attrs, "no_reserve")
		yesBps := parseI64(ev.Attrs, "yes_price_bps")
		if yesBps == 0 {
			yesBps = fpmm.YesPriceBps(yesRes, noRes)
		}
		refY := seed - yesRes
		refN := seed - noRes
		if refY < 0 {
			refY = 0
		}
		if refN < 0 {
			refN = 0
		}
		mr := &marketRecord{
			view: MarketView{
				ID:           id,
				Question:     ev.Attrs["question"],
				Rubric:       ev.Attrs["rubric"],
				Category:     ev.Attrs["category"],
				Creator:      ev.Attrs["creator"],
				CreatedAt:    ts,
				CloseTime:    parseI64(ev.Attrs, "close_time"),
				FeeBps:       parseI64(ev.Attrs, "fee_bps"),
				YesReserve:   yesRes,
				NoReserve:    noRes,
				Collateral:   seed,
				TotalLP:      seed,
				TotalUserYes: refY,
				TotalUserNo:  refN,
				YesPriceBps:  yesBps,
				NoPriceBps:   fpmm.FeeScale - yesBps,
				Status:       "OPEN",
				FinalOutcome: "PENDING",
				SolvencyOK:   true,
				Oracle: OracleState{
					Status:          "WAITING",
					BondAmount:      parseI64(ev.Attrs, "bond_amount"),
					ChallengeWindow: parseI64(ev.Attrs, "challenge_window"),
				},
			},
			history:   []PricePoint{{Timestamp: ts, YesPriceBps: yesBps, Volume: 0}},
			positions: make(map[string]*UserPosition),
		}
		if creator := ev.Attrs["creator"]; creator != "" {
			pos := s.ensurePos(mr, creator)
			pos.LPShares = seed
			pos.YesShares = refY
			pos.NoShares = refN
		}
		s.recomputeSolvency(mr)
		s.markets[id] = mr
		s.marketIDs = append(s.marketIDs, id)
		if seqStr := strings.TrimPrefix(id, "mkt-"); seqStr != id {
			if n, err := strconv.ParseInt(seqStr, 10, 64); err == nil && n > s.demoSeq {
				s.demoSeq = n
			}
		}
		if emitStream {
			cp := mr.view
			return &StreamEvent{Kind: "market_created", MarketID: id, Timestamp: ts, Payload: cp}
		}

	case "Trade":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		action := ev.Attrs["action"]
		trader := ev.Attrs["trader"]
		side := ev.Attrs["side"]
		col := parseI64(ev.Attrs, "collateral")
		fee := parseI64(ev.Attrs, "fee")
		shares := parseI64(ev.Attrs, "shares")
		yesBps := parseI64(ev.Attrs, "yes_price_bps")
		yesRes := parseI64(ev.Attrs, "yes_reserve")
		noRes := parseI64(ev.Attrs, "no_reserve")
		vol := parseI64(ev.Attrs, "volume")

		mr.view.YesReserve = yesRes
		mr.view.NoReserve = noRes
		mr.view.YesPriceBps = yesBps
		mr.view.NoPriceBps = fpmm.FeeScale - yesBps
		mr.view.TotalVolume = vol
		mr.view.TotalFees += fee
		mr.view.LPFeePool += fee
		mr.view.TradeCount++

		pos := s.ensurePos(mr, trader)
		if action == "BUY" {
			mr.view.Collateral += col - fee
			if side == "YES" {
				pos.YesShares += shares
				mr.view.TotalUserYes += shares
			} else {
				pos.NoShares += shares
				mr.view.TotalUserNo += shares
			}
			pos.CostBasis += col
		} else if action == "SELL" {
			mr.view.Collateral -= col + fee
			if side == "YES" {
				pos.YesShares -= shares
				mr.view.TotalUserYes -= shares
			} else {
				pos.NoShares -= shares
				mr.view.TotalUserNo -= shares
			}
			// Credit proceeds against cost basis, excess becomes realized PnL.
			if col <= pos.CostBasis {
				pos.CostBasis -= col
			} else {
				pos.RealizedPnL += col - pos.CostBasis
				pos.CostBasis = 0
			}
		}
		s.recomputeSolvency(mr)

		tr := TradeRecord{
			ID:          fmt.Sprintf("%s-%d", id, mr.view.TradeCount),
			MarketID:    id,
			Height:      ev.Height,
			TxHash:      ev.TxHash,
			Action:      action,
			Trader:      trader,
			Side:        side,
			Collateral:  col,
			Fee:         fee,
			Shares:      shares,
			YesPriceBps: yesBps,
			Timestamp:   ts,
		}
		mr.trades = append(mr.trades, tr)
		s.allTrades = append(s.allTrades, tr)
		mr.history = append(mr.history, PricePoint{Timestamp: ts, YesPriceBps: yesBps, Volume: col})

		s.traderVol[trader] += col
		s.traderCnt[trader]++
		if s.traderMkts[trader] == nil {
			s.traderMkts[trader] = make(map[string]bool)
		}
		s.traderMkts[trader][id] = true

		if emitStream {
			return &StreamEvent{Kind: "trade", MarketID: id, Timestamp: ts, Payload: tr}
		}

	case "LiquidityAdded":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		provider := ev.Attrs["provider"]
		col := parseI64(ev.Attrs, "collateral")
		lpMinted := parseI64(ev.Attrs, "lp_minted")
		refY := parseI64(ev.Attrs, "refund_yes")
		refN := parseI64(ev.Attrs, "refund_no")
		mr.view.YesReserve = parseI64(ev.Attrs, "yes_reserve")
		mr.view.NoReserve = parseI64(ev.Attrs, "no_reserve")
		mr.view.Collateral += col
		mr.view.TotalLP += lpMinted
		pos := s.ensurePos(mr, provider)
		pos.LPShares += lpMinted
		pos.YesShares += refY
		pos.NoShares += refN
		mr.view.TotalUserYes += refY
		mr.view.TotalUserNo += refN
		s.recomputeSolvency(mr)

	case "LiquidityRemoved":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		provider := ev.Attrs["provider"]
		lpBurned := parseI64(ev.Attrs, "lp_burned")
		colOut := parseI64(ev.Attrs, "collateral_out")
		feesOut := parseI64(ev.Attrs, "fees_out")
		mr.view.YesReserve = parseI64(ev.Attrs, "yes_reserve")
		mr.view.NoReserve = parseI64(ev.Attrs, "no_reserve")
		mr.view.TotalLP -= lpBurned
		mr.view.Collateral -= colOut
		mr.view.LPFeePool -= feesOut
		pos := s.ensurePos(mr, provider)
		pos.LPShares -= lpBurned
		s.recomputeSolvency(mr)

	case "OutcomeProposed":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		mr.view.Oracle.Status = "PROPOSED"
		mr.view.Oracle.Proposer = ev.Attrs["proposer"]
		mr.view.Oracle.ProposedOutcome = ev.Attrs["outcome"]
		mr.view.Oracle.EvidenceURL = ev.Attrs["evidence_url"]
		mr.view.Oracle.EvidenceHash = ev.Attrs["evidence_hash"]
		mr.view.Oracle.ProposedAt = ts
		mr.view.Oracle.ChallengeDeadline = parseI64(ev.Attrs, "challenge_deadline")
		if emitStream {
			return &StreamEvent{Kind: "oracle_update", MarketID: id, Timestamp: ts, Payload: mr.view.Oracle}
		}

	case "OutcomeDisputed":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		mr.view.Oracle.Status = "DISPUTED"
		mr.view.Oracle.Challenger = ev.Attrs["challenger"]
		mr.view.Oracle.CounterOutcome = ev.Attrs["counter_outcome"]
		mr.view.Oracle.CounterEvidence = ev.Attrs["counter_evidence"]
		mr.view.Oracle.DisputedAt = ts
		mr.view.Oracle.DisputeDeadline = parseI64(ev.Attrs, "dispute_deadline")
		if emitStream {
			return &StreamEvent{Kind: "oracle_update", MarketID: id, Timestamp: ts, Payload: mr.view.Oracle}
		}

	case "ArbiterVoted":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		mr.view.Oracle.ArbiterVotes = append(mr.view.Oracle.ArbiterVotes, Vote{
			Arbiter:   ev.Attrs["arbiter"],
			Vote:      ev.Attrs["vote"],
			Note:      ev.Attrs["note"],
			Timestamp: ts,
		})

	case "OutcomeResolved", "OracleExpiredInvalid":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		out := ev.Attrs["outcome"]
		if ev.Type == "OracleExpiredInvalid" {
			out = "INVALID"
		}
		mr.view.Oracle.Status = "RESOLVED"
		mr.view.Oracle.FinalOutcome = out
		mr.view.Oracle.ResolutionMode = ev.Attrs["mode"]
		mr.view.Oracle.SlashedParty = ev.Attrs["slashed"]
		mr.view.Oracle.ResolvedAt = parseI64(ev.Attrs, "resolved_at")
		if mr.view.Oracle.ResolvedAt == 0 {
			mr.view.Oracle.ResolvedAt = ts
		}
		mr.view.Status = "RESOLVED"
		mr.view.FinalOutcome = out
		mr.view.ResolvedAt = mr.view.Oracle.ResolvedAt
		if out == "YES" {
			mr.view.YesPriceBps = 10_000
			mr.view.NoPriceBps = 0
		} else if out == "NO" {
			mr.view.YesPriceBps = 0
			mr.view.NoPriceBps = 10_000
		} else if out == "INVALID" {
			mr.view.YesPriceBps = 5_000
			mr.view.NoPriceBps = 5_000
		}
		s.recomputeSolvency(mr)
		if emitStream {
			return &StreamEvent{Kind: "oracle_update", MarketID: id, Timestamp: ts, Payload: mr.view.Oracle}
		}

	case "MarketResolved":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		mr.view.Status = "RESOLVED"
		mr.view.FinalOutcome = ev.Attrs["outcome"]
		mr.view.ResolvedAt = parseI64(ev.Attrs, "resolved_at")
		s.recomputeSolvency(mr)

	case "Redeemed":
		id := ev.Attrs["market_id"]
		mr, ok := s.markets[id]
		if !ok {
			return nil
		}
		user := ev.Attrs["user"]
		uY := parseI64(ev.Attrs, "yes_burned")
		uN := parseI64(ev.Attrs, "no_burned")
		payout := parseI64(ev.Attrs, "payout")
		pos := s.ensurePos(mr, user)
		pos.YesShares -= uY
		pos.NoShares -= uN
		if pos.YesShares < 0 {
			pos.YesShares = 0
		}
		if pos.NoShares < 0 {
			pos.NoShares = 0
		}
		mr.view.TotalUserYes -= uY
		mr.view.TotalUserNo -= uN
		mr.view.Collateral -= payout
		pos.RealizedPnL += payout - pos.CostBasis
		pos.CostBasis = 0
		s.recomputeSolvency(mr)
	}

	return nil
}

func (s *Store) buildSparklineAndDelta(mr *marketRecord) ([]int64, int64) {
	if len(mr.history) == 0 {
		return []int64{mr.view.YesPriceBps}, 0
	}
	cutoff := time.Now().Unix() - 86_400
	ref := mr.history[0].YesPriceBps
	for _, pt := range mr.history {
		if pt.Timestamp <= cutoff {
			ref = pt.YesPriceBps
		} else {
			break
		}
	}
	delta := mr.view.YesPriceBps - ref

	const maxPts = 24
	n := len(mr.history)
	if n <= maxPts {
		out := make([]int64, n)
		for i, pt := range mr.history {
			out[i] = pt.YesPriceBps
		}
		return out, delta
	}
	out := make([]int64, maxPts)
	for i := 0; i < maxPts; i++ {
		idx := i * (n - 1) / (maxPts - 1)
		out[i] = mr.history[idx].YesPriceBps
	}
	return out, delta
}

func (s *Store) Health() HealthResponse {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var tvl, vol, trades int64
	for _, mr := range s.markets {
		tvl += mr.view.Collateral + mr.view.LPFeePool
		vol += mr.view.TotalVolume
		trades += mr.view.TradeCount
	}
	return HealthResponse{
		OK:           true,
		Mode:         s.mode,
		ChainID:      s.chainID,
		SyncedHeight: s.syncedHeight,
		MarketCount:  len(s.markets),
		TotalVolume:  vol,
		TotalTVL:     tvl,
		TotalTrades:  trades,
		MarketsPkg:   s.marketsPkg,
		OraclePkg:    s.oraclePkg,
	}
}

func (s *Store) ListMarkets(category, status, query, sortBy string) []MarketView {
	s.mu.RLock()
	defer s.mu.RUnlock()

	q := strings.ToLower(strings.TrimSpace(query))
	cat := strings.TrimSpace(category)
	st := strings.ToUpper(strings.TrimSpace(status))

	out := make([]MarketView, 0, len(s.markets))
	for _, id := range s.marketIDs {
		mr := s.markets[id]
		v := mr.view
		if cat != "" && !strings.EqualFold(cat, "All") && !strings.EqualFold(v.Category, cat) {
			continue
		}
		if st != "" && st != "ALL" && v.Status != st {
			continue
		}
		if q != "" && !strings.Contains(strings.ToLower(v.Question), q) &&
			!strings.Contains(strings.ToLower(v.Category), q) &&
			!strings.Contains(strings.ToLower(v.ID), q) {
			continue
		}
		v.Sparkline, v.Delta24hBps = s.buildSparklineAndDelta(mr)
		out = append(out, v)
	}

	switch strings.ToLower(sortBy) {
	case "newest":
		sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt > out[j].CreatedAt })
	case "ending":
		sort.Slice(out, func(i, j int) bool {
			if out[i].Status != out[j].Status {
				return out[i].Status == "OPEN"
			}
			return out[i].CloseTime < out[j].CloseTime
		})
	case "trending":
		sort.Slice(out, func(i, j int) bool {
			if out[i].TradeCount != out[j].TradeCount {
				return out[i].TradeCount > out[j].TradeCount
			}
			return out[i].TotalVolume > out[j].TotalVolume
		})
	default: // volume
		sort.Slice(out, func(i, j int) bool {
			if out[i].TotalVolume != out[j].TotalVolume {
				return out[i].TotalVolume > out[j].TotalVolume
			}
			return out[i].CreatedAt > out[j].CreatedAt
		})
	}
	return out
}

func (s *Store) GetMarket(id string) (MarketView, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	mr, ok := s.markets[id]
	if !ok {
		return MarketView{}, false
	}
	v := mr.view
	v.Sparkline, v.Delta24hBps = s.buildSparklineAndDelta(mr)

	holders := make([]HolderEntry, 0, len(mr.positions)*2)
	for addr, p := range mr.positions {
		if p.YesShares > 0 {
			holders = append(holders, HolderEntry{Address: addr, Side: "YES", Shares: p.YesShares})
		}
		if p.NoShares > 0 {
			holders = append(holders, HolderEntry{Address: addr, Side: "NO", Shares: p.NoShares})
		}
	}
	sort.Slice(holders, func(i, j int) bool { return holders[i].Shares > holders[j].Shares })
	if len(holders) > 10 {
		holders = holders[:10]
	}
	v.TopHolders = holders
	return v, true
}

func (s *Store) GetCandles(id, tf string) ([]PricePoint, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	mr, ok := s.markets[id]
	if !ok {
		return nil, false
	}
	now := time.Now().Unix()
	var cutoff int64
	switch strings.ToLower(tf) {
	case "1h":
		cutoff = now - 3600
	case "6h":
		cutoff = now - 6*3600
	case "24h":
		cutoff = now - 86_400
	case "7d":
		cutoff = now - 7*86_400
	default:
		cutoff = 0
	}
	out := make([]PricePoint, 0, len(mr.history))
	for _, pt := range mr.history {
		if pt.Timestamp >= cutoff {
			out = append(out, pt)
		}
	}
	if len(out) == 0 && len(mr.history) > 0 {
		out = append(out, mr.history[len(mr.history)-1])
	}
	return out, true
}

func (s *Store) GetTrades(id string, limit int) ([]TradeRecord, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	mr, ok := s.markets[id]
	if !ok {
		return nil, false
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	n := len(mr.trades)
	start := n - limit
	if start < 0 {
		start = 0
	}
	out := make([]TradeRecord, 0, n-start)
	for i := n - 1; i >= start; i-- {
		out = append(out, mr.trades[i])
	}
	return out, true
}

func (s *Store) Quote(id, action, side string, amount int64) (fpmm.Quote, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	mr, ok := s.markets[id]
	if !ok {
		return fpmm.Quote{}, fmt.Errorf("unknown market %q", id)
	}
	if strings.EqualFold(action, "SELL") {
		return fpmm.QuoteSell(mr.view.YesReserve, mr.view.NoReserve, mr.view.Collateral, mr.view.FeeBps, strings.ToUpper(side), amount)
	}
	return fpmm.QuoteBuy(mr.view.YesReserve, mr.view.NoReserve, mr.view.Collateral, mr.view.FeeBps, strings.ToUpper(side), amount)
}

func (s *Store) GetPortfolio(addr string) PortfolioResponse {
	s.mu.RLock()
	defer s.mu.RUnlock()

	resp := PortfolioResponse{
		Address:      addr,
		Positions:    make([]UserPosition, 0),
		RecentTrades: make([]TradeRecord, 0),
	}

	for _, id := range s.marketIDs {
		mr := s.markets[id]
		p, ok := mr.positions[addr]
		if !ok || (p.YesShares == 0 && p.NoShares == 0 && p.LPShares == 0 && p.RealizedPnL == 0) {
			continue
		}
		cp := *p
		cp.Question = mr.view.Question
		cp.Category = mr.view.Category
		cp.MarketStatus = mr.view.Status
		cp.FinalOutcome = mr.view.FinalOutcome
		cp.YesPriceBps = mr.view.YesPriceBps

		var estVal, claimable int64
		if mr.view.Status == "RESOLVED" {
			switch mr.view.FinalOutcome {
			case "YES":
				claimable = cp.YesShares
			case "NO":
				claimable = cp.NoShares
			case "INVALID":
				claimable = (cp.YesShares + cp.NoShares) / 2
			}
			estVal = claimable
		} else {
			if cp.YesShares >= fpmm.MinTradeAmount {
				if q, err := fpmm.QuoteSell(mr.view.YesReserve, mr.view.NoReserve, mr.view.Collateral, mr.view.FeeBps, "YES", cp.YesShares); err == nil {
					estVal += q.OutputAmount
				}
			}
			if cp.NoShares >= fpmm.MinTradeAmount {
				if q, err := fpmm.QuoteSell(mr.view.YesReserve, mr.view.NoReserve, mr.view.Collateral, mr.view.FeeBps, "NO", cp.NoShares); err == nil {
					estVal += q.OutputAmount
				}
			}
		}
		cp.EstimatedVal = estVal
		cp.Claimable = claimable
		cp.UnrealizedPnL = estVal - cp.CostBasis

		resp.TotalValue += estVal
		resp.TotalClaimable += claimable
		resp.TotalCostBasis += cp.CostBasis
		resp.UnrealizedPnL += cp.UnrealizedPnL
		resp.RealizedPnL += cp.RealizedPnL
		resp.Positions = append(resp.Positions, cp)
	}

	for i := len(s.allTrades) - 1; i >= 0 && len(resp.RecentTrades) < 50; i-- {
		if s.allTrades[i].Trader == addr {
			resp.RecentTrades = append(resp.RecentTrades, s.allTrades[i])
		}
	}
	return resp
}

func (s *Store) Leaderboard(limit int) []LeaderboardEntry {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if limit <= 0 || limit > 50 {
		limit = 20
	}
	out := make([]LeaderboardEntry, 0, len(s.traderVol))
	for addr, vol := range s.traderVol {
		var pnl int64
		for _, mr := range s.markets {
			if p, ok := mr.positions[addr]; ok {
				pnl += p.RealizedPnL
				if mr.view.Status == "OPEN" {
					val := (p.YesShares*mr.view.YesPriceBps + p.NoShares*mr.view.NoPriceBps) / fpmm.FeeScale
					pnl += val - p.CostBasis
				}
			}
		}
		out = append(out, LeaderboardEntry{
			Address:     addr,
			TotalVolume: vol,
			TradeCount:  s.traderCnt[addr],
			Markets:     len(s.traderMkts[addr]),
			NetPnL:      pnl,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].TotalVolume > out[j].TotalVolume })
	if len(out) > limit {
		out = out[:limit]
	}
	return out
}

// NextDemoMarketID returns a formatted mkt-XXXXXX identifier for demo mode.
func (s *Store) NextDemoMarketID() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.demoSeq++
	return fmt.Sprintf("mkt-%06d", s.demoSeq)
}

func sanitizeMarketID(id string) bool {
	if id == "" || len(id) > 64 {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_'
		if !ok {
			return false
		}
	}
	return true
}

func (s *Store) loadReceipts() error {
	dir := filepath.Join(s.dataDir, "receipts")
	entries, err := os.ReadDir(dir)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(dir, e.Name()))
		if err != nil {
			return err
		}
		var r AIReceipt
		if err := json.Unmarshal(raw, &r); err != nil {
			return err
		}
		if r.MarketID != "" {
			s.receipts[r.MarketID] = r
		}
	}
	return nil
}

// SaveReceipt atomically stores a verifiable Aion AI verdict receipt for marketID.
func (s *Store) SaveReceipt(r AIReceipt) error {
	if !sanitizeMarketID(r.MarketID) {
		return fmt.Errorf("invalid market_id %q", r.MarketID)
	}
	if r.TraceRoot == "" || r.Verdict == "" {
		return fmt.Errorf("receipt requires trace_root and verdict")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.dataDir != "" {
		dir := filepath.Join(s.dataDir, "receipts")
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return err
		}
		data, err := json.MarshalIndent(r, "", "  ")
		if err != nil {
			return err
		}
		tmp := filepath.Join(dir, r.MarketID+".json.tmp")
		dst := filepath.Join(dir, r.MarketID+".json")
		if err := os.WriteFile(tmp, data, 0o644); err != nil {
			return err
		}
		if err := os.Rename(tmp, dst); err != nil {
			return err
		}
	}
	s.receipts[r.MarketID] = r
	return nil
}

// GetReceipt fetches the stored Aion AI verdict receipt for marketID.
func (s *Store) GetReceipt(marketID string) (AIReceipt, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	r, ok := s.receipts[marketID]
	return r, ok
}
