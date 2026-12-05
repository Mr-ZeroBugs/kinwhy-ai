"use client";

import React from "react";
import { PLATE_PROFILES, PROFILE_ORDER, type ProfileId } from "@/lib/plate";
import { cn } from "@/lib/utils";

export function ProfilePicker({
  value,
  onChange,
}: {
  value: ProfileId;
  onChange: (id: ProfileId) => void;
}) {
  const active = PLATE_PROFILES[value] ?? PLATE_PROFILES.standard;

  return (
    <div className="space-y-1.5">
      <div
        role="group"
        aria-label="เลือกโปรไฟล์สัดส่วนจาน"
        className="grid grid-cols-3 gap-1.5 rounded-[18px] border border-border bg-card p-1"
      >
        {PROFILE_ORDER.map((id) => {
          const p = PLATE_PROFILES[id];
          const selected = id === value;
          return (
            <button
              key={id}
              type="button"
              onClick={() => onChange(id)}
              aria-pressed={selected}
              className={cn(
                "grid cursor-pointer gap-0.5 rounded-[14px] px-2 py-2 text-center transition-colors",
                selected
                  ? "bg-accent text-primary"
                  : "text-muted-foreground hover:bg-secondary hover:text-foreground",
              )}
            >
              <b className={cn("font-head text-sm font-bold leading-tight", selected ? "text-primary" : "text-foreground")}>
                {p.code}
              </b>
              <span className="truncate text-[11px] leading-tight">{p.short_th}</span>
            </button>
          );
        })}
      </div>
      <p className="px-1 text-xs text-muted-foreground">อ้างอิง: {active.source_th}</p>
    </div>
  );
}
