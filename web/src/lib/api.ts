import type {
  AIReceipt,
  FPMMQuote,
  HealthResponse,
  LeaderboardEntry,
  MarketView,
  PortfolioResponse,
  PricePoint,
  TradeRecord,
} from './types';

const API_BASE = (import.meta.env.VITE_API_BASE as string | undefined) || '';

async function fetchJSON<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API_BASE}${path}`, init);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    throw new Error(data.error || `Request failed (${res.status})`);
  }
  return data as T;
}

export const api = {
  health: () => fetchJSON<HealthResponse>('/api/health'),

  listMarkets: (params?: { category?: string; status?: string; q?: string; sort?: string }) => {
    const sp = new URLSearchParams();
    if (params?.category && params.category !== 'All') sp.set('category', params.category);
    if (params?.status && params.status !== 'ALL') sp.set('status', params.status);
    if (params?.q) sp.set('q', params.q);
    if (params?.sort) sp.set('sort', params.sort);
    const qs = sp.toString();
    return fetchJSON<{ markets: MarketView[]; count: number }>(`/api/markets${qs ? '?' + qs : ''}`);
  },

  getMarket: (id: string) => fetchJSON<MarketView>(`/api/markets/${encodeURIComponent(id)}`),

  getCandles: (id: string, tf: string) =>
    fetchJSON<{ market_id: string; tf: string; points: PricePoint[] }>(
      `/api/markets/${encodeURIComponent(id)}/candles?tf=${encodeURIComponent(tf)}`,
    ),

  getTrades: (id: string, limit = 50) =>
    fetchJSON<{ market_id: string; trades: TradeRecord[] }>(
      `/api/markets/${encodeURIComponent(id)}/trades?limit=${limit}`,
    ),

  quote: (marketId: string, action: 'BUY' | 'SELL', side: 'YES' | 'NO', amount: number) =>
    fetchJSON<FPMMQuote>(
      `/api/quote?market_id=${encodeURIComponent(marketId)}&action=${action}&side=${side}&amount=${Math.floor(amount)}`,
    ),

  portfolio: (addr: string) =>
    fetchJSON<PortfolioResponse>(`/api/users/${encodeURIComponent(addr)}/portfolio`),

  leaderboard: (limit = 20) =>
    fetchJSON<{ entries: LeaderboardEntry[] }>(`/api/leaderboard?limit=${limit}`),

  getReceipt: (marketId: string) =>
    fetchJSON<AIReceipt>(`/api/receipts/${encodeURIComponent(marketId)}`),

  demoTrade: (payload: {
    market_id: string;
    trader: string;
    action: 'BUY' | 'SELL';
    side: 'YES' | 'NO';
    amount: number;
  }) =>
    fetchJSON<{ quote: FPMMQuote; market: MarketView; tx_hash: string }>('/api/demo/trade', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  demoCreate: (payload: {
    creator: string;
    question: string;
    rubric: string;
    category: string;
    close_time: number;
    seed: number;
    init_yes_bps: number;
    fee_bps: number;
    bond_amount: number;
    challenge_window: number;
  }) =>
    fetchJSON<{ market: MarketView; tx_hash: string }>('/api/demo/create', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  demoPropose: (payload: {
    market_id: string;
    proposer: string;
    outcome: 'YES' | 'NO' | 'INVALID';
    evidence_url: string;
    evidence_hash: string;
  }) =>
    fetchJSON<{ market: MarketView; tx_hash: string }>('/api/demo/propose', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  demoDispute: (payload: {
    market_id: string;
    challenger: string;
    counter_outcome: 'YES' | 'NO' | 'INVALID';
    counter_evidence: string;
  }) =>
    fetchJSON<{ market: MarketView; tx_hash: string }>('/api/demo/dispute', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  demoRedeem: (payload: { market_id: string; user: string }) =>
    fetchJSON<{ payout: number; tx_hash: string }>('/api/demo/redeem', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  subscribeStream: (onEvent: (kind: string, data: any) => void) => {
    const es = new EventSource(`${API_BASE}/api/stream`);
    for (const kind of ['trade', 'market_created', 'oracle_update']) {
      es.addEventListener(kind, (ev: MessageEvent) => {
        try {
          onEvent(kind, JSON.parse(ev.data));
        } catch {
          // ignore malformed SSE chunk
        }
      });
    }
    return () => es.close();
  },
};
