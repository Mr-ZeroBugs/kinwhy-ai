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

  return (
    <nav
      aria-label="เมนูหลัก"
      className="pointer-events-none fixed inset-x-0 bottom-4 z-40 flex justify-center px-4 pb-[env(safe-area-inset-bottom)]"
    >
      <div className="glass-panel pointer-events-auto grid grid-cols-[1fr_auto_1fr] items-center gap-1 rounded-full p-1.5">
        <Link
          href="/"
          className={cn(
            "flex min-w-[74px] flex-col items-center gap-0.5 rounded-full px-3 py-1.5 text-xs font-medium transition-colors",
            pathname === "/" ? "bg-accent text-primary" : "text-foreground/80 hover:bg-secondary",
          )}
        >
          <Utensils className="h-4 w-4" />
          <span>วันนี้</span>
        </Link>

        <button
          type="button"
          onClick={triggerCapture}
          className="inline-flex h-11 cursor-pointer items-center gap-2 rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground shadow-sm transition-transform hover:brightness-105 active:scale-[0.98]"
        >
          <Camera className="h-4 w-4" />
          <span>ถ่ายมื้อนี้</span>
        </button>

        <div className="flex items-center justify-end gap-1">
          <Link
            href="/history"
            className={cn(
              "flex min-w-[66px] flex-col items-center gap-0.5 rounded-full px-2.5 py-1.5 text-xs font-medium transition-colors",
              pathname === "/history" ? "bg-accent text-primary" : "text-foreground/80 hover:bg-secondary",
            )}
          >
            <CalendarDays className="h-4 w-4" />
            <span>ประวัติ</span>
          </Link>
          <Link
            href="/settings"
            className={cn(
              "relative flex min-w-[62px] flex-col items-center gap-0.5 rounded-full px-2.5 py-1.5 text-xs font-medium transition-colors",
              pathname === "/settings" ? "bg-accent text-primary" : "text-foreground/80 hover:bg-secondary",
            )}
          >
            <Settings className="h-4 w-4" />
            <span>ตั้งค่า</span>
            {deviceState === "live" && (
              <span
                className="absolute top-1.5 right-3 h-2 w-2 rounded-full bg-good ring-2 ring-card"
                title="กล้องห้อยคอ Live"
              />
            )}
          </Link>
        </div>
      </div>
    </nav>
  );
}
