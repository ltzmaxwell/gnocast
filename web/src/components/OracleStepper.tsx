import { useEffect, useState } from 'react';
import {
  Check,
  CheckCircle2,
  Clock,
  Copy,
  Cpu,
  Download,
  ExternalLink,
  Gavel,
  Loader2,
  Scale,
  ShieldAlert,
  ShieldCheck,
} from 'lucide-react';
import type { AIReceipt, MarketView, WalletSession } from '../lib/types';
import { api } from '../lib/api';
import { adenaTx } from '../lib/adena';
import { formatCountdown, formatDateTime, formatGnot, formatPct, gnowebOracleUrl, shortAddr } from '../lib/format';

interface OracleStepperProps {
  market: MarketView;
  wallet: WalletSession | null;
  onConnectWallet: () => void;
  onUpdated: (msg: string, txHash?: string) => void;
}

export function OracleStepper({ market, wallet, onConnectWallet, onUpdated }: OracleStepperProps) {
  const { oracle } = market;
  const [actionOpen, setActionOpen] = useState<'PROPOSE' | 'DISPUTE' | null>(null);
  const [outcome, setOutcome] = useState<'YES' | 'NO' | 'INVALID'>('YES');
  const [evidenceUrl, setEvidenceUrl] = useState('');
  const [evidenceHash, setEvidenceHash] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [receipt, setReceipt] = useState<AIReceipt | null>(null);
  const [copiedField, setCopiedField] = useState<string>('');

  const isAionProposal = (oracle.evidence_hash || '').startsWith('aion:');

  useEffect(() => {
    if (!oracle.proposer) {
      setReceipt(null);
      return;
    }
    let cancelled = false;
    api
      .getReceipt(market.id)
      .then((r) => {
        if (!cancelled) setReceipt(r);
      })
      .catch(() => {
        if (!cancelled) setReceipt(null);
      });
    return () => {
      cancelled = true;
    };
  }, [market.id, oracle.proposer, oracle.evidence_hash]);

  const copyText = (key: string, val: string) => {
    navigator.clipboard?.writeText(val).catch(() => {});
    setCopiedField(key);
    setTimeout(() => setCopiedField(''), 1800);
  };

  const downloadReceipt = () => {
    if (!receipt) return;
    const blob = new Blob([JSON.stringify(receipt, null, 2)], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `gnocast-aion-receipt-${receipt.market_id}.json`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const now = Math.floor(Date.now() / 1000);
  const tradingEnded = now >= market.close_time;

  const steps = [
    { key: 'TRADING', label: 'Trading Open', done: tradingEnded || oracle.status !== 'WAITING' },
    { key: 'PROPOSED', label: 'Outcome Proposed', done: oracle.status === 'PROPOSED' || oracle.status === 'DISPUTED' || oracle.status === 'RESOLVED' },
    { key: 'DISPUTED', label: 'Challenge / Council', done: oracle.status === 'DISPUTED' || oracle.status === 'RESOLVED' },
    { key: 'RESOLVED', label: 'Finalized', done: oracle.status === 'RESOLVED' },
  ];

  const handleSubmitOracle = async () => {
    if (!wallet) {
      onConnectWallet();
      return;
    }
    if (!evidenceUrl.trim()) {
      setErr('Provide a public evidence URL or verifiable source reference.');
      return;
    }
    setBusy(true);
    setErr('');
    try {
      let txHash = '';
      if (actionOpen === 'PROPOSE') {
        if (wallet.kind === 'adena') {
          txHash = await adenaTx.proposeOutcome(
            wallet.address,
            market.id,
            outcome,
            evidenceUrl.trim(),
            evidenceHash.trim(),
            oracle.bond_amount,
          );
        } else {
          const r = await api.demoPropose({
            market_id: market.id,
            proposer: wallet.address,
            outcome,
            evidence_url: evidenceUrl.trim(),
            evidence_hash: evidenceHash.trim() || 'sha256:user-evidence',
          });
          txHash = r.tx_hash;
        }
        onUpdated(`Proposed ${outcome} with ${formatGnot(oracle.bond_amount)} bond`, txHash);
      } else if (actionOpen === 'DISPUTE') {
        if (wallet.kind === 'adena') {
          txHash = await adenaTx.disputeOutcome(
            wallet.address,
            market.id,
            outcome,
            evidenceUrl.trim(),
            evidenceHash.trim(),
            oracle.bond_amount,
          );
        } else {
          const r = await api.demoDispute({
            market_id: market.id,
            challenger: wallet.address,
            counter_outcome: outcome,
            counter_evidence: evidenceUrl.trim(),
          });
          txHash = r.tx_hash;
        }
        onUpdated(`Disputed proposal -> escalated to Arbiter Council`, txHash);
      }
      setActionOpen(null);
      setEvidenceUrl('');
      setEvidenceHash('');
    } catch (e: any) {
      setErr(e.message || 'Oracle transaction failed');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-5">
      {/* Rubric */}
      <div className="rounded-xl bg-slate-900/70 border border-slate-800 p-4">
        <div className="flex items-center justify-between mb-2">
          <h4 className="text-xs font-bold uppercase tracking-wider text-slate-400">Resolution Rubric</h4>
          <a
            href={gnowebOracleUrl(market.id)}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-1 text-xs text-emerald-400 hover:text-emerald-300"
          >
            Oracle Realm <ExternalLink className="w-3 h-3" />
          </a>
        </div>
        <p className="text-sm text-slate-200 leading-relaxed">{market.rubric}</p>
        <div className="mt-3 flex flex-wrap gap-4 text-xs text-slate-400 font-mono">
          <span>Bond: {formatGnot(oracle.bond_amount, 0)}</span>
          <span>Challenge Window: {Math.round(oracle.challenge_window / 3600)}h</span>
          <span>Liveness Failsafe: 7d → INVALID (50/50)</span>
        </div>
      </div>

      {/* Stepper */}
      <div className="grid grid-cols-4 gap-2">
        {steps.map((st, idx) => (
          <div
            key={st.key}
            className={`rounded-xl border p-3 ${
              st.done
                ? 'border-emerald-500/40 bg-emerald-500/10'
                : 'border-slate-800 bg-slate-900/50'
            }`}
          >
            <div className="flex items-center gap-1.5 text-xs font-semibold">
              {st.done ? (
                <CheckCircle2 className="w-3.5 h-3.5 text-emerald-400 shrink-0" />
              ) : (
                <Clock className="w-3.5 h-3.5 text-slate-500 shrink-0" />
              )}
              <span className={st.done ? 'text-emerald-200' : 'text-slate-400'}>
                {idx + 1}. {st.label}
              </span>
            </div>
          </div>
        ))}
      </div>

      {/* Aion Verifiable AI Proposal Card (when backed by deterministic aion-judge-worker receipt) */}
      {(receipt || isAionProposal) && oracle.proposer && (
        <div className="rounded-xl border border-violet-500/40 bg-gradient-to-br from-violet-500/10 via-slate-900/80 to-sky-500/5 p-4 space-y-3.5">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="flex items-center gap-2">
              <div className="w-7 h-7 rounded-lg bg-violet-500/20 border border-violet-400/30 flex items-center justify-center">
                <Cpu className="w-4 h-4 text-violet-300" />
              </div>
              <div>
                <div className="text-xs font-bold text-white flex items-center gap-2">
                  Aion Verifiable AI Proposal
                  <span className="px-1.5 py-0.5 rounded bg-emerald-500/20 text-emerald-300 text-[10px] font-mono">
                    {receipt?.verdict || oracle.proposed_outcome}
                  </span>
                </div>
                <div className="text-[11px] text-slate-400 font-mono">
                  {receipt ? `${receipt.model_id} · ${receipt.exec_spec}` : 'Deterministic Zero-GC Worker'}
                </div>
              </div>
            </div>

            {receipt && (
              <div className="flex items-center gap-2">
                <span className="inline-flex items-center gap-1 rounded-md bg-emerald-500/10 border border-emerald-500/30 px-2 py-0.5 text-[10px] font-mono text-emerald-300">
                  <ShieldCheck className="w-3 h-3" />
                  {receipt.injection_detected === 0 ? 'INJECTION CHECK: CLEAN' : 'INJECTION FLAGGED'}
                </span>
                <button
                  onClick={downloadReceipt}
                  className="inline-flex items-center gap-1 rounded-lg bg-slate-800 hover:bg-slate-700 px-2.5 py-1 text-[11px] font-semibold text-slate-200 cursor-pointer"
                >
                  <Download className="w-3 h-3" /> Receipt JSON
                </button>
              </div>
            )}
          </div>

          {receipt && (
            <>
              {/* Logit Confidence Bar */}
              <div className="space-y-1.5">
                <div className="flex justify-between text-[11px] font-mono">
                  <span className="text-emerald-300">YES Logit Score: {formatPct(receipt.yes_score)}</span>
                  <span className="text-slate-400">Confidence: {formatPct(receipt.confidence_bps)}</span>
                  <span className="text-rose-300">NO Logit Score: {formatPct(receipt.no_score)}</span>
                </div>
                <div className="h-1.5 rounded-full bg-rose-500/30 overflow-hidden">
                  <div
                    className="h-full bg-emerald-400 rounded-full"
                    style={{ width: `${Math.max(2, Math.min(98, receipt.yes_score / 100))}%` }}
                  />
                </div>
              </div>

              {/* Frozen Evidence Snapshot */}
              <div className="rounded-lg bg-slate-950/80 border border-slate-800 p-3 space-y-1.5 text-xs">
                <div className="flex items-center justify-between text-[11px] text-slate-400">
                  <span className="font-semibold text-slate-300">Frozen Evidence Snapshot</span>
                  <span className="font-mono text-slate-500">{receipt.evidence_sha256.slice(0, 24)}…</span>
                </div>
                <p className="text-slate-300 leading-relaxed">{receipt.evidence_text}</p>
                <div className="text-[11px] text-sky-400 break-all">Source: {receipt.evidence_source}</div>
              </div>

              {/* Cryptographic Commitment Fields */}
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2 text-[11px] font-mono">
                <div className="rounded-lg bg-slate-950/70 border border-slate-800/80 px-3 py-2 flex items-center justify-between gap-2">
                  <span className="text-slate-400 truncate">
                    Trace Root: <span className="text-violet-300">{receipt.trace_root.slice(0, 18)}…</span>
                  </span>
                  <button
                    onClick={() => copyText('trace', receipt.trace_root)}
                    className="text-slate-400 hover:text-white cursor-pointer shrink-0"
                    title="Copy 28-layer Merkle Trace Root"
                  >
                    {copiedField === 'trace' ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <Copy className="w-3.5 h-3.5" />}
                  </button>
                </div>
                <div className="rounded-lg bg-slate-950/70 border border-slate-800/80 px-3 py-2 flex items-center justify-between gap-2">
                  <span className="text-slate-400 truncate">
                    Model Hash: <span className="text-slate-200">{receipt.model_hash}</span>
                  </span>
                  <button
                    onClick={() => copyText('cmd', receipt.reverify_cmd)}
                    className="inline-flex items-center gap-1 text-violet-300 hover:text-violet-200 cursor-pointer shrink-0"
                    title="Copy local deterministic re-verification command"
                  >
                    {copiedField === 'cmd' ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <Copy className="w-3.5 h-3.5" />}
                    <span>{copiedField === 'cmd' ? 'Copied' : 'Re-Verify CLI'}</span>
                  </button>
                </div>
              </div>
            </>
          )}

          {/* Honest Trust Boundary Note */}
          <div className="rounded-lg bg-violet-950/30 border border-violet-500/20 px-3 py-2 text-[11px] text-slate-300 leading-relaxed">
            <span className="font-semibold text-violet-200">Skin-in-the-Game Guarantee:</span> This proposal is backed by the proposer&#39;s own{' '}
            <span className="font-mono text-white">{formatGnot(oracle.bond_amount, 0)}</span> bond—never blind AI trust. Anyone can re-run the frozen snapshot locally to verify the 28-layer trace root, or dispute within the 24h challenge window to slash 80% of a faulty proposal&#39;s bond.
          </div>
        </div>
      )}

      {/* Active Proposal Card */}
      {oracle.proposer && (
        <div className="rounded-xl border border-slate-800 bg-slate-900/60 p-4 space-y-2 text-sm">
          <div className="flex items-center justify-between">
            <span className="font-semibold text-white flex items-center gap-2">
              <Scale className="w-4 h-4 text-sky-400" />
              Optimistic Proposal: <span className="text-emerald-400 font-bold">{oracle.proposed_outcome}</span>
            </span>
            {oracle.status === 'PROPOSED' && oracle.challenge_deadline && (
              <span className="text-xs font-mono text-amber-300 bg-amber-500/10 border border-amber-500/30 px-2 py-0.5 rounded-md">
                Challenge {formatCountdown(oracle.challenge_deadline)}
              </span>
            )}
          </div>
          <div className="text-xs text-slate-400 space-y-1">
            <div>
              Proposer: <span className="font-mono text-slate-300">{shortAddr(oracle.proposer)}</span> · Bond locked:{' '}
              <span className="font-mono text-slate-300">{formatGnot(oracle.bond_amount, 0)}</span>
            </div>
            <div>
              Evidence:{' '}
              <span className="text-sky-300 break-all">{oracle.evidence_url}</span>
              {oracle.evidence_hash && (
                <span className="font-mono text-slate-500 ml-2 break-all">({oracle.evidence_hash})</span>
              )}
            </div>
          </div>
        </div>
      )}

      {/* Active Dispute Card */}
      {oracle.challenger && (
        <div className="rounded-xl border border-amber-500/40 bg-amber-500/5 p-4 space-y-3 text-sm">
          <div className="flex items-center justify-between">
            <span className="font-semibold text-amber-300 flex items-center gap-2">
              <ShieldAlert className="w-4 h-4" />
              Disputed by {shortAddr(oracle.challenger)} → Counter: {oracle.counter_outcome}
            </span>
            {oracle.dispute_deadline && oracle.status === 'DISPUTED' && (
              <span className="text-xs font-mono text-slate-300">
                7d Failsafe: {formatCountdown(oracle.dispute_deadline)}
              </span>
            )}
          </div>
          <p className="text-xs text-slate-300">Counter-evidence: {oracle.counter_evidence}</p>

          {oracle.arbiter_votes && oracle.arbiter_votes.length > 0 && (
            <div className="border-t border-amber-500/20 pt-2.5 space-y-2">
              <div className="text-xs font-semibold text-slate-300 flex items-center gap-1.5">
                <Gavel className="w-3.5 h-3.5 text-amber-400" />
                Arbiter Council Votes ({oracle.arbiter_votes.length})
              </div>
              {oracle.arbiter_votes.map((v, i) => (
                <div key={i} className="rounded-lg bg-slate-950/70 p-2.5 text-xs border border-slate-800">
                  <div className="flex justify-between mb-1">
                    <span className="font-mono text-slate-300">{shortAddr(v.arbiter)}</span>
                    <span className="font-bold text-emerald-400">Voted {v.vote}</span>
                  </div>
                  <p className="text-slate-400">{v.note}</p>
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {/* Resolution Summary */}
      {oracle.status === 'RESOLVED' && (
        <div className="rounded-xl border border-emerald-500/40 bg-emerald-500/10 p-4 text-sm">
          <div className="font-bold text-emerald-300">
            Finalized: {oracle.final_outcome} ({oracle.resolution_mode || 'RESOLVED'})
          </div>
          {oracle.resolved_at && (
            <div className="text-xs text-slate-400 mt-1">Settled on {formatDateTime(oracle.resolved_at)}</div>
          )}
        </div>
      )}

      {/* Action Buttons */}
      <div className="flex flex-wrap gap-2.5">
        {oracle.status === 'WAITING' && tradingEnded && (
          <button
            onClick={() => {
              setActionOpen('PROPOSE');
              setOutcome('YES');
            }}
            className="px-4 py-2 rounded-xl bg-sky-500 hover:bg-sky-400 text-slate-950 font-semibold text-xs cursor-pointer transition"
          >
            Propose Outcome (Bond {formatGnot(oracle.bond_amount, 0)})
          </button>
        )}
        {oracle.status === 'PROPOSED' && (
          <button
            onClick={() => {
              setActionOpen('DISPUTE');
              setOutcome(oracle.proposed_outcome === 'YES' ? 'NO' : 'YES');
            }}
            className="px-4 py-2 rounded-xl bg-amber-500 hover:bg-amber-400 text-slate-950 font-semibold text-xs cursor-pointer transition"
          >
            Dispute Proposal (Bond {formatGnot(oracle.bond_amount, 0)})
          </button>
        )}
      </div>

      {/* Inline Propose / Dispute Form */}
      {actionOpen && (
        <div className="rounded-xl border border-slate-700 bg-slate-900 p-4 space-y-3">
          <div className="text-sm font-bold text-white">
            {actionOpen === 'PROPOSE' ? 'Submit Optimistic Outcome Proposal' : 'Submit Bonded Dispute Challenge'}
          </div>
          <div className="grid grid-cols-3 gap-2">
            {(['YES', 'NO', 'INVALID'] as const)
              .filter((o) => actionOpen !== 'DISPUTE' || o !== oracle.proposed_outcome)
              .map((o) => (
                <button
                  key={o}
                  onClick={() => setOutcome(o)}
                  className={`py-2 rounded-lg text-xs font-bold border cursor-pointer ${
                    outcome === o
                      ? 'border-emerald-400 bg-emerald-500/20 text-emerald-200'
                      : 'border-slate-700 bg-slate-950 text-slate-400'
                  }`}
                >
                  {o}
                </button>
              ))}
          </div>
          <input
            type="text"
            value={evidenceUrl}
            onChange={(e) => setEvidenceUrl(e.target.value)}
            placeholder="Public evidence URL (e.g. https://gnoscan.io/... or GitHub release)"
            className="w-full rounded-lg bg-slate-950 border border-slate-800 px-3 py-2 text-xs text-white focus:border-emerald-500 focus:outline-none"
          />
          <input
            type="text"
            value={evidenceHash}
            onChange={(e) => setEvidenceHash(e.target.value)}
            placeholder="Optional evidence digest (e.g. sha256:... or aion:...)"
            className="w-full rounded-lg bg-slate-950 border border-slate-800 px-3 py-2 text-xs font-mono text-white focus:border-emerald-500 focus:outline-none"
          />
          {err && <p className="text-xs text-rose-400">{err}</p>}
          <div className="flex gap-2">
            <button
              onClick={handleSubmitOracle}
              disabled={busy}
              className="px-4 py-2 rounded-lg bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-bold text-xs cursor-pointer flex items-center gap-1.5"
            >
              {busy && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              Lock {formatGnot(oracle.bond_amount, 0)} Bond & Submit
            </button>
            <button
              onClick={() => setActionOpen(null)}
              className="px-4 py-2 rounded-lg bg-slate-800 hover:bg-slate-700 text-slate-300 font-semibold text-xs cursor-pointer"
            >
              Cancel
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
