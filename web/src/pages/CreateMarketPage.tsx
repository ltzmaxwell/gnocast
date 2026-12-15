import { useState } from 'react';
import { Loader2, PlusCircle, ShieldCheck } from 'lucide-react';
import type { WalletSession } from '../lib/types';
import { api } from '../lib/api';
import { adenaTx } from '../lib/adena';
import { UGNOT_PER_GNOT } from '../lib/format';

interface CreateMarketPageProps {
  wallet: WalletSession | null;
  onConnectWallet: () => void;
  onCreated: (marketId: string, txHash?: string) => void;
}

const CATEGORIES = ['Gno Ecosystem', 'GovDAO', 'Crypto', 'AI & Tech', 'General'];

export function CreateMarketPage({ wallet, onConnectWallet, onCreated }: CreateMarketPageProps) {
  const [question, setQuestion] = useState('');
  const [rubric, setRubric] = useState('');
  const [category, setCategory] = useState('Gno Ecosystem');
  const [daysOpen, setDaysOpen] = useState(14);
  const [seedGnot, setSeedGnot] = useState(100);
  const [initYesPct, setInitYesPct] = useState(50);
  const [feeBps, setFeeBps] = useState(100);
  const [bondGnot, setBondGnot] = useState(50);
  const [challengeHours, setChallengeHours] = useState(24);
  const [submitting, setSubmitting] = useState(false);
  const [err, setErr] = useState('');

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!wallet) {
      onConnectWallet();
      return;
    }
    if (!question.trim() || !rubric.trim()) {
      setErr('Question and verifiable resolution rubric are both required.');
      return;
    }
    setSubmitting(true);
    setErr('');
    try {
      const closeTime = Math.floor(Date.now() / 1000) + Math.max(1, daysOpen) * 86_400;
      const seedUgnot = Math.floor(seedGnot * UGNOT_PER_GNOT);
      const bondUgnot = Math.floor(bondGnot * UGNOT_PER_GNOT);
      const challengeWindow = Math.max(1, challengeHours) * 3600;
      const initYesBps = Math.round(initYesPct * 100);

      if (wallet.kind === 'adena') {
        const txHash = await adenaTx.createMarket(wallet.address, {
          question: question.trim(),
          rubric: rubric.trim(),
          category,
          closeTime,
          initYesBps,
          feeBps,
          bondAmount: bondUgnot,
          challengeWindow,
          seedUgnot,
        });
        onCreated('', txHash);
      } else {
        const res = await api.demoCreate({
          creator: wallet.address,
          question: question.trim(),
          rubric: rubric.trim(),
          category,
          close_time: closeTime,
          seed: seedUgnot,
          init_yes_bps: initYesBps,
          fee_bps: feeBps,
          bond_amount: bondUgnot,
          challenge_window: challengeWindow,
        });
        onCreated(res.market.id, res.tx_hash);
      }
    } catch (e: any) {
      setErr(e.message || 'Failed to create market');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="max-w-5xl mx-auto grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
      <form
        onSubmit={handleSubmit}
        className="lg:col-span-7 rounded-2xl border border-slate-800 bg-[#0D121D] p-6 space-y-5"
      >
        <div className="flex items-center gap-2.5">
          <PlusCircle className="w-5 h-5 text-emerald-400" />
          <h1 className="text-xl font-extrabold text-white">Create Prediction Market</h1>
        </div>

        <div className="space-y-1.5">
          <label className="text-xs font-semibold text-slate-300">Market Question (Binary YES / NO)</label>
          <input
            type="text"
            maxLength={280}
            value={question}
            onChange={(e) => setQuestion(e.target.value)}
            placeholder="e.g. Will gnoland-1 surpass 500,000 total realm calls in Q1 2027?"
            className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3.5 py-2.5 text-sm text-white focus:border-emerald-500 focus:outline-none"
          />
        </div>

        <div className="space-y-1.5">
          <label className="text-xs font-semibold text-slate-300">Objective Resolution Rubric</label>
          <textarea
            rows={3}
            maxLength={1000}
            value={rubric}
            onChange={(e) => setRubric(e.target.value)}
            placeholder="Specify exact public source, UTC cutoff timestamp, and unambiguous YES / NO / INVALID conditions..."
            className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3.5 py-2.5 text-sm text-white focus:border-emerald-500 focus:outline-none"
          />
        </div>

        <div className="grid grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-semibold text-slate-300">Category</label>
            <select
              value={category}
              onChange={(e) => setCategory(e.target.value)}
              className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3 py-2.5 text-sm text-white focus:outline-none"
            >
              {CATEGORIES.map((c) => (
                <option key={c} value={c}>
                  {c}
                </option>
              ))}
            </select>
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-semibold text-slate-300">Trading Duration (Days)</label>
            <input
              type="number"
              min={1}
              max={365}
              value={daysOpen}
              onChange={(e) => setDaysOpen(Number(e.target.value))}
              className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3.5 py-2.5 text-sm font-mono text-white"
            />
          </div>
        </div>

        <div className="space-y-2">
          <div className="flex justify-between text-xs">
            <span className="font-semibold text-slate-300">Initial Implied YES Odds</span>
            <span className="font-mono font-bold text-emerald-400">
              {initYesPct}% YES / {100 - initYesPct}% NO
            </span>
          </div>
          <input
            type="range"
            min={5}
            max={95}
            value={initYesPct}
            onChange={(e) => setInitYesPct(Number(e.target.value))}
            className="w-full accent-emerald-500 cursor-pointer"
          />
        </div>

        <div className="grid grid-cols-3 gap-3">
          <div className="space-y-1.5">
            <label className="text-xs font-semibold text-slate-300">Seed LP (GNOT)</label>
            <input
              type="number"
              min={1}
              value={seedGnot}
              onChange={(e) => setSeedGnot(Number(e.target.value))}
              className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3 py-2 text-sm font-mono text-white"
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-semibold text-slate-300">LP Fee (bps)</label>
            <input
              type="number"
              min={0}
              max={500}
              value={feeBps}
              onChange={(e) => setFeeBps(Number(e.target.value))}
              className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3 py-2 text-sm font-mono text-white"
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-semibold text-slate-300">Oracle Bond (GNOT)</label>
            <input
              type="number"
              min={1}
              value={bondGnot}
              onChange={(e) => setBondGnot(Number(e.target.value))}
              className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3 py-2 text-sm font-mono text-white"
            />
          </div>
        </div>

        <div className="space-y-1.5">
          <label className="text-xs font-semibold text-slate-300">Challenge Window (Hours)</label>
          <input
            type="number"
            min={1}
            max={336}
            value={challengeHours}
            onChange={(e) => setChallengeHours(Number(e.target.value))}
            className="w-full rounded-xl bg-slate-950 border border-slate-800 px-3 py-2 text-sm font-mono text-white"
          />
        </div>

        {err && <p className="text-xs text-rose-400">{err}</p>}

        <button
          type="submit"
          disabled={submitting}
          className="w-full py-3.5 rounded-xl bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-bold text-sm cursor-pointer flex items-center justify-center gap-2 transition"
        >
          {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
          {wallet ? `Seed ${seedGnot} GNOT & Launch Market` : 'Connect Wallet to Create'}
        </button>
      </form>

      {/* Live Preview Card */}
      <div className="lg:col-span-5 space-y-4">
        <div className="text-xs font-bold uppercase tracking-wider text-slate-400">Live Card Preview</div>
        <div className="rounded-2xl border border-slate-800 bg-[#0D121D] p-5 space-y-4">
          <div className="flex justify-between text-[11px]">
            <span className="bg-slate-900 border border-slate-800 px-2 py-0.5 rounded-md text-slate-300 font-semibold">
              {category}
            </span>
            <span className="font-mono text-slate-500">{daysOpen}d left</span>
          </div>
          <h3 className="text-base font-bold text-white leading-snug">
            {question || 'Your binary prediction question appears here...'}
          </h3>
          <p className="text-xs text-slate-400 line-clamp-3">
            {rubric || 'Add clear, objective resolution criteria so proposers and the Arbiter Council have zero ambiguity.'}
          </p>
          <div className="h-1.5 rounded-full bg-rose-500/35 overflow-hidden">
            <div className="h-full bg-emerald-400" style={{ width: `${initYesPct}%` }} />
          </div>
          <div className="grid grid-cols-2 gap-2 text-xs font-bold font-mono">
            <div className="rounded-xl bg-emerald-500/15 border border-emerald-500/30 py-2 px-3 flex justify-between text-emerald-300">
              <span>YES</span>
              <span>{initYesPct}.0¢</span>
            </div>
            <div className="rounded-xl bg-rose-500/15 border border-rose-500/30 py-2 px-3 flex justify-between text-rose-300">
              <span>NO</span>
              <span>{100 - initYesPct}.0¢</span>
            </div>
          </div>
          <div className="pt-2 border-t border-slate-800 flex items-center justify-between text-[11px] font-mono text-slate-400">
            <span>Seed {seedGnot} GNOT</span>
            <span>LP Fee {(feeBps / 100).toFixed(2)}%</span>
            <span>Bond {bondGnot} GNOT</span>
          </div>
        </div>

        <div className="rounded-xl border border-emerald-500/25 bg-emerald-500/[0.06] p-4 text-xs text-slate-300 space-y-1.5">
          <div className="flex items-center gap-1.5 font-bold text-emerald-300">
            <ShieldCheck className="w-4 h-4" /> Creator Economics
          </div>
          <p className="text-slate-400 leading-relaxed">
            Your initial {seedGnot} GNOT seeds the FPMM pool and mints 100% of initial LP shares to you, earning {(feeBps / 100).toFixed(2)}% on every trade. Any surplus shares from non-50/50 starting odds are credited straight to your wallet.
          </p>
        </div>
      </div>
    </div>
  );
}
