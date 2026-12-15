import { useMemo, useState } from 'react';
import type { PricePoint } from '../lib/types';
import { formatDateTime, formatDeltaBps, formatGnotCompact, formatPct } from '../lib/format';

interface ProbabilityChartProps {
  points: PricePoint[];
  currentYesBps: number;
  delta24hBps: number;
  tf: string;
  onChangeTf: (tf: string) => void;
}

const TIMEFRAMES = [
  { id: '1h', label: '1H' },
  { id: '6h', label: '6H' },
  { id: '24h', label: '24H' },
  { id: '7d', label: '7D' },
  { id: 'all', label: 'ALL' },
];

export function ProbabilityChart({
  points,
  currentYesBps,
  delta24hBps,
  tf,
  onChangeTf,
}: ProbabilityChartProps) {
  const [hoverIdx, setHoverIdx] = useState<number | null>(null);

  const series = useMemo(() => {
    if (points.length >= 2) return points;
    const now = Math.floor(Date.now() / 1000);
    const pt = points[0] || { timestamp: now - 3600, yes_price_bps: currentYesBps, volume: 0 };
    return [pt, { timestamp: now, yes_price_bps: currentYesBps, volume: 0 }];
  }, [points, currentYesBps]);

  const W = 720;
  const H = 250;
  const padL = 44;
  const padR = 16;
  const padT = 18;
  const padB = 28;
  const innerW = W - padL - padR;
  const innerH = H - padT - padB;

  const { coords, minY, maxY, yTicks } = useMemo(() => {
    const vals = series.map((p) => p.yes_price_bps);
    const rawMin = Math.min(...vals);
    const rawMax = Math.max(...vals);
    const lo = Math.max(0, Math.floor((rawMin - 600) / 1000) * 1000);
    const hi = Math.min(10000, Math.ceil((rawMax + 600) / 1000) * 1000);
    const span = Math.max(hi - lo, 2000);

    const pts = series.map((p, idx) => {
      const x = padL + (idx / (series.length - 1)) * innerW;
      const y = padT + (1 - (p.yes_price_bps - lo) / span) * innerH;
      return { x, y, point: p };
    });

    const ticks = [lo, lo + Math.round(span * 0.5), hi];
    return { coords: pts, minY: lo, maxY: hi, yTicks: ticks };
  }, [series]);

  const activePoint = hoverIdx !== null && coords[hoverIdx] ? coords[hoverIdx] : coords[coords.length - 1];
  const displayBps = activePoint.point.yes_price_bps;
  const isUp = delta24hBps >= 0;
  const stroke = isUp ? '#10B981' : '#F43F5E';

  const lineD = coords.map((c, i) => `${i === 0 ? 'M' : 'L'}${c.x.toFixed(1)},${c.y.toFixed(1)}`).join(' ');
  const areaD = `${lineD} L${coords[coords.length - 1].x.toFixed(1)},${H - padB} L${coords[0].x.toFixed(1)},${H - padB} Z`;

  return (
    <div className="rounded-2xl border border-slate-800/80 bg-[#0D121D] p-5">
      <div className="flex flex-wrap items-start justify-between gap-4 mb-4">
        <div>
          <div className="flex items-baseline gap-3">
            <span className="text-3xl font-extrabold tracking-tight text-emerald-400 tabular-nums">
              {formatPct(displayBps)}
            </span>
            <span className="text-sm font-medium text-slate-400">chance YES</span>
            <span
              className={`inline-flex items-center rounded-md px-2 py-0.5 text-xs font-semibold tabular-nums ${
                isUp ? 'bg-emerald-500/15 text-emerald-300' : 'bg-rose-500/15 text-rose-300'
              }`}
            >
              {formatDeltaBps(delta24hBps)} (24h)
            </span>
          </div>
          <p className="mt-1 text-xs text-slate-500 tabular-nums">
            {hoverIdx !== null
              ? `${formatDateTime(activePoint.point.timestamp)} · Trade Vol ${formatGnotCompact(activePoint.point.volume)} GNOT`
              : `NO implied: ${formatPct(10000 - displayBps)} · Exact 128-bit FPMM spot`}
          </p>
        </div>

        <div className="inline-flex rounded-xl bg-slate-900/90 p-1 border border-slate-800">
          {TIMEFRAMES.map((item) => (
            <button
              key={item.id}
              onClick={() => onChangeTf(item.id)}
              className={`px-2.5 py-1 text-xs font-semibold rounded-lg transition cursor-pointer ${
                tf === item.id
                  ? 'bg-slate-800 text-white shadow-sm'
                  : 'text-slate-400 hover:text-slate-200'
              }`}
            >
              {item.label}
            </button>
          ))}
        </div>
      </div>

      <div className="relative w-full">
        <svg
          viewBox={`0 0 ${W} ${H}`}
          className="w-full h-[230px] select-none"
          onMouseLeave={() => setHoverIdx(null)}
          onMouseMove={(e) => {
            const rect = e.currentTarget.getBoundingClientRect();
            const relX = ((e.clientX - rect.left) / rect.width) * W;
            const norm = Math.max(0, Math.min(1, (relX - padL) / innerW));
            const idx = Math.round(norm * (coords.length - 1));
            setHoverIdx(idx);
          }}
        >
          <defs>
            <linearGradient id="probChartFill" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stopColor={stroke} stopOpacity="0.24" />
              <stop offset="100%" stopColor={stroke} stopOpacity="0.01" />
            </linearGradient>
          </defs>

          {/* Horizontal gridlines */}
          {yTicks.map((tick) => {
            const y = padT + (1 - (tick - minY) / Math.max(maxY - minY, 1)) * innerH;
            return (
              <g key={tick}>
                <line
                  x1={padL}
                  x2={W - padR}
                  y1={y}
                  y2={y}
                  stroke="rgba(148,163,184,0.12)"
                  strokeDasharray="3 4"
                />
                <text
                  x={padL - 8}
                  y={y + 4}
                  textAnchor="end"
                  fill="#64748B"
                  fontSize="11"
                  fontFamily="JetBrains Mono, monospace"
                >
                  {Math.round(tick / 100)}%
                </text>
              </g>
            );
          })}

          <path d={areaD} fill="url(#probChartFill)" />
          <path d={lineD} fill="none" stroke={stroke} strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" />

          {/* Hover crosshair */}
          {hoverIdx !== null && (
            <line
              x1={activePoint.x}
              x2={activePoint.x}
              y1={padT}
              y2={H - padB}
              stroke="rgba(148,163,184,0.35)"
              strokeDasharray="3 3"
            />
          )}

          {/* Active point glow */}
          <circle cx={activePoint.x} cy={activePoint.y} r="7" fill={stroke} opacity="0.22" />
          <circle cx={activePoint.x} cy={activePoint.y} r="3.8" fill={stroke} stroke="#0D121D" strokeWidth="1.5" />

          {/* X-axis endpoints */}
          <text x={padL} y={H - 6} fill="#64748B" fontSize="10.5" fontFamily="JetBrains Mono, monospace">
            {new Date(series[0].timestamp * 1000).toLocaleDateString('en-US', { month: 'short', day: 'numeric' })}
          </text>
          <text
            x={W - padR}
            y={H - 6}
            textAnchor="end"
            fill="#64748B"
            fontSize="10.5"
            fontFamily="JetBrains Mono, monospace"
          >
            {new Date(series[series.length - 1].timestamp * 1000).toLocaleDateString('en-US', {
              month: 'short',
              day: 'numeric',
            })}
          </text>
        </svg>
      </div>
    </div>
  );
}
