"use client";

import React from "react";
import { Utensils } from "lucide-react";
import { useLanguage } from "@/components/language-provider";
import type { PlateRatio } from "@/lib/plate";

export function ActivityRings({
  ratio,
  target,
  score,
  size = 176,
}: {
  ratio: PlateRatio;
  target: PlateRatio;
  score?: number | null;
  size?: number;
}) {
  const line = size * 0.085;
  const step = line + 6;
  const cx = size / 2;

  const progress = (actual: number, goal: number) =>
    goal > 0 ? Math.min(1, Math.max(0, actual / goal)) : 0;

  const rings = [
    { key: "veg", pct: progress(ratio.veg, target.veg), color: "var(--veg)", diameter: size },
    { key: "carb", pct: progress(ratio.carb, target.carb), color: "var(--carb)", diameter: size - step * 2 },
    { key: "protein", pct: progress(ratio.protein, target.protein), color: "var(--prot)", diameter: size - step * 4 },
  ];

  const { t } = useLanguage();
  const hasScore = score !== null && score !== undefined;

  return (
    <div
      className="relative grid shrink-0 cursor-pointer place-items-center select-none transition-transform active:scale-105"
      style={{ width: size, height: size }}
      role="img"
      aria-label={
        hasScore
          ? t(
              `ความใกล้เคียงเป้า ${Math.round(score)}% · ผัก ${Math.round(ratio.veg)}% แป้ง ${Math.round(ratio.carb)}% โปรตีน ${Math.round(ratio.protein)}%`,
              `Target similarity ${Math.round(score)}% · Veg ${Math.round(ratio.veg)}% Carbs ${Math.round(ratio.carb)}% Protein ${Math.round(ratio.protein)}%`,
            )
          : t("วงแหวนสัดส่วนอาหาร", "Plate proportion rings")
      }
    >
      <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} className="-rotate-90">
        {rings.map((r) => {
          const radius = Math.max(4, (r.diameter - line) / 2);
          const circ = 2 * Math.PI * radius;
          const dashOffset = circ * (1 - Math.max(0.001, r.pct));
          return (
            <g key={r.key}>
              <circle
                cx={cx}
                cy={cx}
                r={radius}
                fill="none"
                stroke={r.color}
                strokeOpacity={0.14}
                strokeWidth={line}
              />
              {r.pct > 0 && (
                <circle
                  cx={cx}
                  cy={cx}
                  r={radius}
                  fill="none"
                  stroke={r.color}
                  strokeWidth={line}
                  strokeLinecap="round"
                  strokeDasharray={circ}
                  strokeDashoffset={dashOffset}
                  style={{ filter: "drop-shadow(0 2px 4px rgba(0, 0, 0, 0.18))" }}
                  className="transition-[stroke-dashoffset] duration-700 ease-out"
                />
              )}
            </g>
          );
        })}
      </svg>

      <div className="pointer-events-none absolute inset-0 grid place-items-center">
        {hasScore ? (
          <span
            className="num inline-flex items-baseline font-light tracking-tight text-foreground"
            style={{ fontSize: Math.round(size * 0.24) }}
          >
            {Math.round(score)}
            <span className="ml-0.5 text-[0.45em] font-medium text-muted-foreground">%</span>
          </span>
        ) : (
          <Utensils
            className="text-foreground/75"
            style={{ width: Math.round(size * 0.16), height: Math.round(size * 0.16) }}
            strokeWidth={1.7}
          />
        )}
      </div>
    </div>
  );
}
