"use client";

import React from "react";
import { PLATE_PROFILES, PROFILE_ORDER, type ProfileId } from "@/lib/plate";
import { cn } from "@/lib/utils";

const SHORT_MOBILE: Record<ProfileId, string> = {
  standard: "ทั่วไป",
  active: "ออกกำลังกาย",
  endurance: "นักกีฬา",
};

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
                "grid min-w-0 cursor-pointer gap-0.5 rounded-[14px] px-1.5 py-2 text-center transition-all duration-150",
                selected
                  ? "bg-white text-primary shadow-[0_3px_10px_-3px_rgba(32,24,16,0.14)] ring-1 ring-primary/15"
                  : "text-muted-foreground hover:bg-white/50 hover:text-foreground",
              )}
            >
              <b className={cn("font-head text-sm font-bold leading-tight", selected ? "text-primary" : "text-foreground")}>
                {p.code}
              </b>
              <span className="truncate text-[11px] leading-tight">{SHORT_MOBILE[id]}</span>
            </button>
          );
        })}
      </div>
      <p className="px-1 text-[11px] leading-snug text-muted-foreground/90">
        {active.label_th} · {active.source_th}
      </p>
    </div>
  );
}
