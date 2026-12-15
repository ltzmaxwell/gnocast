import { useEffect, useState } from 'react';
import { AlertTriangle, ArrowRightLeft, CheckCircle2, Loader2, ShieldCheck, Sparkles } from 'lucide-react';
import type { FPMMQuote, MarketView, UserPosition, WalletSession } from '../lib/types';
import { api } from '../lib/api';
import { adenaTx } from '../lib/adena';
import { formatCents, formatGnot, formatPct, formatShares, UGNOT_PER_GNOT } from '../lib/format';

interface TradeTicketProps {
  market: MarketView;
  wallet: WalletSession | null;
  position?: UserPosition;
  onConnectWallet: () => void;
  onTradeComplete: (msg: string, txHash?: string) => void;
}

const BUY_PRESETS = [5, 25, 100, 250];
const SLIPPAGE_OPTIONS = [50, 100, 200, 500]; // bps

export function TradeTicket({
  market,
  wallet,
  position,
  onConnectWallet,
  onTradeComplete,
}: TradeTicketProps) {
  const [action, setAction] = useState<'BUY' | 'SELL'>('BUY');
  const [side, setSide] = useState<'YES' | 'NO'>('YES');
  const [inputStr, setInputStr] = useState<string>('25');
  const [slippageBps, setSlippageBps] = useState<number>(100);
  const [quote, setQuote] = useState<FPMMQuote | null>(null);
  const [quoteErr, setQuoteErr] = useState<string>('');
  const [submitting, setSubmitting] = useState(false);

  const isTradingClosed = market.status !== 'OPEN' || Date.now() / 1000 >= market.close_time;
  const heldShares = side === 'YES' ? position?.yes_shares || 0 : position?.no_shares || 0;
  const parsedAmount = Math.floor((parseFloat(inputStr) || 0) * UGNOT_PER_GNOT);

  useEffect(() => {
    if (isTradingClosed || parsedAmount < 1_000) {
      setQuote(null);
      setQuoteErr(parsedAmount > 0 && parsedAmount < 1_000 ? 'Minimum amount is 0.001 GNOT' : '');
      return;
    }
    if (action === 'SELL' && parsedAmount > heldShares) {
      setQuote(null);
      setQuoteErr('Exceeds your held outcome shares');
      return;
    }
    let cancelled = false;
    const timer = setTimeout(async () => {
      try {
        const q = await api.quote(market.id, action, side, parsedAmount);
        if (!cancelled) {
          setQuote(q);
          setQuoteErr('');
        }
      } catch (err: any) {
        if (!cancelled) {
          setQuote(null);
          setQuoteErr(err.message || 'Unable to quote trade');
        }
      }
    }, 120);
    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [market.id, market.yes_reserve, market.no_reserve, action, side, parsedAmount, heldShares, isTradingClosed]);

  const handleSubmit = async () => {
    if (!wallet) {
      onConnectWallet();
      return;
    }
    if (!quote || submitting) return;
    setSubmitting(true);
    try {
      const minOut = Math.max(1, Math.floor((quote.output_amount * (10000 - slippageBps)) / 10000));
      let txHash = '';
      if (wallet.kind === 'adena') {
        if (action === 'BUY') {
          txHash = await adenaTx.buy(wallet.address, market.id, side, parsedAmount, minOut);
        } else {
          txHash = await adenaTx.sell(wallet.address, market.id, side, parsedAmount, minOut);
        }
      } else {
        const res = await api.demoTrade({
          market_id: market.id,
          trader: wallet.address,
          action,
          side,
          amount: parsedAmount,
        });
        txHash = res.tx_hash;
      }
      const desc =
        action === 'BUY'
          ? `Bought ${formatShares(quote.output_amount)} ${side} shares for ${formatGnot(parsedAmount)}`
          : `Sold ${formatShares(parsedAmount)} ${side} shares for ${formatGnot(quote.output_amount)}`;
      onTradeComplete(desc, txHash);
    } catch (err: any) {
      setQuoteErr(err.message || 'Transaction failed');
    } finally {
      setSubmitting(false);
    }
  };

  const handleRedeem = async () => {
    if (!wallet) {
      onConnectWallet();
      return;
    }
    setSubmitting(true);
    try {
      let txHash = '';
      if (wallet.kind === 'adena') {
        txHash = await adenaTx.redeem(wallet.address, market.id);
      } else {
        const res = await api.demoRedeem({ market_id: market.id, user: wallet.address });
        txHash = res.tx_hash;
      }
      onTradeComplete(`Redeemed winning payout from ${market.id}`, txHash);
    } catch (err: any) {
      setQuoteErr(err.message || 'Redeem failed');
    } finally {
      setSubmitting(false);
    }
  };

  if (market.status === 'RESOLVED') {
    const claimable = position?.claimable || 0;
    return (
      <div className="rounded-2xl border border-slate-800/90 bg-[#0D121D] p-5 sticky top-20">
        <div className="flex items-center gap-2 text-emerald-400 font-semibold text-sm mb-2">
          <CheckCircle2 className="w-4 h-4" />
          Market Resolved
        </div>
        <div className="text-2xl font-extrabold text-white mb-1">
          Final Outcome:{' '}
          <span
            className={
              market.final_outcome === 'YES'
                ? 'text-emerald-400'
                : market.final_outcome === 'NO'
                  ? 'text-rose-400'
                  : 'text-amber-400'
            }
          >
            {market.final_outcome}
          </span>
        </div>
        <p className="text-xs text-slate-400 mb-5">
          {market.final_outcome === 'INVALID'
            ? 'All YES and NO shares redeem at 0.50 GNOT each.'
            : `Winning ${market.final_outcome} shares redeem 1:1 for native GNOT from the vault.`}
        </p>

        <div className="rounded-xl bg-slate-900/80 border border-slate-800 p-3.5 mb-4 space-y-2 text-sm">
          <div className="flex justify-between">
            <span className="text-slate-400">Your YES Shares</span>
            <span className="font-mono text-slate-200">{formatShares(position?.yes_shares || 0)}</span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">Your NO Shares</span>
            <span className="font-mono text-slate-200">{formatShares(position?.no_shares || 0)}</span>
          </div>
          <div className="border-t border-slate-800 pt-2 flex justify-between font-semibold">
            <span className="text-slate-300">Claimable Payout</span>
            <span className="font-mono text-emerald-400">{formatGnot(claimable)}</span>
          </div>
        </div>

        <button
          onClick={handleRedeem}
          disabled={submitting || (!!wallet && claimable <= 0)}
          className="w-full py-3 rounded-xl font-semibold text-sm bg-emerald-500 hover:bg-emerald-400 disabled:bg-slate-800 disabled:text-slate-500 text-slate-950 transition cursor-pointer flex items-center justify-center gap-2"
        >
          {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
          {!wallet ? 'Connect Wallet to Claim' : claimable > 0 ? `Claim ${formatGnot(claimable)}` : 'Nothing to Claim'}
        </button>
        {quoteErr && <p className="mt-2 text-xs text-rose-400">{quoteErr}</p>}
      </div>
    );
  }

  const potentialReturn = quote && action === 'BUY' ? quote.output_amount : 0;
  const roiPct =
    quote && action === 'BUY' && parsedAmount > 0
      ? ((potentialReturn - parsedAmount) / parsedAmount) * 100
      : 0;

  return (
    <div className="rounded-2xl border border-slate-800/90 bg-[#0D121D] p-5 sticky top-20 shadow-xl shadow-black/20">
      {/* Buy / Sell tabs */}
      <div className="grid grid-cols-2 rounded-xl bg-slate-900 p-1 border border-slate-800 mb-4">
        {(['BUY', 'SELL'] as const).map((tab) => (
          <button
            key={tab}
            onClick={() => {
              setAction(tab);
              setQuoteErr('');
              if (tab === 'SELL' && heldShares > 0) {
                setInputStr((heldShares / UGNOT_PER_GNOT).toFixed(2));
              } else if (tab === 'BUY') {
                setInputStr('25');
              }
            }}
            className={`py-2 text-xs font-bold tracking-wide rounded-lg transition cursor-pointer ${
              action === tab
                ? 'bg-slate-800 text-white shadow'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            {tab === 'BUY' ? 'Buy Shares' : 'Sell Early'}
          </button>
        ))}
      </div>

      {/* YES / NO Outcome Selector */}
      <div className="grid grid-cols-2 gap-2.5 mb-4">
        <button
          onClick={() => setSide('YES')}
          className={`rounded-xl p-3 border text-left transition cursor-pointer ${
            side === 'YES'
              ? 'border-emerald-500/80 bg-emerald-500/15 ring-1 ring-emerald-500/40'
              : 'border-slate-800 bg-slate-900/60 hover:border-slate-700'
          }`}
        >
          <div className="flex items-center justify-between">
            <span className="text-xs font-bold text-emerald-400">YES</span>
            <span className="text-sm font-extrabold font-mono text-white tabular-nums">
              {formatCents(market.yes_price_bps)}
            </span>
          </div>
          <div className="text-[11px] text-slate-400 mt-1 tabular-nums">
            Held: {formatShares(position?.yes_shares || 0)}
          </div>
        </button>

        <button
          onClick={() => setSide('NO')}
          className={`rounded-xl p-3 border text-left transition cursor-pointer ${
            side === 'NO'
              ? 'border-rose-500/80 bg-rose-500/15 ring-1 ring-rose-500/40'
              : 'border-slate-800 bg-slate-900/60 hover:border-slate-700'
          }`}
        >
          <div className="flex items-center justify-between">
            <span className="text-xs font-bold text-rose-400">NO</span>
            <span className="text-sm font-extrabold font-mono text-white tabular-nums">
              {formatCents(market.no_price_bps)}
            </span>
          </div>
          <div className="text-[11px] text-slate-400 mt-1 tabular-nums">
            Held: {formatShares(position?.no_shares || 0)}
          </div>
        </button>
      </div>

      {/* Amount Input */}
      <div className="mb-3">
        <div className="flex justify-between text-xs text-slate-400 mb-1.5">
          <span>{action === 'BUY' ? 'Amount (GNOT)' : `${side} Shares to Sell`}</span>
          {action === 'SELL' && (
            <button
              onClick={() => setInputStr((heldShares / UGNOT_PER_GNOT).toFixed(4))}
              className="text-emerald-400 hover:text-emerald-300 font-medium cursor-pointer"
            >
              Max: {formatShares(heldShares)}
            </button>
          )}
        </div>
        <div className="relative">
          <input
            type="number"
            min="0"
            step="any"
            value={inputStr}
            onChange={(e) => setInputStr(e.target.value)}
            placeholder="0.00"
            className="w-full rounded-xl bg-slate-950 border border-slate-800 focus:border-emerald-500/70 focus:outline-none px-3.5 py-3 pr-20 text-lg font-bold font-mono text-white tabular-nums"
          />
          <span className="absolute right-3.5 top-1/2 -translate-y-1/2 text-xs font-bold text-slate-400">
            {action === 'BUY' ? 'GNOT' : side}
          </span>
        </div>

        {/* Presets */}
        <div className="grid grid-cols-4 gap-1.5 mt-2">
          {action === 'BUY'
            ? BUY_PRESETS.map((amt) => (
                <button
                  key={amt}
                  onClick={() => setInputStr(String(amt))}
                  className="py-1.5 rounded-lg bg-slate-900 hover:bg-slate-800 border border-slate-800 text-xs font-semibold text-slate-300 transition cursor-pointer"
                >
                  +{amt}
                </button>
              ))
            : [25, 50, 75, 100].map((pct) => (
                <button
                  key={pct}
                  onClick={() => setInputStr((((heldShares * pct) / 100) / UGNOT_PER_GNOT).toFixed(4))}
                  className="py-1.5 rounded-lg bg-slate-900 hover:bg-slate-800 border border-slate-800 text-xs font-semibold text-slate-300 transition cursor-pointer"
                >
                  {pct}%
                </button>
              ))}
        </div>
      </div>

      {/* Live 128-bit FPMM Quote Breakdown */}
      {quote && (
        <div className="rounded-xl bg-slate-900/70 border border-slate-800/90 p-3.5 mb-4 space-y-2 text-xs">
          <div className="flex justify-between">
            <span className="text-slate-400">{action === 'BUY' ? 'Est. Shares Out' : 'Est. GNOT Received'}</span>
            <span className="font-mono font-bold text-white tabular-nums">
              {action === 'BUY' ? `${formatShares(quote.output_amount)} ${side}` : formatGnot(quote.output_amount)}
            </span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">Avg. Execution Price</span>
            <span className="font-mono text-slate-200 tabular-nums">{formatCents(quote.avg_price_bps)}</span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">LP Fee ({(market.fee_bps / 100).toFixed(2)}%)</span>
            <span className="font-mono text-slate-300 tabular-nums">{formatGnot(quote.fee, 3)}</span>
          </div>
          <div className="flex justify-between">
            <span className="text-slate-400">Price Impact</span>
            <span
              className={`font-mono font-semibold tabular-nums ${
                quote.price_impact_bps > 300 ? 'text-amber-400' : 'text-slate-300'
              }`}
            >
              {formatPct(quote.price_impact_bps, 2)}
            </span>
          </div>
          {action === 'BUY' && (
            <div className="border-t border-slate-800 pt-2 flex justify-between items-center">
              <span className="text-slate-300 font-medium flex items-center gap-1">
                <Sparkles className="w-3.5 h-3.5 text-emerald-400" />
                Potential Payout
              </span>
              <span className="font-mono font-bold text-emerald-400 tabular-nums">
                {formatGnot(potentialReturn)} (+{roiPct.toFixed(0)}%)
              </span>
            </div>
          )}
        </div>
      )}

      {/* Slippage Selector */}
      <div className="flex items-center justify-between text-[11px] text-slate-400 mb-4">
        <span className="flex items-center gap-1">
          <ArrowRightLeft className="w-3 h-3" /> Max Slippage
        </span>
        <div className="flex gap-1">
          {SLIPPAGE_OPTIONS.map((bps) => (
            <button
              key={bps}
              onClick={() => setSlippageBps(bps)}
              className={`px-2 py-0.5 rounded-md font-mono cursor-pointer transition ${
                slippageBps === bps
                  ? 'bg-slate-800 text-white font-semibold'
                  : 'text-slate-500 hover:text-slate-300'
              }`}
            >
              {(bps / 100).toFixed(1)}%
            </button>
          ))}
        </div>
      </div>

      {quoteErr && (
        <div className="mb-3 flex items-start gap-2 rounded-xl bg-rose-500/10 border border-rose-500/30 p-2.5 text-xs text-rose-300">
          <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
          <span>{quoteErr}</span>
        </div>
      )}

      <button
        onClick={handleSubmit}
        disabled={isTradingClosed || submitting || (!!wallet && (!quote || !!quoteErr))}
        className={`w-full py-3.5 rounded-xl font-bold text-sm transition cursor-pointer flex items-center justify-center gap-2 ${
          side === 'YES'
            ? 'bg-emerald-500 hover:bg-emerald-400 text-slate-950 disabled:bg-slate-800 disabled:text-slate-500'
            : 'bg-rose-500 hover:bg-rose-400 text-white disabled:bg-slate-800 disabled:text-slate-500'
        }`}
      >
        {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
        {isTradingClosed
          ? 'Trading Window Closed'
          : !wallet
            ? 'Connect Wallet to Trade'
            : action === 'BUY'
              ? `Buy ${side} · ${inputStr || '0'} GNOT`
              : `Sell ${side} · ${inputStr || '0'} Shares`}
      </button>

      <div className="mt-3 flex items-center justify-center gap-1.5 text-[11px] text-slate-500">
        <ShieldCheck className="w-3.5 h-3.5 text-emerald-500/80" />
        <span>
          {wallet?.kind === 'adena'
            ? 'Direct Adena /vm.m_call · 1:1 GNOT vault backed'
            : 'Demo Mode active · Matches on-chain 128-bit FPMM'}
        </span>
      </div>
    </div>
  );
}
