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
    <div className="space-y-2">
      <div
        role="group"
        aria-label="เลือกโปรไฟล์สัดส่วนจาน"
        className="glass-panel grid grid-cols-3 gap-1 rounded-[20px] p-1.5"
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
                "grid cursor-pointer gap-0.5 rounded-[14px] px-2 py-2.5 text-center transition-all duration-150",
                selected
                  ? "bg-white text-primary shadow-[0_3px_10px_-3px_rgba(32,24,16,0.14)] ring-1 ring-primary/15"
                  : "text-muted-foreground hover:bg-white/50 hover:text-foreground",
              )}
            >
              <b className={cn("font-head text-[15px] font-bold leading-tight", selected ? "text-primary" : "text-foreground")}>
                {p.code}
              </b>
              <span className="truncate text-[11px] leading-tight">{p.short_th}</span>
            </button>
          );
        })}
      </div>
      <p className="px-1.5 text-[11px] text-muted-foreground">อ้างอิง: {active.source_th}</p>
    </div>
  );
}
