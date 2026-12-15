export const UGNOT_PER_GNOT = 1_000_000;
export const MARKETS_PKG = 'gno.land/r/ltzmaxwell/gnocast/markets';
export const ORACLE_PKG = 'gno.land/r/ltzmaxwell/gnocast/oracle';
export const DEMO_USER_ADDR = 'g1xnv893735y5ef0we0e8w3empa55lnvkfcmn3qs';

export function formatGnot(ugnot: number, decimals = 2): string {
  const gnot = ugnot / UGNOT_PER_GNOT;
  const abs = Math.abs(gnot);
  if (abs >= 1_000_000) return `${(gnot / 1_000_000).toFixed(2)}M GNOT`;
  if (abs >= 10_000) return `${(gnot / 1_000).toFixed(1)}k GNOT`;
  return `${gnot.toLocaleString('en-US', {
    minimumFractionDigits: decimals,
    maximumFractionDigits: decimals,
  })} GNOT`;
}

export function formatGnotCompact(ugnot: number): string {
  const gnot = ugnot / UGNOT_PER_GNOT;
  const abs = Math.abs(gnot);
  if (abs >= 1_000_000) return `${(gnot / 1_000_000).toFixed(2)}M`;
  if (abs >= 1_000) return `${(gnot / 1_000).toFixed(1)}k`;
  if (abs >= 10) return gnot.toFixed(1);
  return gnot.toFixed(2);
}

export function formatShares(shares: number): string {
  const val = shares / UGNOT_PER_GNOT;
  return val.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

export function formatPct(bps: number, decimals = 1): string {
  return `${(bps / 100).toFixed(decimals)}%`;
}

export function formatCents(bps: number): string {
  return `${(bps / 100).toFixed(1)}¢`;
}

export function formatDeltaBps(bps: number): string {
  const sign = bps > 0 ? '+' : '';
  return `${sign}${(bps / 100).toFixed(1)}%`;
}

export function shortAddr(addr: string): string {
  if (!addr || addr.length < 14) return addr || '—';
  return `${addr.slice(0, 7)}…${addr.slice(-5)}`;
}

export function formatCountdown(unixSec: number): string {
  const diff = unixSec - Math.floor(Date.now() / 1000);
  if (diff <= 0) return 'Ended';
  const days = Math.floor(diff / 86400);
  const hours = Math.floor((diff % 86400) / 3600);
  const mins = Math.floor((diff % 3600) / 60);
  if (days > 0) return `${days}d ${hours}h left`;
  if (hours > 0) return `${hours}h ${mins}m left`;
  return `${mins}m left`;
}

export function formatRelativeTime(unixSec: number): string {
  const diff = Math.floor(Date.now() / 1000) - unixSec;
  if (diff < 60) return 'just now';
  if (diff < 3600) return `${Math.floor(diff / 60)}m ago`;
  if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`;
  return `${Math.floor(diff / 86400)}d ago`;
}

export function formatDateTime(unixSec: number): string {
  return new Date(unixSec * 1000).toLocaleString('en-US', {
    month: 'short',
    day: 'numeric',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export function gnowebMarketUrl(marketId: string): string {
  return `https://gno.land/r/ltzmaxwell/gnocast/markets:${marketId}`;
}

export function gnowebOracleUrl(marketId: string): string {
  return `https://gno.land/r/ltzmaxwell/gnocast/oracle:case/${marketId}`;
}

export function gnoscanTxUrl(txHash: string): string {
  return `https://gnoscan.io/transactions/details?txhash=${encodeURIComponent(txHash)}`;
}
