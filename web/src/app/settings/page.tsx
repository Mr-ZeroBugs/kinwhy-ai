"use client";

import React, { useMemo, useState } from "react";
import Link from "next/link";
import {
  BarChart2,
  ChevronDown,
  ChevronRight,
  Coffee,
  Drumstick,
  Heart,
  Image as ImageIcon,
  LayoutGrid,
  Leaf,
  Lock,
  Menu,
  Pencil,
  Plus,
  Sparkles,
  Trash2,
  User,
  UserCircle2,
  UserPlus,
  Wheat,
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useLanguage } from "@/components/language-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { MealMediaImg } from "@/components/meal-media-img";
import { NutritionOverview } from "@/components/nutrition-overview";
import { ProfilePicker } from "@/components/profile-picker";
import { useTheme, type ThemeMode } from "@/components/theme-provider";
import type { Locale } from "@/lib/i18n";
import {
  dailyBalance,
  dominantGroup,
  formatPct,
  getProfile,
  profileShort,
  type PlateRatio,
  type ProfileId,
} from "@/lib/plate";
import { cloudConfig, setCloudConfig } from "@/lib/segment";
import { mealHref } from "@/lib/routes";
import { clearLocalMeals, deleteMyAccount, setPref, updateMyProfile } from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

type ProfileHighlight = "all" | "balanced" | "veg" | "carb" | "protein" | "snack";

function startOfDayKey(ts: number): string {
  const d = new Date(ts);
  return `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;
}

function groupDotVar(ratio: PlateRatio): string {
  switch (dominantGroup(ratio)) {
    case "veg":
      return "var(--veg)";
    case "carb":
      return "var(--carb)";
    case "protein":
      return "var(--prot)";
    default:
      return "var(--foreground)";
  }
}

export default function ProfileSettingsPage() {
  const { user, signOut } = useAuth();
  const { locale, setLocale, t } = useLanguage();
  const { triggerCapture, notify } = useMealCapture();
  const { mode: themeMode, setMode: setThemeMode } = useTheme();
  const { meals, profileId, setProfileId, links, profilesById, reload } = useKinWhyData();

  const HIGHLIGHTS: { id: ProfileHighlight; title: string }[] = [
    { id: "all", title: t("ทั้งหมด", "All") },
    { id: "balanced", title: t("ครบ 3 หมวด", "Balanced") },
    { id: "veg", title: t("เน้นผัก", "Veg") },
    { id: "carb", title: t("เน้นแป้ง", "Carbs") },
    { id: "protein", title: t("โปรตีน", "Protein") },
    { id: "snack", title: t("ของว่าง", "Snacks") },
  ];

  const THEME_OPTIONS: { id: ThemeMode; label: string }[] = [
    { id: "dark", label: t("มืด", "Dark") },
    { id: "light", label: t("สว่าง", "Light") },
    { id: "system", label: t("ตามระบบ", "System") },
  ];

  const [activeTab, setActiveTab] = useState<"photos" | "overview">("photos");
  const [activeHighlight, setActiveHighlight] = useState<ProfileHighlight>("all");
  const [showSettingsSheet, setShowSettingsSheet] = useState(false);
  const [onDeviceOnly, setOnDeviceOnly] = useState(() => cloudConfig().mode === "local");
  const [confirmClearLocal, setConfirmClearLocal] = useState(false);
  const [confirmDeleteAccount, setConfirmDeleteAccount] = useState(false);
  const [isDeletingAccount, setIsDeletingAccount] = useState(false);
  const [editingName, setEditingName] = useState(false);
  const [nameDraft, setNameDraft] = useState("");

  const foodMeals = useMemo(() => meals.filter((m) => m.status === "done" && m.isFood), [meals]);
  const prof = getProfile(profileId);

  const handle = user?.email?.split("@")[0] || t("ผู้ใช้งานทั่วไป", "Guest");
  const displayName =
    (user && profilesById[user.id]?.display_name) ||
    (user?.user_metadata?.full_name as string | undefined) ||
    (user ? handle : t("ผู้ใช้งานทั่วไป", "Guest"));
  const avatarInitial = displayName.trim().charAt(0).toUpperCase() || "K";

  const { activeDaysCount, lifetimeAvgScore } = useMemo(() => {
    const grouped = new Map<string, typeof foodMeals>();
    for (const m of foodMeals) {
      const k = startOfDayKey(m.createdAt);
      const arr = grouped.get(k) ?? [];
      arr.push(m);
      grouped.set(k, arr);
    }

    const dayScores: number[] = [];
    for (const dayMeals of grouped.values()) {
      const scored = dayMeals.filter((m) => m.ratio.veg + m.ratio.carb + m.ratio.protein > 0);
      const bal = dailyBalance(scored, profileId);
      if (bal) dayScores.push(bal.score);
    }
    const avg =
      dayScores.length > 0
        ? Math.round(dayScores.reduce((a, b) => a + b, 0) / dayScores.length)
        : null;

    return { activeDaysCount: grouped.size, lifetimeAvgScore: avg };
  }, [foodMeals, profileId]);

  const filteredMeals = useMemo(() => {
    const hasRatio = (m: (typeof foodMeals)[number]) =>
      m.ratio.veg + m.ratio.carb + m.ratio.protein > 0;
    switch (activeHighlight) {
      case "all":
        return foodMeals;
      case "balanced":
        return foodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "balanced");
      case "veg":
        return foodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "veg");
      case "carb":
        return foodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "carb");
      case "protein":
        return foodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "protein");
      case "snack":
        return foodMeals.filter((m) => m.mealType !== "main_meal");
    }
  }, [activeHighlight, foodMeals]);

  const handleProfileChange = async (next: ProfileId) => {
    setProfileId(next);
    setPref("plateProfile", next);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase) {
      await updateMyProfile(supabase, user.id, { plate_profile: next });
    }
    notify(t(`ตั้งเป้าหมายจานเป็น ${getProfile(next).code} แล้ว`, `Plate target set to ${getProfile(next).code}`));
  };

  const handleSaveName = async () => {
    const trimmed = nameDraft.trim();
    const supabase = getSupabaseBrowserClient();
    if (!trimmed || !user || !supabase) return;
    const ok = await updateMyProfile(supabase, user.id, { display_name: trimmed });
    if (ok) {
      notify(t("อัปเดตชื่อแสดงผลแล้ว", "Display name updated"));
      setEditingName(false);
      await reload();
    } else {
      notify(t("บันทึกชื่อไม่สำเร็จ", "Could not save name"));
    }
  };

  const handleDeleteAccount = async () => {
    const supabase = getSupabaseBrowserClient();
    if (!supabase) return;
    setIsDeletingAccount(true);
    const ok = await deleteMyAccount(supabase);
    setIsDeletingAccount(false);
    if (ok) {
      await clearLocalMeals();
      await signOut();
      setConfirmDeleteAccount(false);
      setShowSettingsSheet(false);
      notify(t("ลบบัญชีและข้อมูลทั้งหมดแล้ว", "Account and all data deleted"));
    } else {
      notify(t("ลบบัญชีไม่สำเร็จ ลองใหม่อีกครั้ง", "Could not delete account. Please try again."));
    }
  };

  const renderHighlightIcon = (id: ProfileHighlight, active: boolean) => {
    const cls = `h-5 w-5 ${active ? "text-foreground" : "text-muted-foreground"}`;
    switch (id) {
      case "all":
        return <LayoutGrid className={cls} />;
      case "balanced":
        return <Sparkles className={cls} />;
      case "veg":
        return <Leaf className={cls} />;
      case "carb":
        return <Wheat className={cls} />;
      case "protein":
        return <Drumstick className={cls} />;
      case "snack":
        return <Coffee className={cls} />;
    }
  };

  return (
    <div className="space-y-3.5 pt-3">
      {/* IG Top Bar: + | 🔒 handle ⌄ | ≡ */}
      <header className="flex items-center justify-between px-5">
        <button
          type="button"
          onClick={triggerCapture}
          aria-label={t("เพิ่มมื้ออาหาร", "Add meal")}
          className="grid h-9 w-9 cursor-pointer place-items-center text-foreground transition-transform active:scale-90"
        >
          <Plus className="h-[18px] w-[18px]" />
        </button>

        <Link href="/login" className="flex items-center gap-1.5 text-foreground">
          {user ? <Lock className="h-3 w-3" /> : <UserCircle2 className="h-3.5 w-3.5" />}
          <span className="font-head max-w-[180px] truncate text-base font-bold">{handle}</span>
          <ChevronDown className="h-3 w-3" />
        </Link>

        <button
          type="button"
          onClick={() => setShowSettingsSheet(true)}
          aria-label={t("ตั้งค่า", "Settings")}
          className="grid h-9 w-9 cursor-pointer place-items-center text-foreground transition-transform active:scale-90"
        >
          <Menu className="h-[19px] w-[19px]" />
        </button>
      </header>

      {/* IG Avatar + Display Name + 3 Stat Columns */}
      <section className="flex items-center gap-[18px] px-5">
        <Link
          href="/login"
          className={`grid h-[82px] w-[82px] shrink-0 place-items-center rounded-full transition-transform active:scale-94 ${
            user ? "bg-primary text-primary-foreground" : "bg-(--pill) text-foreground"
          }`}
        >
          {user ? (
            <span className="text-[32px] font-bold leading-none">{avatarInitial}</span>
          ) : (
            <User className="h-[34px] w-[34px]" strokeWidth={1.8} />
          )}
        </Link>

        <div className="min-w-0 flex-1 space-y-2.5">
          <p className="truncate text-sm font-bold text-foreground">{displayName}</p>
          <div className="grid grid-cols-3 text-left">
            <div>
              <p className="num text-[17px] font-bold leading-tight text-foreground">{foodMeals.length}</p>
              <p className="text-[11px] font-medium text-muted-foreground">{t("มื้อทั้งหมด", "Meals")}</p>
            </div>
            <div>
              <p className="num text-[17px] font-bold leading-tight text-foreground">
                {lifetimeAvgScore !== null ? `${lifetimeAvgScore}%` : "—"}
              </p>
              <p className="text-[11px] font-medium text-muted-foreground">{t("เฉลี่ยรวม", "Avg")}</p>
            </div>
            <div>
              <p className="num text-[17px] font-bold leading-tight text-foreground">{activeDaysCount}</p>
              <p className="text-[11px] font-medium text-muted-foreground">{t("วันที่บันทึก", "Days")}</p>
            </div>
          </div>
        </div>
      </section>

      {/* Bio Pill */}
      <div className="px-5">
        <button
          type="button"
          onClick={() => setShowSettingsSheet(true)}
          className="inline-flex cursor-pointer items-center gap-1.5 rounded-full bg-(--pill) px-3 py-1.5 text-xs font-semibold text-foreground"
        >
          <Leaf className="h-[13px] w-[13px] text-foreground" />
          <span>{locale === "en" ? `${prof.code} · ${profileShort(prof, locale)}` : `โปรไฟล์ ${prof.code} · ${profileShort(prof, locale)}`}</span>
        </button>
      </div>

      {/* IG Action Buttons Row: ตั้งค่าโปรไฟล์ | user-plus */}
      <div className="flex items-center gap-2 px-5">
        <button
          type="button"
          onClick={() => setShowSettingsSheet(true)}
          className="flex-1 cursor-pointer rounded-[12px] border border-border bg-(--pill) py-[9px] text-xs font-bold text-foreground transition-transform active:scale-96"
        >
          {t("ตั้งค่าโปรไฟล์", "Edit Profile")}
        </button>
        <Link
          href="/care?follow=1"
          aria-label={t("ติดตามผู้อื่นด้วยรหัส", "Follow with invite code")}
          className="grid h-[34px] w-9 shrink-0 place-items-center rounded-[12px] border border-border bg-(--pill) text-foreground transition-transform active:scale-94"
        >
          <UserPlus className="h-[15px] w-[15px]" />
        </Link>
      </div>

      {/* IG Highlights Filter Row */}
      <div className="overflow-x-auto no-scrollbar py-0.5">
        <div className="flex items-start gap-3.5 px-5">
          {HIGHLIGHTS.map((item) => {
            const active = activeHighlight === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setActiveHighlight(item.id)}
                className="flex w-[66px] shrink-0 cursor-pointer flex-col items-center gap-1.5 transition-transform active:scale-92"
              >
                <div
                  className={`grid h-16 w-16 place-items-center rounded-full ${
                    active ? "border-[2.2px] border-foreground" : "border-[1.2px] border-border"
                  }`}
                >
                  <span
                    className={`grid h-14 w-14 place-items-center rounded-full ${
                      active ? "bg-accent" : "bg-(--pill)"
                    }`}
                  >
                    {renderHighlightIcon(item.id, active)}
                  </span>
                </div>
                <span
                  className={`truncate text-[11px] ${
                    active ? "font-bold text-foreground" : "font-medium text-muted-foreground"
                  }`}
                >
                  {item.title}
                </span>
              </button>
            );
          })}
        </div>
      </div>

      {/* IG Grid Tab Bar (centered 72px × 1.8px active underline + hairline divider) */}
      <div>
        <div className="grid grid-cols-2">
          <button
            type="button"
            onClick={() => setActiveTab("photos")}
            aria-label={t("รูปอาหาร", "Meal photos")}
            className="flex cursor-pointer flex-col items-center"
          >
            <span className="py-2.5">
              <LayoutGrid
                className={`h-[18px] w-[18px] ${
                  activeTab === "photos" ? "text-foreground" : "text-muted-foreground/60"
                }`}
              />
            </span>
            <span
              className={`h-[1.8px] w-[72px] transition-colors ${
                activeTab === "photos" ? "bg-foreground" : "bg-transparent"
              }`}
            />
          </button>

          <button
            type="button"
            onClick={() => setActiveTab("overview")}
            aria-label={t("ภาพรวมสถิติ", "Nutrition overview")}
            className="flex cursor-pointer flex-col items-center"
          >
            <span className="py-2.5">
              <BarChart2
                className={`h-[18px] w-[18px] ${
                  activeTab === "overview" ? "text-foreground" : "text-muted-foreground/60"
                }`}
              />
            </span>
            <span
              className={`h-[1.8px] w-[72px] transition-colors ${
                activeTab === "overview" ? "bg-foreground" : "bg-transparent"
              }`}
            />
          </button>
        </div>
        <hr className="border-border" />
      </div>

      {/* Tab Content */}
      {activeTab === "photos" ? (
        filteredMeals.length === 0 ? (
          <div className="space-y-2.5 px-5 py-12 text-center">
            <ImageIcon className="mx-auto h-[34px] w-[34px] text-muted-foreground/55" strokeWidth={1.5} />
            <p className="text-sm font-semibold text-foreground">{t("ยังไม่มีภาพอาหารในหมวดนี้", "No meal photos in this category")}</p>
            <p className="text-xs text-muted-foreground">{t("กดปุ่มกล้องด้านล่างเพื่อบันทึกมื้ออาหาร", "Tap the camera button below to log a meal")}</p>
          </div>
        ) : (
          <div className="grid grid-cols-3 gap-0.5">
            {filteredMeals.map((meal) => {
              const hasRatio = meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0;
              return (
                <Link
                  key={meal.id}
                  href={mealHref(meal.id)}
                  className="relative aspect-square overflow-hidden bg-muted"
                >
                  <MealMediaImg
                    blob={meal.photoBlob}
                    fallbackSrc={meal.photoSrc}
                    storagePath={meal.photoPath}
                    alt={t("ภาพอาหาร", "Meal photo")}
                    className="h-full w-full"
                  />
                  {hasRatio && (
                    <span
                      className="absolute right-1.5 top-1.5 h-[9px] w-[9px] rounded-full ring-[1.5px] ring-background"
                      style={{ background: groupDotVar(meal.ratio) }}
                    />
                  )}
                  {meal.mealType !== "main_meal" && (
                    <span className="absolute bottom-1.5 left-1.5 rounded-full bg-black/55 px-1.5 py-0.5 text-[10px] font-bold text-white">
                      {t("รอง", "Snack")}
                    </span>
                  )}
                </Link>
              );
            })}
          </div>
        )
      ) : (
        <div className="px-5">
          <NutritionOverview
            meals={foodMeals}
            profileId={profileId}
            reportTitle={displayName}
            onNotify={notify}
          />
        </div>
      )}

      {/* Settings Sheet Modal (1:1 SettingsSheetView) */}
      {showSettingsSheet && (
        <div role="dialog" aria-modal="true" className="fixed inset-0 z-50 overflow-y-auto bg-background px-5 pb-14 pt-4">
          <div className="mx-auto max-w-[480px] space-y-5">
            <div className="flex items-center justify-between">
              <span className="w-12" />
              <h2 className="font-head text-base font-semibold text-foreground">{t("ตั้งค่า", "Settings")}</h2>
              <button
                type="button"
                onClick={() => setShowSettingsSheet(false)}
                className="w-12 cursor-pointer text-right text-sm font-semibold text-foreground"
              >
                {t("เสร็จ", "Done")}
              </button>
            </div>

            {/* 1. Account Card */}
            <Link
              href="/login"
              onClick={() => setShowSettingsSheet(false)}
              className="glass-panel flex items-center gap-3.5 rounded-[24px] p-4 transition-transform active:scale-97"
            >
              {user ? (
                <>
                  <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-primary text-base font-bold text-primary-foreground">
                    {avatarInitial}
                  </span>
                  <div className="min-w-0 flex-1 space-y-0.5">
                    <p className="truncate text-sm font-semibold text-foreground">{displayName}</p>
                    <p className="truncate text-xs text-muted-foreground">
                      {user.email} · {t("ซิงก์เปิดอยู่", "Sync enabled")}
                    </p>
                  </div>
                </>
              ) : (
                <>
                  <UserCircle2 className="h-[38px] w-[38px] shrink-0 text-foreground" strokeWidth={1.6} />
                  <div className="min-w-0 flex-1 space-y-0.5">
                    <p className="text-sm font-bold text-foreground">{t("เข้าสู่ระบบ", "Sign in")}</p>
                    <p className="text-xs text-muted-foreground">{t("ซิงก์รูปและมื้ออาหารข้ามเครื่อง", "Sync photos and meals across devices")}</p>
                  </div>
                </>
              )}
              <ChevronRight className="h-3.5 w-3.5 text-muted-foreground/60" />
            </Link>

            {/* 2. Unified Preferences Card (Theme, Language, Plate Profile, On-Device AI) */}
            <div className="ceramic-card divide-y divide-border overflow-hidden rounded-[24px]">
              {/* Theme */}
              <div className="flex items-center justify-between gap-3 px-[18px] py-3.5">
                <p className="shrink-0 text-sm font-semibold text-foreground">{t("ธีม", "Theme")}</p>
                <div className="grid w-[210px] grid-cols-3 gap-1 rounded-full bg-(--pill) p-1">
                  {THEME_OPTIONS.map((opt) => {
                    const active = themeMode === opt.id;
                    return (
                      <button
                        key={opt.id}
                        type="button"
                        onClick={() => setThemeMode(opt.id)}
                        className={`cursor-pointer rounded-full py-1.5 text-xs font-bold transition-all ${
                          active ? "bg-(--pill-selected) text-foreground" : "text-muted-foreground"
                        }`}
                      >
                        {opt.label}
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Language */}
              <div className="flex items-center justify-between gap-3 px-[18px] py-3.5">
                <p className="shrink-0 text-sm font-semibold text-foreground">{t("ภาษา", "Language")}</p>
                <div className="grid w-[148px] grid-cols-2 gap-1 rounded-full bg-(--pill) p-1">
                  {(
                    [
                      { id: "th", label: "ไทย" },
                      { id: "en", label: "EN" },
                    ] as { id: Locale; label: string }[]
                  ).map((opt) => {
                    const active = locale === opt.id;
                    return (
                      <button
                        key={opt.id}
                        type="button"
                        onClick={() => setLocale(opt.id)}
                        className={`cursor-pointer rounded-full py-1.5 text-xs font-bold transition-all ${
                          active ? "bg-(--pill-selected) text-foreground" : "text-muted-foreground"
                        }`}
                      >
                        {opt.label}
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Plate Profile */}
              <div className="space-y-2.5 px-[18px] py-4">
                <div className="flex items-center justify-between gap-2">
                  <p className="shrink-0 text-sm font-semibold text-foreground">{t("โปรไฟล์จาน", "Plate target")}</p>
                  <span className="num truncate text-[11px] font-medium text-muted-foreground">
                    {t("ผัก", "V")} {formatPct(prof.target.veg)} · {t("แป้ง", "C")} {formatPct(prof.target.carb)} · {t("โปรตีน", "P")}{" "}
                    {formatPct(prof.target.protein)}%
                  </span>
                </div>
                <ProfilePicker value={profileId} onChange={(next) => void handleProfileChange(next)} />
              </div>

              {/* On-Device AI */}
              <div className="flex items-center justify-between gap-3 px-[18px] py-3.5">
                <div className="min-w-0">
                  <p className="text-sm font-semibold text-foreground">On-Device AI</p>
                  <p className="truncate text-xs text-muted-foreground">
                    {t("ประมวลผลบนเครื่อง", "Process locally on device")}
                  </p>
                </div>
                <button
                  type="button"
                  role="switch"
                  aria-checked={onDeviceOnly}
                  aria-label="On-Device AI"
                  onClick={() => {
                    const next = !onDeviceOnly;
                    setOnDeviceOnly(next);
                    setCloudConfig({ mode: next ? "local" : "auto" });
                    notify(
                      next
                        ? t("ใช้ AI บนเครื่องอย่างเดียวแล้ว", "Switched to on-device AI only")
                        : t("เปิดโหมด Hybrid Cloud + Local", "Enabled Hybrid Cloud + Local mode"),
                    );
                  }}
                  className={`relative h-[31px] w-[51px] shrink-0 cursor-pointer rounded-full transition-colors ${
                    onDeviceOnly ? "bg-brand" : "bg-(--track)"
                  }`}
                >
                  <span
                    className={`absolute top-[2px] left-[2px] h-[27px] w-[27px] rounded-full bg-white shadow-sm transition-transform ${
                      onDeviceOnly ? "translate-x-[20px]" : "translate-x-0"
                    }`}
                  />
                </button>
              </div>
            </div>

            {/* 5. Grouped Links Card */}
            <div className="ceramic-card overflow-hidden rounded-[24px] p-0.5">
              {user && (
                <>
                  <button
                    type="button"
                    onClick={() => {
                      setNameDraft(displayName);
                      setEditingName((v) => !v);
                    }}
                    className="flex w-full cursor-pointer items-center gap-3 px-3.5 py-[13px] text-left"
                  >
                    <span className="grid h-[30px] w-[30px] shrink-0 place-items-center rounded-[12px] bg-foreground/12 text-foreground">
                      <Pencil className="h-3.5 w-3.5" />
                    </span>
                    <span className="text-sm font-medium text-foreground">{t("เปลี่ยนชื่อแสดงผล", "Edit display name")}</span>
                    <span className="ml-auto flex items-center gap-1.5 text-xs text-muted-foreground">
                      {displayName}
                      <ChevronRight className="h-3.5 w-3.5 text-muted-foreground/60" />
                    </span>
                  </button>

                  {editingName && (
                    <div className="flex items-center gap-2 border-t border-border px-3.5 py-3">
                      <input
                        type="text"
                        value={nameDraft}
                        onChange={(e) => setNameDraft(e.target.value)}
                        placeholder={t("เช่น คุณสมชาย, แม่แดง", "e.g., Alex, Mom")}
                        className="h-10 flex-1 rounded-[12px] border border-border bg-(--pill) px-3 text-sm text-foreground outline-none"
                      />
                      <button
                        type="button"
                        onClick={() => void handleSaveName()}
                        className="h-10 cursor-pointer rounded-full bg-primary px-4 text-xs font-semibold text-primary-foreground"
                      >
                        {t("บันทึก", "Save")}
                      </button>
                    </div>
                  )}

                  <hr className="ml-[54px] border-border" />
                </>
              )}

              <Link
                href="/care"
                onClick={() => setShowSettingsSheet(false)}
                className="flex w-full items-center gap-3 px-3.5 py-[13px] text-left"
              >
                <span className="grid h-[30px] w-[30px] shrink-0 place-items-center rounded-[12px] bg-prot/12 text-prot">
                  <Heart className="h-3.5 w-3.5" />
                </span>
                <span className="text-sm font-medium text-foreground">{t("ครอบครัว / ผู้ดูแล", "Family / Caregivers")}</span>
                <span className="ml-auto flex items-center gap-1.5 text-xs text-muted-foreground">
                  {links.length > 0 && <span className="num">{links.length}</span>}
                  <ChevronRight className="h-3.5 w-3.5 text-muted-foreground/60" />
                </span>
              </Link>

              <hr className="ml-[54px] border-border" />

              <button
                type="button"
                disabled={meals.length === 0}
                onClick={() => setConfirmClearLocal(true)}
                className="flex w-full cursor-pointer items-center gap-3 px-3.5 py-[13px] text-left disabled:cursor-default"
              >
                <span
                  className={`grid h-[30px] w-[30px] shrink-0 place-items-center rounded-[12px] bg-(--pill) ${
                    meals.length === 0 ? "text-muted-foreground" : "text-destructive"
                  }`}
                >
                  <Trash2 className="h-[15px] w-[15px]" />
                </span>
                <span className="text-sm font-medium text-foreground">{t("ข้อมูลในเครื่อง", "Local data")}</span>
                <span className="num ml-auto text-xs text-muted-foreground">
                  {t(`${meals.length} มื้อ`, `${meals.length} meals`)}
                </span>
              </button>

              {user && (
                <>
                  <hr className="ml-[54px] border-border" />

                  <button
                    type="button"
                    disabled={isDeletingAccount}
                    onClick={() => setConfirmDeleteAccount(true)}
                    className="flex w-full cursor-pointer items-center gap-3 px-3.5 py-[13px] text-left"
                  >
                    <span className="grid h-[30px] w-[30px] shrink-0 place-items-center rounded-[12px] bg-(--pill) text-destructive">
                      <User className="h-[15px] w-[15px]" />
                    </span>
                    <span className="text-sm font-medium text-destructive">
                      {isDeletingAccount ? t("กำลังลบบัญชี...", "Deleting account...") : t("ลบบัญชี", "Delete account")}
                    </span>
                  </button>
                </>
              )}
            </div>

            {confirmClearLocal && (
              <div className="ceramic-card space-y-3 rounded-[20px] border-destructive/30 p-4">
                <p className="text-xs font-semibold text-foreground">{t("ลบประวัติมื้ออาหารทั้งหมดในเครื่อง?", "Clear all local meal history?")}</p>
                <div className="flex gap-2">
                  <button
                    type="button"
                    onClick={async () => {
                      await clearLocalMeals();
                      setConfirmClearLocal(false);
                      notify(t("ลบข้อมูลในเครื่องแล้ว", "Local data cleared"));
                    }}
                    className="h-10 flex-1 cursor-pointer rounded-full bg-destructive text-xs font-semibold text-destructive-foreground"
                  >
                    {t("ลบทั้งหมด", "Delete all")}
                  </button>
                  <button
                    type="button"
                    onClick={() => setConfirmClearLocal(false)}
                    className="h-10 cursor-pointer rounded-full bg-(--pill) px-4 text-xs font-semibold text-foreground"
                  >
                    {t("ยกเลิก", "Cancel")}
                  </button>
                </div>
              </div>
            )}

            {confirmDeleteAccount && (
              <div className="ceramic-card space-y-3 rounded-[20px] border-destructive/30 p-4">
                <p className="text-xs leading-relaxed text-foreground">
                  {t(
                    "ลบบัญชีถาวร? โปรไฟล์ มื้ออาหาร รูปภาพ และการเชื่อมต่อผู้ดูแลของบัญชีนี้จะถูกลบถาวร และกู้คืนไม่ได้",
                    "Permanently delete account? Your profile, meals, photos, and caregiver links will be permanently erased and cannot be recovered.",
                  )}
                </p>
                <div className="flex gap-2">
                  <button
                    type="button"
                    onClick={() => void handleDeleteAccount()}
                    className="h-10 flex-1 cursor-pointer rounded-full bg-destructive text-xs font-semibold text-destructive-foreground"
                  >
                    {t("ลบบัญชีและข้อมูลทั้งหมด", "Delete account & all data")}
                  </button>
                  <button
                    type="button"
                    onClick={() => setConfirmDeleteAccount(false)}
                    className="h-10 cursor-pointer rounded-full bg-(--pill) px-4 text-xs font-semibold text-foreground"
                  >
                    {t("ยกเลิก", "Cancel")}
                  </button>
                </div>
              </div>
            )}

            {/* 4. Medical Disclaimer */}
            <p className="px-1 text-center text-[11px] leading-relaxed text-muted-foreground">
              {t(
                "ใช้ติดตามสัดส่วนอาหารทั่วไป ไม่ใช่คำแนะนำทางการแพทย์",
                "For general nutrition tracking only, not medical advice.",
              )}
            </p>
          </div>
        </div>
      )}
    </div>
  );
}
