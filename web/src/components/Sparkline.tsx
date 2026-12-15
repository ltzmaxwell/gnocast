interface SparklineProps {
  points?: number[];
  positive?: boolean;
  width?: number;
  height?: number;
}

export function Sparkline({ points, positive = true, width = 92, height = 30 }: SparklineProps) {
  const data = points && points.length >= 2 ? points : [5000, 5000];
  const min = Math.min(...data);
  const max = Math.max(...data);
  const span = Math.max(max - min, 200);
  const pad = 2;

  const coords = data.map((v, i) => {
    const x = pad + (i / (data.length - 1)) * (width - pad * 2);
    const y = height - pad - ((v - min) / span) * (height - pad * 2);
    return { x, y };
  });

  const linePath = coords.map((c, i) => `${i === 0 ? 'M' : 'L'}${c.x.toFixed(1)},${c.y.toFixed(1)}`).join(' ');
  const areaPath = `${linePath} L${coords[coords.length - 1].x.toFixed(1)},${height} L${coords[0].x.toFixed(1)},${height} Z`;
  const stroke = positive ? '#10B981' : '#F43F5E';
  const fillId = `spark-${positive ? 'up' : 'dn'}-${data.length}-${data[0]}`;

  return (
    <svg width={width} height={height} viewBox={`0 0 ${width} ${height}`} className="overflow-visible">
      <defs>
        <linearGradient id={fillId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={stroke} stopOpacity="0.28" />
          <stop offset="100%" stopColor={stroke} stopOpacity="0" />
        </linearGradient>
      </defs>
      <path d={areaPath} fill={`url(#${fillId})`} />
      <path d={linePath} fill="none" stroke={stroke} strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" />
      <circle
        cx={coords[coords.length - 1].x}
        cy={coords[coords.length - 1].y}
        r="2.4"
        fill={stroke}
      />
    </svg>
  );
}
