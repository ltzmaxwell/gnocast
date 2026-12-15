import { useCallback, useEffect, useState } from 'react';
import { ArrowLeft, CheckCircle2, Clock, Droplets, ExternalLink, ShieldCheck, Users } from 'lucide-react';
import type { MarketView, PortfolioResponse, PricePoint, TradeRecord, WalletSession } from '../lib/types';
import { api } from '../lib/api';
import {
  formatCountdown,
  formatDateTime,
  formatGnot,
  formatGnotCompact,
  formatPct,
  formatRelativeTime,
  formatShares,
  gnowebMarketUrl,
  shortAddr,
} from '../lib/format';
import { ProbabilityChart } from '../components/ProbabilityChart';
import { TradeTicket } from '../components/TradeTicket';
import { OracleStepper } from '../components/OracleStepper';
import { SolvencyModal } from '../components/SolvencyModal';

interface MarketDetailPageProps {
  marketId: string;
  wallet: WalletSession | null;
  portfolio: PortfolioResponse | null;
  refreshTick: number;
  onBack: () => void;
  onConnectWallet: () => void;
  onNotify: (msg: string, txHash?: string) => void;
}

export function MarketDetailPage({
  marketId,
  wallet,
  portfolio,
  refreshTick,
  onBack,
  onConnectWallet,
  onNotify,
}: MarketDetailPageProps) {
  const [market, setMarket] = useState<MarketView | null>(null);
  const [candles, setCandles] = useState<PricePoint[]>([]);
  const [trades, setTrades] = useState<TradeRecord[]>([]);
  const [tf, setTf] = useState<string>('all');
  const [tab, setTab] = useState<'oracle' | 'trades' | 'holders' | 'liquidity'>('oracle');
  const [showSolvency, setShowSolvency] = useState(false);
  const [loading, setLoading] = useState(true);

  const loadData = useCallback(async () => {
    try {
      const [m, c, t] = await Promise.all([
        api.getMarket(marketId),
        api.getCandles(marketId, tf),
        api.getTrades(marketId, 40),
      ]);
      setMarket(m);
      setCandles(c.points || []);
      setTrades(t.trades || []);
    } finally {
      setLoading(false);
    }
  }, [marketId, tf]);

  useEffect(() => {
    loadData();
  }, [loadData, refreshTick]);

  const userPos = portfolio?.positions.find((p) => p.market_id === marketId);

  if (loading || !market) {
    return (
      <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-12 text-center text-slate-400">
        Loading market state…
      </div>
    );
  }

  return (
    <div className="space-y-5">
      {/* Top Breadcrumb */}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <button
          onClick={onBack}
          className="inline-flex items-center gap-1.5 text-xs font-semibold text-slate-400 hover:text-white transition cursor-pointer"
        >
          <ArrowLeft className="w-4 h-4" /> All Markets
        </button>

        <div className="flex items-center gap-2">
          <button
            onClick={() => setShowSolvency(true)}
            className="inline-flex items-center gap-1.5 rounded-xl bg-emerald-500/10 hover:bg-emerald-500/20 border border-emerald-500/30 px-3 py-1.5 text-xs font-semibold text-emerald-300 cursor-pointer transition"
          >
            <ShieldCheck className="w-3.5 h-3.5" />
            Vault Solvency: {market.solvency_ok ? 'PASS' : 'CHECK'}
          </button>
          <a
            href={gnowebMarketUrl(market.id)}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-1.5 rounded-xl bg-slate-900 hover:bg-slate-800 border border-slate-800 px-3 py-1.5 text-xs font-semibold text-slate-300 transition"
          >
            gnoweb <ExternalLink className="w-3.5 h-3.5" />
          </a>
        </div>
      </div>

      {/* Market Header */}
      <div className="space-y-2.5">
        <div className="flex flex-wrap items-center gap-2 text-xs">
          <span className="rounded-md bg-slate-900 border border-slate-800 px-2.5 py-0.5 font-semibold text-slate-300">
            {market.category}
          </span>
          <span className="font-mono text-slate-500">{market.id}</span>
          <span className="text-slate-700">·</span>
          <span className="inline-flex items-center gap-1 text-slate-400 font-mono">
            <Clock className="w-3.5 h-3.5" />
            {market.status === 'RESOLVED' ? `Resolved ${market.final_outcome}` : formatCountdown(market.close_time)}
          </span>
          <span className="text-slate-700">·</span>
          <span className="text-slate-400 font-mono">Vol {formatGnotCompact(market.total_volume)} GNOT</span>
          <span className="text-slate-700">·</span>
          <span className="text-slate-400 font-mono">Liq {formatGnotCompact(market.collateral)} GNOT</span>
        </div>
        <h1 className="text-2xl lg:text-3xl font-extrabold tracking-tight text-white">{market.question}</h1>
      </div>

      {/* Main 2-Column Layout */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
        <div className="lg:col-span-8 space-y-5">
          <ProbabilityChart
            points={candles}
            currentYesBps={market.yes_price_bps}
            delta24hBps={market.delta_24h_bps}
            tf={tf}
            onChangeTf={setTf}
          />

          {/* Tabs */}
          <div className="rounded-2xl border border-slate-800/80 bg-[#0D121D] overflow-hidden">
            <div className="flex border-b border-slate-800 overflow-x-auto">
              {[
                { id: 'oracle', label: 'Resolution & Oracle' },
                { id: 'trades', label: `Recent Trades (${trades.length})` },
                { id: 'holders', label: 'Top Holders' },
                { id: 'liquidity', label: 'Pool & Liquidity' },
              ].map((t) => (
                <button
                  key={t.id}
                  onClick={() => setTab(t.id as any)}
                  className={`px-5 py-3.5 text-xs font-bold whitespace-nowrap border-b-2 transition cursor-pointer ${
                    tab === t.id
                      ? 'border-emerald-400 text-white bg-slate-900/40'
                      : 'border-transparent text-slate-400 hover:text-slate-200'
                  }`}
                >
                  {t.label}
                </button>
              ))}
            </div>

            <div className="p-5">
              {tab === 'oracle' && (
                <OracleStepper
                  market={market}
                  wallet={wallet}
                  onConnectWallet={onConnectWallet}
                  onUpdated={(msg, tx) => {
                    onNotify(msg, tx);
                    loadData();
                  }}
                />
              )}

              {tab === 'trades' && (
                <div className="overflow-x-auto">
                  {trades.length === 0 ? (
                    <p className="text-xs text-slate-500 py-4 text-center">No trades yet.</p>
                  ) : (
                    <table className="w-full text-xs text-left">
                      <thead className="text-slate-500 border-b border-slate-800">
                        <tr>
                          <th className="py-2 font-semibold">Action</th>
                          <th className="py-2 font-semibold">Trader</th>
                          <th className="py-2 font-semibold text-right">Amount</th>
                          <th className="py-2 font-semibold text-right">Shares</th>
                          <th className="py-2 font-semibold text-right">YES After</th>
                          <th className="py-2 font-semibold text-right">Time</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-800/60 font-mono">
                        {trades.map((tr) => (
                          <tr key={tr.id} className="hover:bg-slate-900/40">
                            <td className="py-2.5">
                              <span
                                className={`inline-flex rounded px-1.5 py-0.5 text-[10px] font-bold ${
                                  tr.side === 'YES'
                                    ? 'bg-emerald-500/15 text-emerald-300'
                                    : 'bg-rose-500/15 text-rose-300'
                                }`}
                              >
                                {tr.action} {tr.side}
                              </span>
                            </td>
                            <td className="py-2.5 text-slate-300">{shortAddr(tr.trader)}</td>
                            <td className="py-2.5 text-right text-white">{formatGnot(tr.collateral)}</td>
                            <td className="py-2.5 text-right text-slate-300">{formatShares(tr.shares)}</td>
                            <td className="py-2.5 text-right text-emerald-400">{formatPct(tr.yes_price_bps)}</td>
                            <td className="py-2.5 text-right text-slate-500">{formatRelativeTime(tr.timestamp)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  )}
                </div>
              )}

              {tab === 'holders' && (
                <div className="space-y-2">
                  <div className="flex items-center gap-1.5 text-xs text-slate-400 mb-3">
                    <Users className="w-3.5 h-3.5" /> Largest open outcome positions on-chain
                  </div>
                  {(market.top_holders || []).length === 0 ? (
                    <p className="text-xs text-slate-500">No active share holders.</p>
                  ) : (
                    (market.top_holders || []).map((h, i) => (
                      <div
                        key={`${h.address}-${h.side}-${i}`}
                        className="flex items-center justify-between rounded-xl bg-slate-900/60 border border-slate-800/80 px-3.5 py-2.5 text-xs font-mono"
                      >
                        <div className="flex items-center gap-2.5">
                          <span className="text-slate-500 w-4">#{i + 1}</span>
                          <span className="text-slate-200">{shortAddr(h.address)}</span>
                        </div>
                        <div className="flex items-center gap-3">
                          <span
                            className={`px-2 py-0.5 rounded text-[10px] font-bold ${
                              h.side === 'YES' ? 'bg-emerald-500/15 text-emerald-300' : 'bg-rose-500/15 text-rose-300'
                            }`}
                          >
                            {h.side}
                          </span>
                          <span className="text-white font-semibold">{formatShares(h.shares)}</span>
                        </div>
                      </div>
                    ))
                  )}
                </div>
              )}

              {tab === 'liquidity' && (
                <div className="space-y-4">
                  <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 text-xs">
                    <div className="rounded-xl bg-slate-900/70 border border-slate-800 p-3">
                      <div className="text-slate-400">YES Reserve</div>
                      <div className="mt-1 font-mono font-bold text-emerald-400">{formatShares(market.yes_reserve)}</div>
                    </div>
                    <div className="rounded-xl bg-slate-900/70 border border-slate-800 p-3">
                      <div className="text-slate-400">NO Reserve</div>
                      <div className="mt-1 font-mono font-bold text-rose-400">{formatShares(market.no_reserve)}</div>
                    </div>
                    <div className="rounded-xl bg-slate-900/70 border border-slate-800 p-3">
                      <div className="text-slate-400">LP Fee Rate</div>
                      <div className="mt-1 font-mono font-bold text-white">{(market.fee_bps / 100).toFixed(2)}%</div>
                    </div>
                    <div className="rounded-xl bg-slate-900/70 border border-slate-800 p-3">
                      <div className="text-slate-400">Cumulative LP Fees</div>
                      <div className="mt-1 font-mono font-bold text-sky-400">{formatGnot(market.total_fees, 2)}</div>
                    </div>
                  </div>
                  <div className="rounded-xl bg-slate-900/50 border border-slate-800 p-4 text-xs text-slate-300 space-y-1.5">
                    <div className="flex items-center gap-1.5 font-semibold text-white">
                      <Droplets className="w-4 h-4 text-sky-400" />
                      How FPMM Liquidity Works
                    </div>
                    <p className="text-slate-400 leading-relaxed">
                      100% of trading fees ({(market.fee_bps / 100).toFixed(2)}%) accrue directly to LP share holders in an isolated fee vault via an O(1) accumulator. LPs can claim accrued fees anytime or remove liquidity even if trading is paused.
                    </p>
                    <p className="text-slate-500 font-mono pt-1">
                      Created by {shortAddr(market.creator)} · Closes {formatDateTime(market.close_time)}
                    </p>
                  </div>
                </div>
              )}
            </div>
          </div>
        </div>

        {/* Sticky Right Trade Console */}
        <div className="lg:col-span-4">
          <TradeTicket
            market={market}
            wallet={wallet}
            position={userPos}
            onConnectWallet={onConnectWallet}
            onTradeComplete={(msg, tx) => {
              onNotify(msg, tx);
              loadData();
            }}
          />
          {userPos && (userPos.yes_shares > 0 || userPos.no_shares > 0) && market.status === 'OPEN' && (
            <div className="mt-3 rounded-2xl border border-slate-800/80 bg-[#0D121D] p-4 text-xs space-y-2">
              <div className="flex items-center justify-between font-semibold text-slate-300">
                <span className="flex items-center gap-1.5">
                  <CheckCircle2 className="w-3.5 h-3.5 text-emerald-400" /> Your Position
                </span>
                <span className="font-mono text-white">Est. Exit {formatGnot(userPos.estimated_value)}</span>
              </div>
              <div className="flex justify-between text-slate-400 font-mono">
                <span>YES: {formatShares(userPos.yes_shares)} · NO: {formatShares(userPos.no_shares)}</span>
                <span className={userPos.unrealized_pnl >= 0 ? 'text-emerald-400' : 'text-rose-400'}>
                  {userPos.unrealized_pnl >= 0 ? '+' : ''}
                  {formatGnot(userPos.unrealized_pnl)}
                </span>
              </div>
            </div>
          )}
        </div>
      </div>

      {showSolvency && <SolvencyModal market={market} onClose={() => setShowSolvency(false)} />}
    </div>
  );
}
