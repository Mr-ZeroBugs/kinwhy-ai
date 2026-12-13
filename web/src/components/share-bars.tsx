"use client";

import React from "react";
import { Drumstick, Leaf, Wheat } from "lucide-react";
import { useLanguage } from "@/components/language-provider";
import type { PlateRatio } from "@/lib/plate";

export function ShareBars({
  ratio,
  target,
}: {
  ratio: PlateRatio;
  target: PlateRatio;
}) {
  const { t } = useLanguage();
  const rows = [
    {
      key: "veg" as const,
      label: t("ผัก", "Veg"),
      Icon: Leaf,
      color: "var(--veg)",
      actual: ratio.veg,
      targetVal: target.veg,
    },
    {
      key: "carb" as const,
      label: t("ข้าว-แป้ง", "Carbs"),
      Icon: Wheat,
      color: "var(--carb)",
      actual: ratio.carb,
      targetVal: target.carb,
    },
    {
      key: "prot" as const,
      label: t("โปรตีน", "Protein"),
      Icon: Drumstick,
      color: "var(--prot)",
      actual: ratio.protein,
      targetVal: target.protein,
    },
  ];

  return (
    <div className="space-y-3">
      {rows.map(({ key, label, Icon, color, actual, targetVal }) => {
        const clampedActual = Math.max(0, Math.min(100, actual));
        const clampedTarget = Math.max(0, Math.min(100, targetVal));
        return (
          <div key={key} className="space-y-1.5">
            <div className="flex items-center justify-between text-[13px]">
              <span className="inline-flex items-center gap-1.5 font-medium text-foreground">
                <Icon className="h-3.5 w-3.5 shrink-0" style={{ color }} strokeWidth={2.1} />
                <span>{label}</span>
              </span>
              <span
                className="min-w-[38px] text-right font-semibold tabular-nums"
                style={{ color }}
              >
                {Math.round(actual)}%
              </span>
            </div>

            <div className="relative h-1.5 w-full rounded-full bg-foreground/[0.08]">
              <div
                className="h-full rounded-full transition-all duration-300"
                style={{
                  width: `${clampedActual}%`,
                  backgroundColor: color,
                }}
              />
              {clampedTarget > 0 && (
                <div
                  className="pointer-events-none absolute top-1/2 h-[10px] w-[2px] -translate-x-1/2 -translate-y-1/2 rounded-[1px] bg-foreground/35"
                  style={{ left: `${clampedTarget}%` }}
                  aria-label={t(`เป้าหมาย ${Math.round(targetVal)}%`, `Target ${Math.round(targetVal)}%`)}
                />
              )}
            </div>
          </div>
        );
      })}
    </div>
  );
}
