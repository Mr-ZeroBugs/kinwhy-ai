"use client";

import React from "react";
import { useLanguage } from "@/components/language-provider";
import { PLATE_PROFILES, PROFILE_ORDER, type ProfileId } from "@/lib/plate";

export function ProfilePicker({
  value,
  onChange,
}: {
  value: ProfileId;
  onChange: (id: ProfileId) => void;
}) {
  const { t } = useLanguage();
  return (
    <div
      role="group"
      aria-label={t("เลือกโปรไฟล์สัดส่วนจาน", "Select plate proportion profile")}
      className="grid grid-cols-3 gap-1 rounded-full bg-(--pill) p-1"
    >
      {PROFILE_ORDER.map((id) => {
        const p = PLATE_PROFILES[id];
        const active = id === value;
        return (
          <button
            key={id}
            type="button"
            onClick={() => onChange(id)}
            aria-pressed={active}
            className={`num cursor-pointer rounded-full py-[9px] text-center text-xs font-bold transition-all ${
              active ? "bg-(--pill-selected) text-foreground" : "text-muted-foreground"
            }`}
          >
            {p.code}
          </button>
        );
      })}
    </div>
  );
}
