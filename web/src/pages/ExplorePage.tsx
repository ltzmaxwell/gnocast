import { useMemo } from 'react';
import { Flame, Search, ShieldCheck, TrendingUp, Activity, Layers, ArrowUpRight } from 'lucide-react';
import type { HealthResponse, MarketView } from '../lib/types';
import { formatCountdown, formatDeltaBps, formatGnotCompact, formatPct } from '../lib/format';
import { Sparkline } from '../components/Sparkline';

interface ExplorePageProps {
  markets: MarketView[];
  health: HealthResponse | null;
  category: string;
  statusFilter: string;
  sortBy: string;
  search: string;
  onCategory: (c: string) => void;
  onStatusFilter: (s: string) => void;
  onSortBy: (s: string) => void;
  onSearch: (q: string) => void;
  onSelectMarket: (id: string) => void;
}

const CATEGORIES = ['All', 'Gno Ecosystem', 'GovDAO', 'Crypto', 'AI & Tech', 'General'];

export function ExplorePage({
  markets,
  health,
  category,
  statusFilter,
  sortBy,
  search,
  onCategory,
  onStatusFilter,
  onSortBy,
  onSearch,
  onSelectMarket,
}: ExplorePageProps) {
  const featured = useMemo(
    () => markets.find((m) => m.status === 'OPEN' && m.oracle.status === 'WAITING') || markets[0],
    [markets],
  );

  return (
    <div className="space-y-6">
      {/* Protocol KPI Strip */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
        <div className="rounded-2xl border border-slate-800/80 bg-[#0D121D] p-4">
          <div className="flex items-center gap-1.5 text-xs text-slate-400">
            <TrendingUp className="w-3.5 h-3.5 text-emerald-400" />
            Total Volume
          </div>
          <div className="mt-1.5 text-xl font-extrabold text-white font-mono tabular-nums">
            {health ? `${formatGnotCompact(health.total_volume)} GNOT` : '—'}
          </div>
        </div>
        <div className="rounded-2xl border border-slate-800/80 bg-[#0D121D] p-4">
          <div className="flex items-center gap-1.5 text-xs text-slate-400">
            <Layers className="w-3.5 h-3.5 text-sky-400" />
            Vault TVL
          </div>
          <div className="mt-1.5 text-xl font-extrabold text-white font-mono tabular-nums">
            {health ? `${formatGnotCompact(health.total_tvl)} GNOT` : '—'}
          </div>
        </div>
        <div className="rounded-2xl border border-slate-800/80 bg-[#0D121D] p-4">
          <div className="flex items-center gap-1.5 text-xs text-slate-400">
            <Activity className="w-3.5 h-3.5 text-violet-400" />
            Live Markets / Trades
          </div>
          <div className="mt-1.5 text-xl font-extrabold text-white font-mono tabular-nums">
            {health ? `${health.market_count} · ${health.total_trades}` : '—'}
          </div>
        </div>
        <div className="rounded-2xl border border-emerald-500/25 bg-emerald-500/[0.06] p-4">
          <div className="flex items-center gap-1.5 text-xs text-emerald-300">
            <ShieldCheck className="w-3.5 h-3.5 text-emerald-400" />
            1:1 Vault Solvency
          </div>
          <div className="mt-1.5 text-xl font-extrabold text-emerald-400 font-mono tabular-nums">
            100% VERIFIED
          </div>
        </div>
      </div>

      {/* Featured Hero Market */}
      {featured && !search && category === 'All' && statusFilter === 'ALL' && (
        <div
          onClick={() => onSelectMarket(featured.id)}
          className="group relative overflow-hidden rounded-3xl border border-slate-800 bg-gradient-to-br from-[#0F172A] via-[#0D121D] to-[#08151A] p-6 lg:p-7 cursor-pointer hover:border-emerald-500/50 transition"
        >
          <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-6">
            <div className="space-y-3 max-w-2xl">
              <div className="flex items-center gap-2">
                <span className="inline-flex items-center gap-1 rounded-full bg-emerald-500/15 border border-emerald-500/30 px-2.5 py-0.5 text-[11px] font-bold text-emerald-300">
                  <Flame className="w-3 h-3" /> FEATURED MARKET
                </span>
                <span className="text-xs font-medium text-slate-400">{featured.category}</span>
                <span className="text-xs text-slate-600">·</span>
                <span className="text-xs font-mono text-slate-400">{formatCountdown(featured.close_time)}</span>
              </div>
              <h2 className="text-2xl lg:text-3xl font-extrabold tracking-tight text-white group-hover:text-emerald-200 transition">
                {featured.question}
              </h2>
              <p className="text-sm text-slate-400 line-clamp-2">{featured.rubric}</p>
              <div className="flex flex-wrap items-center gap-4 pt-1 text-xs text-slate-400 font-mono">
                <span>Vol: {formatGnotCompact(featured.total_volume)} GNOT</span>
                <span>Liq: {formatGnotCompact(featured.collateral)} GNOT</span>
                <span>{featured.trade_count} trades</span>
              </div>
            </div>

            <div className="flex flex-col items-stretch lg:items-end justify-between gap-3 shrink-0 min-w-[230px]">
              <div className="flex items-center gap-4">
                <div className="text-right">
                  <div className="text-3xl font-extrabold text-emerald-400 tabular-nums">
                    {formatPct(featured.yes_price_bps)}
                  </div>
                  <div className="text-xs text-slate-400">Implied YES</div>
                </div>
                <Sparkline points={featured.sparkline} positive={featured.delta_24h_bps >= 0} width={110} height={38} />
              </div>

              <div className="grid grid-cols-2 gap-2 w-full">
                <span className="py-2.5 px-3 rounded-xl bg-emerald-500/20 border border-emerald-500/40 text-emerald-300 text-xs font-bold text-center">
                  Buy YES {formatPct(featured.yes_price_bps, 0)}
                </span>
                <span className="py-2.5 px-3 rounded-xl bg-rose-500/15 border border-rose-500/35 text-rose-300 text-xs font-bold text-center">
                  Buy NO {formatPct(featured.no_price_bps, 0)}
                </span>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Filter & Search Bar */}
      <div className="flex flex-col md:flex-row gap-3 items-stretch md:items-center justify-between">
        <div className="flex items-center gap-1.5 overflow-x-auto pb-1 md:pb-0">
          {CATEGORIES.map((cat) => (
            <button
              key={cat}
              onClick={() => onCategory(cat)}
              className={`px-3.5 py-1.5 rounded-xl text-xs font-semibold whitespace-nowrap transition cursor-pointer ${
                category === cat
                  ? 'bg-emerald-500 text-slate-950 font-bold'
                  : 'bg-[#0D121D] border border-slate-800 text-slate-300 hover:border-slate-700'
              }`}
            >
              {cat}
            </button>
          ))}
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <div className="relative flex-1 sm:w-56">
            <Search className="w-3.5 h-3.5 text-slate-500 absolute left-3 top-1/2 -translate-y-1/2" />
            <input
              type="text"
              value={search}
              onChange={(e) => onSearch(e.target.value)}
              placeholder="Search markets..."
              className="w-full rounded-xl bg-[#0D121D] border border-slate-800 pl-8 pr-3 py-1.5 text-xs text-white placeholder:text-slate-500 focus:border-emerald-500/60 focus:outline-none"
            />
          </div>

          <select
            value={statusFilter}
            onChange={(e) => onStatusFilter(e.target.value)}
            className="rounded-xl bg-[#0D121D] border border-slate-800 px-3 py-1.5 text-xs text-slate-200 focus:outline-none cursor-pointer"
          >
            <option value="ALL">All Status</option>
            <option value="OPEN">Open</option>
            <option value="RESOLVED">Resolved</option>
          </select>

          <select
            value={sortBy}
            onChange={(e) => onSortBy(e.target.value)}
            className="rounded-xl bg-[#0D121D] border border-slate-800 px-3 py-1.5 text-xs text-slate-200 focus:outline-none cursor-pointer"
          >
            <option value="volume">Top Volume</option>
            <option value="trending">Most Active</option>
            <option value="newest">Newest</option>
            <option value="ending">Ending Soon</option>
          </select>
        </div>
      </div>

      {/* Market Cards Grid */}
      {markets.length === 0 ? (
        <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-12 text-center text-slate-400 text-sm">
          No markets match your filters. Try clearing your search or create a new market!
        </div>
      ) : (
        <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-4">
          {markets.map((m) => {
            const isUp = m.delta_24h_bps >= 0;
            const badge =
              m.status === 'RESOLVED'
                ? { text: `RESOLVED: ${m.final_outcome}`, cls: 'bg-emerald-500/15 text-emerald-300 border-emerald-500/30' }
                : m.oracle.status === 'DISPUTED'
                  ? { text: 'DISPUTED · COUNCIL', cls: 'bg-amber-500/15 text-amber-300 border-amber-500/35' }
                  : m.oracle.status === 'PROPOSED'
                    ? { text: `PROPOSED: ${m.oracle.proposed_outcome}`, cls: 'bg-sky-500/15 text-sky-300 border-sky-500/35' }
                    : null;

            return (
              <div
                key={m.id}
                onClick={() => onSelectMarket(m.id)}
                className="group rounded-2xl border border-slate-800/90 bg-[#0D121D] hover:border-slate-700 hover:bg-[#101725] p-5 flex flex-col justify-between gap-4 transition cursor-pointer"
              >
                <div>
                  <div className="flex items-center justify-between gap-2 mb-2.5">
                    <span className="text-[11px] font-semibold text-slate-400 bg-slate-900 border border-slate-800 px-2 py-0.5 rounded-md">
                      {m.category}
                    </span>
                    {badge ? (
                      <span className={`text-[10px] font-bold px-2 py-0.5 rounded-md border ${badge.cls}`}>
                        {badge.text}
                      </span>
                    ) : (
                      <span className="text-[11px] font-mono text-slate-500">{formatCountdown(m.close_time)}</span>
                    )}
                  </div>

                  <h3 className="text-[15px] font-bold text-slate-100 group-hover:text-white leading-snug line-clamp-2 min-h-[42px]">
                    {m.question}
                  </h3>
                </div>

                {/* Probability bar + Sparkline */}
                <div className="space-y-3">
                  <div className="flex items-end justify-between">
                    <div>
                      <div className="flex items-baseline gap-2">
                        <span className="text-2xl font-extrabold text-emerald-400 tabular-nums">
                          {formatPct(m.yes_price_bps, 0)}
                        </span>
                        <span className="text-xs text-slate-500">YES</span>
                        {m.status === 'OPEN' && (
                          <span
                            className={`text-[11px] font-mono font-semibold ${
                              isUp ? 'text-emerald-400/90' : 'text-rose-400/90'
                            }`}
                          >
                            {formatDeltaBps(m.delta_24h_bps)}
                          </span>
                        )}
                      </div>
                    </div>
                    <Sparkline points={m.sparkline} positive={isUp} width={88} height={28} />
                  </div>

                  {/* Dual outcome bar */}
                  <div className="h-1.5 w-full rounded-full bg-rose-500/35 overflow-hidden">
                    <div
                      className="h-full bg-emerald-400 rounded-full transition-all duration-300"
                      style={{ width: `${Math.max(3, Math.min(97, m.yes_price_bps / 100))}%` }}
                    />
                  </div>

                  {/* Quick YES/NO visual pills */}
                  <div className="grid grid-cols-2 gap-2">
                    <div className="rounded-xl bg-emerald-500/10 group-hover:bg-emerald-500/15 border border-emerald-500/25 py-1.5 px-2.5 flex items-center justify-between text-xs font-bold text-emerald-300 tabular-nums">
                      <span>YES</span>
                      <span>{(m.yes_price_bps / 100).toFixed(1)}¢</span>
                    </div>
                    <div className="rounded-xl bg-rose-500/10 group-hover:bg-rose-500/15 border border-rose-500/25 py-1.5 px-2.5 flex items-center justify-between text-xs font-bold text-rose-300 tabular-nums">
                      <span>NO</span>
                      <span>{(m.no_price_bps / 100).toFixed(1)}¢</span>
                    </div>
                  </div>

                  {/* Footer metadata */}
                  <div className="flex items-center justify-between pt-1 border-t border-slate-800/80 text-[11px] text-slate-500 font-mono">
                    <span>Vol {formatGnotCompact(m.total_volume)} GNOT</span>
                    <span className="inline-flex items-center gap-1 text-slate-400 group-hover:text-emerald-300 transition">
                      Trade <ArrowUpRight className="w-3 h-3" />
                    </span>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
