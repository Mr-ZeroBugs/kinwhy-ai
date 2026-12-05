"use client";

import React from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { CalendarDays, Camera, Settings, User, Utensils } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { cn } from "@/lib/utils";

export function AppDock() {
  const pathname = usePathname();
  const { user } = useAuth();
  const { triggerCapture, deviceState } = useMealCapture();

  if (pathname === "/login") return null;

  const itemCls = (active: boolean) =>
    cn(
      "relative flex min-w-0 flex-col items-center justify-center gap-0.5 rounded-full py-1.5 text-[10px] font-semibold transition-all",
      active
        ? "bg-white text-primary shadow-[0_2px_8px_rgba(32,24,16,0.08)]"
        : "text-foreground/70 hover:bg-white/50 hover:text-foreground",
    );

  return (
    <nav
      aria-label="เมนูหลัก"
      className="pointer-events-none fixed inset-x-0 bottom-3.5 z-40 flex justify-center px-3 pb-[env(safe-area-inset-bottom)]"
    >
      <div className="glass-dock pointer-events-auto grid w-full max-w-[420px] grid-cols-5 items-center gap-1 rounded-[32px] p-1.5">
        <Link href="/" className={itemCls(pathname === "/")}>
          <Utensils className="h-[18px] w-[18px]" />
          <span className="truncate">วันนี้</span>
        </Link>

        <Link href="/history" className={itemCls(pathname === "/history")}>
          <CalendarDays className="h-[18px] w-[18px]" />
          <span className="truncate">ประวัติ</span>
        </Link>

        <div className="flex justify-center">
          <button
            type="button"
            onClick={triggerCapture}
            aria-label="ถ่ายมื้ออาหาร"
            className="grid h-13 w-13 -my-2 shrink-0 cursor-pointer place-items-center rounded-full bg-primary text-white shadow-[0_8px_22px_-4px_rgba(27,128,79,0.65)] ring-4 ring-white/85 transition-transform hover:scale-105 active:scale-95"
          >
            <Camera className="h-6 w-6" />
          </button>
        </div>

        <Link href="/settings" className={itemCls(pathname === "/settings")}>
          <Settings className="h-[18px] w-[18px]" />
          <span className="truncate">ตั้งค่า</span>
          {deviceState === "live" && (
            <span
              className="absolute top-1.5 right-3 h-2 w-2 rounded-full bg-good ring-2 ring-white"
              title="กล้องห้อยคอ Live"
            />
          )}
        </Link>

        <Link href="/login" className={itemCls(false)}>
          <User className="h-[18px] w-[18px]" />
          <span className="truncate">บัญชี</span>
          {user && (
            <span
              className="absolute top-1.5 right-3 h-2 w-2 rounded-full bg-good ring-2 ring-white"
              title="เข้าสู่ระบบแล้ว"
            />
          )}
        </Link>
      </div>
    </nav>
  );
}
