import React from "react";
import type { PlateRatio } from "@/lib/plate";

const BAR_ITEMS = [
  { key: "veg" as const, label: "ผัก", color: "var(--veg)" },
  { key: "carb" as const, label: "แป้ง", color: "var(--carb)" },
  { key: "protein" as const, label: "โปรตีน", color: "var(--prot)" },
];

export function ShareBars({
  ratio,
  target = { veg: 50, carb: 25, protein: 25 },
}: {
  ratio: PlateRatio;
  target?: PlateRatio;
}) {
  return (
    <div className="grid gap-3">
      {BAR_ITEMS.map(({ key, label, color }) => {
        const v = Math.max(0, Math.min(100, ratio[key]));
        const t = target[key];
        const gap = Math.round(v - t);
        const note = Math.abs(gap) < 3 ? `ตรงเป้า (${t}%)` : gap > 0 ? `เกิน ${gap}%` : `ขาด ${Math.abs(gap)}%`;

        return (
          <div key={key} className="min-w-0">
            <div className="mb-1.5 flex items-baseline justify-between gap-2 text-xs">
              <div className="flex min-w-0 items-center gap-1.5">
                <span className="h-2.5 w-2.5 shrink-0 rounded-full" style={{ background: color }} />
                <span className="truncate font-semibold text-foreground">{label}</span>
                <b className="num font-bold text-foreground">{Math.round(v)}%</b>
              </div>
              <span className="num shrink-0 text-[11px] text-muted-foreground">{note}</span>
            </div>
            <div className="relative h-2.5 w-full rounded-full" style={{ background: "var(--track)" }}>
              <span
                className="block h-full rounded-full transition-[width] duration-500"
                style={{ width: `${v}%`, background: color }}
              />
              <i
                className="absolute -top-0.75 h-4 w-[3px] -translate-x-1/2 rounded-full bg-foreground/60 ring-2 ring-white"
                style={{ left: `${t}%` }}
                aria-hidden="true"
              />
            </div>
          </div>
        );
      })}
    </div>
  );
}
