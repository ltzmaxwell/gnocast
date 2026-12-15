export interface OracleVote {
  arbiter: string;
  vote: string;
  note: string;
  timestamp: number;
}

export interface OracleState {
  status: 'WAITING' | 'PROPOSED' | 'DISPUTED' | 'RESOLVED';
  bond_amount: number;
  challenge_window: number;
  proposer?: string;
  proposed_outcome?: string;
  evidence_url?: string;
  evidence_hash?: string;
  proposed_at?: number;
  challenge_deadline?: number;
  challenger?: string;
  counter_outcome?: string;
  counter_evidence?: string;
  disputed_at?: number;
  dispute_deadline?: number;
  arbiter_votes?: OracleVote[];
  final_outcome?: string;
  resolution_mode?: string;
  slashed_party?: string;
  resolved_at?: number;
}

export interface HolderEntry {
  address: string;
  side: 'YES' | 'NO';
  shares: number;
}

export interface MarketView {
  id: string;
  question: string;
  rubric: string;
  category: string;
  creator: string;
  created_at: number;
  close_time: number;
  fee_bps: number;
  yes_reserve: number;
  no_reserve: number;
  collateral: number;
  total_lp: number;
  total_user_yes: number;
  total_user_no: number;
  lp_fee_pool: number;
  total_fees: number;
  total_volume: number;
  trade_count: number;
  yes_price_bps: number;
  no_price_bps: number;
  delta_24h_bps: number;
  status: 'OPEN' | 'RESOLVED';
  final_outcome: string;
  resolved_at?: number;
  solvency_ok: boolean;
  oracle: OracleState;
  sparkline?: number[];
  top_holders?: HolderEntry[];
}

export interface PricePoint {
  timestamp: number;
  yes_price_bps: number;
  volume: number;
}

export interface TradeRecord {
  id: string;
  market_id: string;
  height: number;
  tx_hash: string;
  action: 'BUY' | 'SELL';
  trader: string;
  side: 'YES' | 'NO';
  collateral: number;
  fee: number;
  shares: number;
  yes_price_bps: number;
  timestamp: number;
}

export interface FPMMQuote {
  action: 'BUY' | 'SELL';
  side: 'YES' | 'NO';
  input_amount: number;
  output_amount: number;
  fee: number;
  net_collateral: number;
  new_yes_reserve: number;
  new_no_reserve: number;
  spot_before_bps: number;
  spot_after_bps: number;
  avg_price_bps: number;
  price_impact_bps: number;
}

export interface UserPosition {
  market_id: string;
  question?: string;
  category?: string;
  market_status?: string;
  final_outcome?: string;
  yes_price_bps?: number;
  address: string;
  yes_shares: number;
  no_shares: number;
  lp_shares: number;
  cost_basis: number;
  realized_pnl: number;
  estimated_value: number;
  claimable: number;
  unrealized_pnl: number;
}

export interface PortfolioResponse {
  address: string;
  total_value: number;
  total_claimable: number;
  total_cost_basis: number;
  unrealized_pnl: number;
  realized_pnl: number;
  positions: UserPosition[];
  recent_trades: TradeRecord[];
}

export interface LeaderboardEntry {
  address: string;
  total_volume: number;
  trade_count: number;
  markets: number;
  net_pnl: number;
}

export interface HealthResponse {
  ok: boolean;
  mode: 'demo' | 'rpc';
  chain_id: string;
  synced_height: number;
  market_count: number;
  total_volume: number;
  total_tvl: number;
  total_trades: number;
  markets_pkg: string;
  oracle_pkg: string;
}

export interface WalletSession {
  address: string;
  kind: 'adena' | 'demo';
  chainId: string;
}

export interface AIReceipt {
  market_id: string;
  model_id: string;
  model_hash: string;
  exec_spec: string;
  prompt_hash: string;
  verdict: string;
  yes_score: number;
  no_score: number;
  confidence_bps: number;
  injection_detected: number;
  trace_root: string;
  logits_hash: string;
  worker_pub: string;
  sig_hex: string;
  layer_hashes?: string[];
  evidence_source: string;
  evidence_text: string;
  evidence_sha256: string;
  fetched_at: number;
  reverify_cmd: string;
}
