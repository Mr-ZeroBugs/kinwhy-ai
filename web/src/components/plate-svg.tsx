"use client";

import React from "react";
import { useLanguage } from "@/components/language-provider";
import type { PlateRatio } from "@/lib/plate";

const GROUPS = [
  { key: "veg" as const, color: "var(--veg)" },
  { key: "carb" as const, color: "var(--carb)" },
  { key: "protein" as const, color: "var(--prot)" },
];

export function KinWhyLogo({ size = 24 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 34 34" aria-hidden="true" className="shrink-0">
      <circle cx="17" cy="17" r="16" fill="var(--background)" stroke="var(--border)" strokeWidth="1" />
      <path d="M17 4 A13 13 0 0 1 17 30 Z" fill="var(--veg)" />
      <path d="M17 30 A13 13 0 0 1 4 17 L17 17 Z" fill="var(--carb)" />
      <path d="M4 17 A13 13 0 0 1 17 4 L17 17 Z" fill="var(--prot)" />
      <path d="M17 3.5V30.5M3.5 17H17" stroke="var(--background)" strokeWidth="1.6" />
    </svg>
  );
}

export function PlateSvg({
  ratio,
  size = 124,
  target = { veg: 50, carb: 25, protein: 25 },
}: {
  ratio: PlateRatio;
  size?: number;
  target?: PlateRatio;
}) {
  const c = size / 2;
  const rim = c - 2;
  const food = rim - size * 0.07;
  const polar = (r: number, f: number): [number, number] => {
    const a = f * 2 * Math.PI - Math.PI / 2;
    return [c + r * Math.cos(a), c + r * Math.sin(a)];
  };

  const total = ratio.veg + ratio.carb + ratio.protein || 1;
  let acc = 0;
  const wedges: React.ReactNode[] = [];

  for (const g of GROUPS) {
    const from = acc;
    acc += ratio[g.key] / total;
    if (acc - from < 0.004) continue;

    if (acc - from > 0.9999) {
      const d = `M ${c - food} ${c} a ${food} ${food} 0 1 0 ${2 * food} 0 a ${food} ${food} 0 1 0 ${-2 * food} 0`;
      wedges.push(<path key={g.key} d={d} fill={g.color} stroke="var(--card)" strokeWidth="1.5" />);
    } else {
      const [x0, y0] = polar(food, from);
      const [x1, y1] = polar(food, acc);
      const d = `M ${c} ${c} L ${x0} ${y0} A ${food} ${food} 0 ${acc - from > 0.5 ? 1 : 0} 1 ${x1} ${y1} Z`;
      wedges.push(<path key={g.key} d={d} fill={g.color} stroke="var(--card)" strokeWidth="1.5" />);
    }
  }

  const ticks = [0, target.veg / 100, (target.veg + target.carb) / 100].map((f, idx) => {
    const [x0, y0] = polar(food - 3, f);
    const [x1, y1] = polar(rim + 1, f);
    return (
      <line
        key={idx}
        x1={x0}
        y1={y0}
        x2={x1}
        y2={y1}
        stroke="var(--foreground)"
        strokeWidth={size < 64 ? 1 : 2}
        strokeLinecap="round"
      />
    );
  });

  const { t } = useLanguage();
  const label = t(
    `ผัก ${Math.round(ratio.veg)}% ข้าว-แป้ง ${Math.round(ratio.carb)}% โปรตีน ${Math.round(ratio.protein)}% ของจาน`,
    `Veg ${Math.round(ratio.veg)}% Carbs ${Math.round(ratio.carb)}% Protein ${Math.round(ratio.protein)}% of plate`,
  );

  return (
    <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} role="img" aria-label={label} className="shrink-0">
      <circle cx={c} cy={c} r={rim} fill="var(--card)" stroke="var(--border)" strokeWidth="1.5" />
      {wedges}
      {ticks}
    </svg>
  );
}

export function ScoreRing({ score, size = 52 }: { score: number; size?: number }) {
  const { t } = useLanguage();
  const s = Math.max(0, Math.min(100, Math.round(score)));
  const color = s >= 70 ? "var(--good)" : s >= 50 ? "var(--ok)" : "var(--low)";
  const thickness = size < 52 ? 4 : 5;
  const r = (size - thickness) / 2;
  const circ = 2 * Math.PI * r;

  return (
    <span
      role="img"
      aria-label={t(`ความใกล้เคียงเป้า ${s}%`, `Target similarity ${s}%`)}
      className="relative inline-grid shrink-0 place-items-center"
      style={{ width: size, height: size }}
    >
      <svg width={size} height={size} className="-rotate-90">
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke="var(--track)"
          strokeWidth={thickness}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={color}
          strokeWidth={thickness}
          strokeLinecap="round"
          strokeDasharray={circ}
          strokeDashoffset={circ * (1 - s / 100)}
        />
      </svg>
      <b
        className="num absolute inline-flex items-baseline font-bold leading-none text-foreground"
        style={{ fontSize: Math.round(size * 0.29) }}
      >
        {s}
        <span className="text-[0.62em] font-semibold text-muted-foreground">%</span>
      </b>
    </span>
  );
}
