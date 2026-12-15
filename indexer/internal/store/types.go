package store

// ChainEvent is the normalized event envelope ingested from gnoland-1 / Onyx RPC
// or local demo mode and persisted in the append-only WAL.
type ChainEvent struct {
	Height    int64             `json:"height"`
	TxHash    string            `json:"tx_hash"`
	PkgPath   string            `json:"pkg_path"`
	Type      string            `json:"type"`
	Timestamp int64             `json:"timestamp"`
	Attrs     map[string]string `json:"attrs"`
}

// OracleState mirrors r/ltzmaxwell/gnocast/oracle state for one market.
type OracleState struct {
	Status            string   `json:"status"` // WAITING | PROPOSED | DISPUTED | RESOLVED
	BondAmount        int64    `json:"bond_amount"`
	ChallengeWindow   int64    `json:"challenge_window"`
	Proposer          string   `json:"proposer,omitempty"`
	ProposedOutcome   string   `json:"proposed_outcome,omitempty"`
	EvidenceURL       string   `json:"evidence_url,omitempty"`
	EvidenceHash      string   `json:"evidence_hash,omitempty"`
	ProposedAt        int64    `json:"proposed_at,omitempty"`
	ChallengeDeadline int64    `json:"challenge_deadline,omitempty"`
	Challenger        string   `json:"challenger,omitempty"`
	CounterOutcome    string   `json:"counter_outcome,omitempty"`
	CounterEvidence   string   `json:"counter_evidence,omitempty"`
	DisputedAt        int64    `json:"disputed_at,omitempty"`
	DisputeDeadline   int64    `json:"dispute_deadline,omitempty"`
	ArbiterVotes      []Vote   `json:"arbiter_votes,omitempty"`
	FinalOutcome      string   `json:"final_outcome,omitempty"`
	ResolutionMode    string   `json:"resolution_mode,omitempty"`
	SlashedParty      string   `json:"slashed_party,omitempty"`
	ResolvedAt        int64    `json:"resolved_at,omitempty"`
}

type Vote struct {
	Arbiter   string `json:"arbiter"`
	Vote      string `json:"vote"`
	Note      string `json:"note"`
	Timestamp int64  `json:"timestamp"`
}

// TradeRecord represents one Buy or Sell event.
type TradeRecord struct {
	ID          string `json:"id"`
	MarketID    string `json:"market_id"`
	Height      int64  `json:"height"`
	TxHash      string `json:"tx_hash"`
	Action      string `json:"action"` // BUY | SELL
	Trader      string `json:"trader"`
	Side        string `json:"side"` // YES | NO
	Collateral  int64  `json:"collateral"`
	Fee         int64  `json:"fee"`
	Shares      int64  `json:"shares"`
	YesPriceBps int64  `json:"yes_price_bps"`
	Timestamp   int64  `json:"timestamp"`
}

// PricePoint is one sample along a market's probability curve.
type PricePoint struct {
	Timestamp   int64 `json:"timestamp"`
	YesPriceBps int64 `json:"yes_price_bps"`
	Volume      int64 `json:"volume"`
}

// UserPosition tracks a user's holdings in a single market.
type UserPosition struct {
	MarketID      string `json:"market_id"`
	Question      string `json:"question,omitempty"`
	Category      string `json:"category,omitempty"`
	MarketStatus  string `json:"market_status,omitempty"`
	FinalOutcome  string `json:"final_outcome,omitempty"`
	YesPriceBps   int64  `json:"yes_price_bps,omitempty"`
	Address       string `json:"address"`
	YesShares     int64  `json:"yes_shares"`
	NoShares      int64  `json:"no_shares"`
	LPShares      int64  `json:"lp_shares"`
	CostBasis     int64  `json:"cost_basis"`      // net ugnot spent on outcome shares
	RealizedPnL   int64  `json:"realized_pnl"`    // ugnot realized from sells / redeems
	EstimatedVal  int64  `json:"estimated_value"` // live mark-to-market exit value (ugnot)
	Claimable     int64  `json:"claimable"`       // redeemable ugnot if resolved
	UnrealizedPnL int64  `json:"unrealized_pnl"`
}

// MarketView is the complete indexed market snapshot returned by the API.
type MarketView struct {
	ID              string        `json:"id"`
	Question        string        `json:"question"`
	Rubric          string        `json:"rubric"`
	Category        string        `json:"category"`
	Creator         string        `json:"creator"`
	CreatedAt       int64         `json:"created_at"`
	CloseTime       int64         `json:"close_time"`
	FeeBps          int64         `json:"fee_bps"`
	YesReserve      int64         `json:"yes_reserve"`
	NoReserve       int64         `json:"no_reserve"`
	Collateral      int64         `json:"collateral"`
	TotalLP         int64         `json:"total_lp"`
	TotalUserYes    int64         `json:"total_user_yes"`
	TotalUserNo     int64         `json:"total_user_no"`
	LPFeePool       int64         `json:"lp_fee_pool"`
	TotalFees       int64         `json:"total_fees"`
	TotalVolume     int64         `json:"total_volume"`
	TradeCount      int64         `json:"trade_count"`
	YesPriceBps     int64         `json:"yes_price_bps"`
	NoPriceBps      int64         `json:"no_price_bps"`
	Delta24hBps     int64         `json:"delta_24h_bps"`
	Status          string        `json:"status"` // OPEN | RESOLVED
	FinalOutcome    string        `json:"final_outcome"`
	ResolvedAt      int64         `json:"resolved_at,omitempty"`
	SolvencyOK      bool          `json:"solvency_ok"`
	Oracle          OracleState   `json:"oracle"`
	Sparkline       []int64       `json:"sparkline,omitempty"`
	TopHolders      []HolderEntry `json:"top_holders,omitempty"`
}

type HolderEntry struct {
	Address string `json:"address"`
	Side    string `json:"side"`
	Shares  int64  `json:"shares"`
}

type LeaderboardEntry struct {
	Address     string `json:"address"`
	TotalVolume int64  `json:"total_volume"`
	TradeCount  int64  `json:"trade_count"`
	Markets     int    `json:"markets"`
	NetPnL      int64  `json:"net_pnl"`
}

type PortfolioResponse struct {
	Address        string         `json:"address"`
	TotalValue     int64          `json:"total_value"`
	TotalClaimable int64          `json:"total_claimable"`
	TotalCostBasis int64          `json:"total_cost_basis"`
	UnrealizedPnL  int64          `json:"unrealized_pnl"`
	RealizedPnL    int64          `json:"realized_pnl"`
	Positions      []UserPosition `json:"positions"`
	RecentTrades   []TradeRecord  `json:"recent_trades"`
}

type HealthResponse struct {
	OK            bool   `json:"ok"`
	Mode          string `json:"mode"`
	ChainID       string `json:"chain_id"`
	SyncedHeight  int64  `json:"synced_height"`
	MarketCount   int    `json:"market_count"`
	TotalVolume   int64  `json:"total_volume"`
	TotalTVL      int64  `json:"total_tvl"`
	TotalTrades   int64  `json:"total_trades"`
	MarketsPkg    string `json:"markets_pkg"`
	OraclePkg     string `json:"oracle_pkg"`
}

// StreamEvent is pushed over SSE to connected web clients.
type StreamEvent struct {
	Kind      string `json:"kind"`
	MarketID  string `json:"market_id"`
	Timestamp int64  `json:"timestamp"`
	Payload   any    `json:"payload"`
}

// AIReceipt stores a reproducible, content-addressed verdict receipt emitted by
// ltzmaxwell/aion's deterministic aion-judge-worker alongside the frozen evidence snapshot.
type AIReceipt struct {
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
