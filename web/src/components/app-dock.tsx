"use client";

import React from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { Calendar, Camera, Sun, User, UserPlus } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useLanguage } from "@/components/language-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { cn } from "@/lib/utils";

export function AppDock() {
  const pathname = usePathname();
  const { user } = useAuth();
  const { triggerCapture } = useMealCapture();
  const { t } = useLanguage();

  const currentPath =
    pathname && pathname !== "/" && pathname.endsWith("/")
      ? pathname.slice(0, -1)
      : pathname || "/";

  if (currentPath === "/login") return null;

  const tabCls = (active: boolean) =>
    cn(
      "relative flex h-14 min-w-0 flex-1 flex-col items-center justify-center gap-1 rounded-full text-[11.5px] transition-all",
      active
        ? "bg-(--pill-selected) font-semibold text-foreground"
        : "font-medium text-muted-foreground hover:text-foreground",
    );

  const initial = (() => {
    const name =
      (user?.user_metadata?.full_name as string | undefined) ||
      (user?.user_metadata?.name as string | undefined) ||
      user?.email?.split("@")[0] ||
      "";
    const ch = name.trim().charAt(0);
    return ch ? ch.toUpperCase() : "U";
  })();

  const profileActive = currentPath === "/settings";

  return (
    <nav
      aria-label={t("เมนูหลัก", "Main navigation")}
      className="pointer-events-none fixed inset-x-0 bottom-1.5 z-40 flex justify-center px-3 pb-[env(safe-area-inset-bottom)]"
    >
      <div className="liquid-glass-dock pointer-events-auto flex w-full max-w-[468px] items-center rounded-full px-2.5 py-2">
        <Link href="/" className={tabCls(currentPath === "/")} aria-current={currentPath === "/" ? "page" : undefined}>
          <Sun className="h-[21px] w-[21px]" strokeWidth={1.9} />
          <span className="truncate">{t("วันนี้", "Today")}</span>
        </Link>

        <Link
          href="/history"
          className={tabCls(currentPath === "/history")}
          aria-current={currentPath === "/history" ? "page" : undefined}
        >
          <Calendar className="h-[21px] w-[21px]" strokeWidth={1.9} />
          <span className="truncate">{t("ประวัติ", "History")}</span>
        </Link>

        <button
          type="button"
          onClick={triggerCapture}
          aria-label={t("ถ่ายจานอาหาร", "Capture meal")}
          className="mx-1.5 grid h-14 w-14 shrink-0 cursor-pointer place-items-center rounded-full bg-primary text-primary-foreground transition-transform active:scale-92"
        >
          <Camera className="h-[22px] w-[22px]" strokeWidth={2} />
        </button>

        <Link
          href="/care"
          className={tabCls(currentPath === "/care")}
          aria-current={currentPath === "/care" ? "page" : undefined}
        >
          <UserPlus className="h-[21px] w-[21px]" strokeWidth={1.9} />
          <span className="truncate">{t("การดูแล", "Care")}</span>
        </Link>

        <Link
          href="/settings"
          className={tabCls(profileActive)}
          aria-current={profileActive ? "page" : undefined}
        >
          <span
            className={cn(
              "grid h-6 w-6 place-items-center rounded-full text-xs font-bold transition-all",
              user
                ? "bg-primary text-primary-foreground"
                : "bg-(--pill) text-muted-foreground",
              profileActive && "ring-[1.5px] ring-foreground ring-offset-1 ring-offset-transparent",
            )}
          >
            {user ? initial : <User className="h-3.5 w-3.5" strokeWidth={2.2} />}
          </span>
          <span className="truncate">{t("โปรไฟล์", "Profile")}</span>
        </Link>
      </div>
    </nav>
  );
}
