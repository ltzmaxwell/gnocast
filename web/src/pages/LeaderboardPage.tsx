import { useEffect, useState } from 'react';
import { Trophy } from 'lucide-react';
import type { LeaderboardEntry } from '../lib/types';
import { api } from '../lib/api';
import { formatGnot, shortAddr } from '../lib/format';

export function LeaderboardPage() {
  const [entries, setEntries] = useState<LeaderboardEntry[]>([]);

  useEffect(() => {
    api.leaderboard(25).then((res) => setEntries(res.entries || [])).catch(() => {});
  }, []);

  return (
    <div className="space-y-5 max-w-4xl mx-auto">
      <div className="flex items-center gap-3">
        <div className="w-10 h-10 rounded-xl bg-amber-500/15 border border-amber-500/30 flex items-center justify-center">
          <Trophy className="w-5 h-5 text-amber-400" />
        </div>
        <div>
          <h1 className="text-2xl font-extrabold text-white">Trader Leaderboard</h1>
          <p className="text-xs text-slate-400">Ranked by on-chain prediction volume and net PnL across GnoCast markets.</p>
        </div>
      </div>

      <div className="rounded-2xl border border-slate-800 bg-[#0D121D] overflow-hidden">
        <table className="w-full text-xs text-left">
          <thead className="text-slate-500 border-b border-slate-800">
            <tr>
              <th className="px-5 py-3 font-semibold">Rank</th>
              <th className="px-4 py-3 font-semibold">Trader</th>
              <th className="px-4 py-3 font-semibold text-right">Markets</th>
              <th className="px-4 py-3 font-semibold text-right">Trades</th>
              <th className="px-4 py-3 font-semibold text-right">Volume</th>
              <th className="px-5 py-3 font-semibold text-right">Est. Net PnL</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-800/70 font-mono">
            {entries.map((e, i) => (
              <tr key={e.address} className="hover:bg-slate-900/50">
                <td className="px-5 py-3.5 font-bold text-slate-300">
                  {i === 0 ? '🥇 1' : i === 1 ? '🥈 2' : i === 2 ? '🥉 3' : `#${i + 1}`}
                </td>
                <td className="px-4 py-3.5 text-white">{shortAddr(e.address)}</td>
                <td className="px-4 py-3.5 text-right text-slate-300">{e.markets}</td>
                <td className="px-4 py-3.5 text-right text-slate-300">{e.trade_count}</td>
                <td className="px-4 py-3.5 text-right font-bold text-white">{formatGnot(e.total_volume)}</td>
                <td
                  className={`px-5 py-3.5 text-right font-bold ${
                    e.net_pnl >= 0 ? 'text-emerald-400' : 'text-rose-400'
                  }`}
                >
                  {e.net_pnl >= 0 ? '+' : ''}
                  {formatGnot(e.net_pnl)}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}
