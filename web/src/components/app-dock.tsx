"use client";

import React from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { CalendarDays, Camera, Settings, Utensils } from "lucide-react";
import { useMealCapture } from "@/components/meal-capture-context";
import { cn } from "@/lib/utils";

export function AppDock() {
  const pathname = usePathname();
  const { triggerCapture, deviceState } = useMealCapture();

  if (pathname === "/login") return null;

  return (
    <nav
      aria-label="เมนูหลัก"
      className="pointer-events-none fixed inset-x-0 bottom-4 z-40 flex justify-center px-4 pb-[env(safe-area-inset-bottom)]"
    >
      <div className="glass-dock pointer-events-auto grid grid-cols-[1fr_auto_1fr] items-center gap-1.5 rounded-full p-1.5">
        <Link
          href="/"
          className={cn(
            "flex min-w-[74px] flex-col items-center gap-0.5 rounded-full px-3.5 py-2 text-[11px] font-semibold transition-all",
            pathname === "/"
              ? "bg-white text-primary shadow-[0_2px_8px_rgba(32,24,16,0.08)]"
              : "text-foreground/70 hover:bg-white/50 hover:text-foreground",
          )}
        >
          <Utensils className="h-[18px] w-[18px]" />
          <span>วันนี้</span>
        </Link>

        <button
          type="button"
          onClick={triggerCapture}
          className="inline-flex h-12 cursor-pointer items-center gap-2 rounded-full bg-primary px-6 text-sm font-semibold text-white shadow-[0_8px_22px_-6px_rgba(27,128,79,0.65)] transition-all hover:brightness-105 active:scale-[0.97]"
        >
          <Camera className="h-[18px] w-[18px]" />
          <span>ถ่ายมื้อนี้</span>
        </button>

        <div className="flex items-center justify-end gap-1">
          <Link
            href="/history"
            className={cn(
              "flex min-w-[66px] flex-col items-center gap-0.5 rounded-full px-3 py-2 text-[11px] font-semibold transition-all",
              pathname === "/history"
                ? "bg-white text-primary shadow-[0_2px_8px_rgba(32,24,16,0.08)]"
                : "text-foreground/70 hover:bg-white/50 hover:text-foreground",
            )}
          >
            <CalendarDays className="h-[18px] w-[18px]" />
            <span>ประวัติ</span>
          </Link>
          <Link
            href="/settings"
            className={cn(
              "relative flex min-w-[62px] flex-col items-center gap-0.5 rounded-full px-3 py-2 text-[11px] font-semibold transition-all",
              pathname === "/settings"
                ? "bg-white text-primary shadow-[0_2px_8px_rgba(32,24,16,0.08)]"
                : "text-foreground/70 hover:bg-white/50 hover:text-foreground",
            )}
          >
            <Settings className="h-[18px] w-[18px]" />
            <span>ตั้งค่า</span>
            {deviceState === "live" && (
              <span
                className="absolute top-2 right-3 h-2 w-2 rounded-full bg-good ring-2 ring-white"
                title="กล้องห้อยคอ Live"
              />
            )}
          </Link>
        </div>
      </div>
    </nav>
  );
}
