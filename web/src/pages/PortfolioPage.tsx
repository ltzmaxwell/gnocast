import { useState } from 'react';
import { Award, Loader2, Wallet } from 'lucide-react';
import type { PortfolioResponse, WalletSession } from '../lib/types';
import { api } from '../lib/api';
import { adenaTx } from '../lib/adena';
import { formatGnot, formatPct, formatRelativeTime, formatShares, shortAddr } from '../lib/format';

interface PortfolioPageProps {
  wallet: WalletSession | null;
  portfolio: PortfolioResponse | null;
  onConnectWallet: () => void;
  onSelectMarket: (id: string) => void;
  onNotify: (msg: string, txHash?: string) => void;
}

export function PortfolioPage({
  wallet,
  portfolio,
  onConnectWallet,
  onSelectMarket,
  onNotify,
}: PortfolioPageProps) {
  const [claimingId, setClaimingId] = useState<string | null>(null);

  if (!wallet) {
    return (
      <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-12 text-center space-y-4">
        <Wallet className="w-10 h-10 text-emerald-400 mx-auto" />
        <h2 className="text-xl font-bold text-white">Connect Wallet to View Portfolio</h2>
        <p className="text-sm text-slate-400 max-w-md mx-auto">
          Track live FPMM mark-to-market exit values, unrealized PnL, LP fee earnings, and one-click winning redemptions.
        </p>
        <button
          onClick={onConnectWallet}
          className="px-5 py-2.5 rounded-xl bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-bold text-sm cursor-pointer"
        >
          Connect Adena / Demo Wallet
        </button>
      </div>
    );
  }

  const handleClaim = async (marketId: string) => {
    setClaimingId(marketId);
    try {
      let txHash = '';
      if (wallet.kind === 'adena') {
        txHash = await adenaTx.redeem(wallet.address, marketId);
      } else {
        const res = await api.demoRedeem({ market_id: marketId, user: wallet.address });
        txHash = res.tx_hash;
      }
      onNotify(`Claimed winning payout from ${marketId}`, txHash);
    } catch (e: any) {
      onNotify(`Claim error: ${e.message}`);
    } finally {
      setClaimingId(null);
    }
  };

  const pf = portfolio;
  const totalPnl = (pf?.unrealized_pnl || 0) + (pf?.realized_pnl || 0);

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h1 className="text-2xl font-extrabold text-white">Portfolio</h1>
          <p className="text-xs font-mono text-slate-400 mt-0.5">{wallet.address}</p>
        </div>
        <span className="rounded-xl bg-slate-900 border border-slate-800 px-3 py-1.5 text-xs font-mono text-slate-300">
          {wallet.kind === 'adena' ? `Adena · ${wallet.chainId}` : 'Interactive Demo Account'}
        </span>
      </div>

      {/* KPI Row */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
        <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-4">
          <div className="text-xs text-slate-400">Mark-to-Market Value</div>
          <div className="mt-1.5 text-xl font-extrabold text-white font-mono tabular-nums">
            {formatGnot(pf?.total_value || 0)}
          </div>
        </div>
        <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-4">
          <div className="text-xs text-slate-400">Net PnL (Realized + Unrealized)</div>
          <div
            className={`mt-1.5 text-xl font-extrabold font-mono tabular-nums ${
              totalPnl >= 0 ? 'text-emerald-400' : 'text-rose-400'
            }`}
          >
            {totalPnl >= 0 ? '+' : ''}
            {formatGnot(totalPnl)}
          </div>
        </div>
        <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-4">
          <div className="text-xs text-slate-400">Active Positions</div>
          <div className="mt-1.5 text-xl font-extrabold text-white font-mono tabular-nums">
            {pf?.positions.length || 0}
          </div>
        </div>
        <div className="rounded-2xl border border-emerald-500/30 bg-emerald-500/10 p-4">
          <div className="text-xs text-emerald-300 flex items-center gap-1">
            <Award className="w-3.5 h-3.5" /> Claimable Winnings
          </div>
          <div className="mt-1.5 text-xl font-extrabold text-emerald-400 font-mono tabular-nums">
            {formatGnot(pf?.total_claimable || 0)}
          </div>
        </div>
      </div>

      {/* Positions Table */}
      <div className="rounded-2xl border border-slate-800 bg-[#0D121D] overflow-hidden">
        <div className="px-5 py-3.5 border-b border-slate-800 font-bold text-sm text-white">
          Open & Resolved Positions
        </div>
        {!pf || pf.positions.length === 0 ? (
          <div className="p-8 text-center text-sm text-slate-500">No positions yet. Explore markets to place a trade.</div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-xs text-left">
              <thead className="text-slate-500 border-b border-slate-800">
                <tr>
                  <th className="px-5 py-3 font-semibold">Market</th>
                  <th className="px-4 py-3 font-semibold text-right">YES / NO Shares</th>
                  <th className="px-4 py-3 font-semibold text-right">LP Shares</th>
                  <th className="px-4 py-3 font-semibold text-right">Spot YES</th>
                  <th className="px-4 py-3 font-semibold text-right">Est. Value</th>
                  <th className="px-5 py-3 font-semibold text-right">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/70">
                {pf.positions.map((pos) => (
                  <tr key={pos.market_id} className="hover:bg-slate-900/50">
                    <td className="px-5 py-3.5 max-w-sm">
                      <button
                        onClick={() => onSelectMarket(pos.market_id)}
                        className="text-left font-semibold text-slate-100 hover:text-emerald-300 cursor-pointer line-clamp-1"
                      >
                        {pos.question || pos.market_id}
                      </button>
                      <div className="text-[11px] font-mono text-slate-500 mt-0.5">
                        {pos.market_id} · {pos.market_status === 'RESOLVED' ? `Resolved ${pos.final_outcome}` : 'OPEN'}
                      </div>
                    </td>
                    <td className="px-4 py-3.5 text-right font-mono">
                      {pos.yes_shares > 0 && <span className="text-emerald-400 mr-2">{formatShares(pos.yes_shares)} Y</span>}
                      {pos.no_shares > 0 && <span className="text-rose-400">{formatShares(pos.no_shares)} N</span>}
                      {pos.yes_shares === 0 && pos.no_shares === 0 && <span className="text-slate-600">—</span>}
                    </td>
                    <td className="px-4 py-3.5 text-right font-mono text-sky-400">
                      {pos.lp_shares > 0 ? formatShares(pos.lp_shares) : '—'}
                    </td>
                    <td className="px-4 py-3.5 text-right font-mono text-slate-300">
                      {formatPct(pos.yes_price_bps || 5000)}
                    </td>
                    <td className="px-4 py-3.5 text-right font-mono font-bold text-white">
                      {formatGnot(pos.estimated_value)}
                    </td>
                    <td className="px-5 py-3.5 text-right">
                      {pos.claimable > 0 ? (
                        <button
                          onClick={() => handleClaim(pos.market_id)}
                          disabled={claimingId === pos.market_id}
                          className="px-3 py-1.5 rounded-lg bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-bold text-xs cursor-pointer inline-flex items-center gap-1"
                        >
                          {claimingId === pos.market_id && <Loader2 className="w-3 h-3 animate-spin" />}
                          Claim {formatGnot(pos.claimable, 1)}
                        </button>
                      ) : (
                        <button
                          onClick={() => onSelectMarket(pos.market_id)}
                          className="px-3 py-1.5 rounded-lg bg-slate-800 hover:bg-slate-700 text-slate-200 font-semibold text-xs cursor-pointer"
                        >
                          Manage
                        </button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Recent Trades */}
      {pf && pf.recent_trades.length > 0 && (
        <div className="rounded-2xl border border-slate-800 bg-[#0D121D] overflow-hidden">
          <div className="px-5 py-3.5 border-b border-slate-800 font-bold text-sm text-white">Recent Trade History</div>
          <div className="overflow-x-auto">
            <table className="w-full text-xs text-left font-mono">
              <thead className="text-slate-500 border-b border-slate-800">
                <tr>
                  <th className="px-5 py-2.5">Market</th>
                  <th className="px-4 py-2.5">Side</th>
                  <th className="px-4 py-2.5 text-right">Collateral</th>
                  <th className="px-4 py-2.5 text-right">Shares</th>
                  <th className="px-5 py-2.5 text-right">When</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/60">
                {pf.recent_trades.map((tr) => (
                  <tr key={tr.id} className="hover:bg-slate-900/40">
                    <td className="px-5 py-2.5">
                      <button
                        onClick={() => onSelectMarket(tr.market_id)}
                        className="text-sky-400 hover:text-sky-300 cursor-pointer"
                      >
                        {tr.market_id}
                      </button>
                    </td>
                    <td className="px-4 py-2.5">
                      <span className={tr.side === 'YES' ? 'text-emerald-400 font-bold' : 'text-rose-400 font-bold'}>
                        {tr.action} {tr.side}
                      </span>
                    </td>
                    <td className="px-4 py-2.5 text-right text-white">{formatGnot(tr.collateral)}</td>
                    <td className="px-4 py-2.5 text-right text-slate-300">{formatShares(tr.shares)}</td>
                    <td className="px-5 py-2.5 text-right text-slate-500">
                      {shortAddr(tr.tx_hash)} · {formatRelativeTime(tr.timestamp)}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </div>
  );
}
