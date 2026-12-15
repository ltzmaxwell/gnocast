import { CheckCircle2, ExternalLink, Lock, X } from 'lucide-react';
import type { MarketView } from '../lib/types';
import { formatGnot, gnowebMarketUrl, gnowebOracleUrl } from '../lib/format';

interface SolvencyModalProps {
  market: MarketView;
  onClose: () => void;
}

export function SolvencyModal({ market, onClose }: SolvencyModalProps) {
  const totY = market.yes_reserve + market.total_user_yes;
  const totN = market.no_reserve + market.total_user_no;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 backdrop-blur-sm p-4">
      <div className="w-full max-w-lg rounded-2xl border border-slate-800 bg-[#0D121D] p-6 shadow-2xl">
        <div className="flex items-center justify-between mb-4">
          <div className="flex items-center gap-2">
            <Lock className="w-5 h-5 text-emerald-400" />
            <h3 className="text-lg font-bold text-white">Live Vault Solvency & Math</h3>
          </div>
          <button onClick={onClose} className="text-slate-400 hover:text-white cursor-pointer">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="rounded-xl bg-emerald-500/10 border border-emerald-500/30 p-3.5 mb-4 flex items-center gap-3">
          <CheckCircle2 className="w-5 h-5 text-emerald-400 shrink-0" />
          <div className="text-xs text-emerald-200">
            <div className="font-bold text-sm">
              Invariant Status: {market.solvency_ok ? '100% SOLVENT (PASS)' : 'CHECK REQUIRED'}
            </div>
            <p className="text-emerald-300/80 mt-0.5">
              Every 1 YES + 1 NO complete set is backed 1:1 by native ugnot locked in{' '}
              <span className="font-mono">r/ltzmaxwell/gnocast/markets</span>.
            </p>
          </div>
        </div>

        <div className="rounded-xl bg-slate-950 border border-slate-800 p-4 font-mono text-xs space-y-2.5 mb-4">
          <div className="flex justify-between">
            <span className="text-slate-400">Vault Collateral</span>
            <span className="text-white font-semibold">{market.collateral.toLocaleString()} ugnot</span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">Pool YES + User YES</span>
            <span className="text-emerald-400">{totY.toLocaleString()} shares</span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">Pool NO + User NO</span>
            <span className="text-rose-400">{totN.toLocaleString()} shares</span>
          </div>
          <div className="border-t border-slate-800 pt-2 flex justify-between">
            <span className="text-slate-400">Isolated LP Fee Pool</span>
            <span className="text-sky-400">{formatGnot(market.lp_fee_pool, 3)}</span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">Pricing Engine</span>
            <span className="text-slate-300">128-bit exact FPMM (k&#39; ≥ k)</span>
          </div>
        </div>

        <div className="flex gap-2.5 text-xs">
          <a
            href={gnowebMarketUrl(market.id)}
            target="_blank"
            rel="noreferrer"
            className="flex-1 py-2.5 rounded-xl bg-slate-800 hover:bg-slate-700 text-white font-semibold flex items-center justify-center gap-1.5"
          >
            Inspect Market on gnoweb <ExternalLink className="w-3.5 h-3.5" />
          </a>
          <a
            href={gnowebOracleUrl(market.id)}
            target="_blank"
            rel="noreferrer"
            className="flex-1 py-2.5 rounded-xl bg-slate-800 hover:bg-slate-700 text-white font-semibold flex items-center justify-center gap-1.5"
          >
            Inspect Oracle Case <ExternalLink className="w-3.5 h-3.5" />
          </a>
        </div>
      </div>
    </div>
  );
}
