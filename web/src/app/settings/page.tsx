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
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { MealMediaImg } from "@/components/meal-media-img";
import { NutritionOverview } from "@/components/nutrition-overview";
import { ProfilePicker } from "@/components/profile-picker";
import { useTheme, type ThemeMode } from "@/components/theme-provider";
import {
  dailyBalance,
  dominantGroup,
  formatCaregiverSummary,
  formatPct,
  getProfile,
  type PlateRatio,
  type ProfileId,
} from "@/lib/plate";
import { cloudConfig, setCloudConfig } from "@/lib/segment";
import { mealHref } from "@/lib/routes";
import { clearLocalMeals, deleteMyAccount, setPref, updateMyProfile } from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

type ProfileHighlight = "all" | "balanced" | "veg" | "protein" | "snack";

const HIGHLIGHTS: { id: ProfileHighlight; title: string }[] = [
  { id: "all", title: "ทั้งหมด" },
  { id: "balanced", title: "ครบ 3 หมวด" },
  { id: "veg", title: "เน้นผัก" },
  { id: "protein", title: "โปรตีน" },
  { id: "snack", title: "ของว่าง" },
];

const THEME_OPTIONS: { id: ThemeMode; label: string }[] = [
  { id: "dark", label: "มืด" },
  { id: "light", label: "สว่าง" },
  { id: "system", label: "ตามระบบ" },
];

const FULL_MONTHS_TH = ["มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน", "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"];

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
  const { triggerCapture, notify } = useMealCapture();
  const { mode: themeMode, setMode: setThemeMode } = useTheme();
  const { meals, profileId, setProfileId, links, profilesById, reload } = useKinWhyData();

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

  const handle = user?.email?.split("@")[0] || "ผู้ใช้งานทั่วไป";
  const displayName =
    (user && profilesById[user.id]?.display_name) ||
    (user?.user_metadata?.full_name as string | undefined) ||
    (user ? handle : "ผู้ใช้งานทั่วไป");
  const avatarInitial = displayName.trim().charAt(0).toUpperCase() || "K";

  const { activeDaysCount, lifetimeAvgScore, todaySummary } = useMemo(() => {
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

    const todayKey = startOfDayKey(Date.now());
    const todayScored = (grouped.get(todayKey) ?? []).filter(
      (m) => m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
    );
    const todayBal = dailyBalance(todayScored, profileId);
    const now = new Date();
    const dateText = `${now.getDate()} ${FULL_MONTHS_TH[now.getMonth()]} ${now.getFullYear() + 543}`;
    const main = todayScored.filter((m) => m.mealWeight >= 0.8).length;
    const summary = todayBal
      ? formatCaregiverSummary({
          dateText,
          balance: todayBal,
          mainCount: main,
          snackCount: todayScored.length - main,
          profile: profileId,
        })
      : null;

    return { activeDaysCount: grouped.size, lifetimeAvgScore: avg, todaySummary: summary };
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
    notify(`ตั้งเป้าหมายจานเป็น ${getProfile(next).code} แล้ว`);
  };

  const handleShareToday = async () => {
    if (!todaySummary) {
      notify("บันทึกมื้อแรกของวันนี้เพื่อสร้างสรุปแชร์");
      return;
    }
    if (navigator.share) {
      await navigator.share({ title: "KinWhy AI สรุปวันนี้", text: todaySummary }).catch(() => {});
    } else {
      await navigator.clipboard.writeText(todaySummary).catch(() => {});
      notify("คัดลอกสรุปส่ง LINE แล้ว");
    }
  };

  const handleSaveName = async () => {
    const trimmed = nameDraft.trim();
    const supabase = getSupabaseBrowserClient();
    if (!trimmed || !user || !supabase) return;
    const ok = await updateMyProfile(supabase, user.id, { display_name: trimmed });
    if (ok) {
      notify("อัปเดตชื่อแสดงผลแล้ว");
      setEditingName(false);
      await reload();
    } else {
      notify("บันทึกชื่อไม่สำเร็จ");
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
      notify("ลบบัญชีและข้อมูลทั้งหมดแล้ว");
    } else {
      notify("ลบบัญชีไม่สำเร็จ ลองใหม่อีกครั้ง");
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
          aria-label="เพิ่มมื้ออาหาร"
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
          aria-label="ตั้งค่า"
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
              <p className="text-[11px] font-medium text-muted-foreground">มื้อทั้งหมด</p>
            </div>
            <div>
              <p className="num text-[17px] font-bold leading-tight text-foreground">
                {lifetimeAvgScore ?? "—"}
              </p>
              <p className="text-[11px] font-medium text-muted-foreground">เฉลี่ยรวม</p>
            </div>
            <div>
              <p className="num text-[17px] font-bold leading-tight text-foreground">{activeDaysCount}</p>
              <p className="text-[11px] font-medium text-muted-foreground">วันที่บันทึก</p>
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
          <span>โปรไฟล์ {prof.code} · {prof.short_th}</span>
        </button>
      </div>

      {/* IG Action Buttons Row: ตั้งค่าโปรไฟล์ | แชร์สรุปวันนี้ | user-plus */}
      <div className="flex items-center gap-2 px-5">
        <button
          type="button"
          onClick={() => setShowSettingsSheet(true)}
          className="flex-1 cursor-pointer rounded-[12px] border border-border bg-(--pill) py-[9px] text-xs font-bold text-foreground transition-transform active:scale-96"
        >
          ตั้งค่าโปรไฟล์
        </button>
        <button
          type="button"
          onClick={() => void handleShareToday()}
          className={`flex-1 cursor-pointer rounded-[12px] border border-border py-[9px] text-xs font-bold transition-transform active:scale-96 ${
            todaySummary
              ? "bg-(--pill) text-foreground"
              : "bg-(--pill)/60 text-muted-foreground"
          }`}
        >
          แชร์สรุปวันนี้
        </button>
        <Link
          href="/care?follow=1"
          aria-label="ติดตามผู้อื่นด้วยรหัส"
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
            aria-label="รูปอาหาร"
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
            aria-label="ภาพรวมสถิติ"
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
            <p className="text-sm font-semibold text-foreground">ยังไม่มีภาพอาหารในหมวดนี้</p>
            <p className="text-xs text-muted-foreground">กดปุ่มกล้องด้านล่างเพื่อบันทึกมื้ออาหาร</p>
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
                    alt="ภาพอาหาร"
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
                      รอง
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
              <h2 className="font-head text-base font-semibold text-foreground">ตั้งค่า</h2>
              <button
                type="button"
                onClick={() => setShowSettingsSheet(false)}
                className="w-12 cursor-pointer text-right text-sm font-semibold text-foreground"
              >
                เสร็จ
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
                      {user.email} · ซิงก์เปิดอยู่
                    </p>
                  </div>
                </>
              ) : (
                <>
                  <UserCircle2 className="h-[38px] w-[38px] shrink-0 text-foreground" strokeWidth={1.6} />
                  <div className="min-w-0 flex-1 space-y-0.5">
                    <p className="text-sm font-bold text-foreground">เข้าสู่ระบบ</p>
                    <p className="text-xs text-muted-foreground">ซิงก์รูปและมื้ออาหารข้ามเครื่อง</p>
                  </div>
                </>
              )}
              <ChevronRight className="h-3.5 w-3.5 text-muted-foreground/60" />
            </Link>

            {/* 2. Theme Card (มืด | สว่าง | ตามระบบ) */}
            <div className="ceramic-card space-y-3 rounded-[24px] p-[18px]">
              <div className="flex items-center justify-between">
                <p className="text-sm font-bold text-foreground">ธีมหน้าจอ</p>
                <span className="text-xs text-muted-foreground">Liquid Glass</span>
              </div>
              <div className="grid grid-cols-3 gap-1 rounded-full bg-(--pill) p-1">
                {THEME_OPTIONS.map((opt) => {
                  const active = themeMode === opt.id;
                  return (
                    <button
                      key={opt.id}
                      type="button"
                      onClick={() => setThemeMode(opt.id)}
                      className={`cursor-pointer rounded-full py-[9px] text-xs font-bold transition-all ${
                        active ? "bg-(--pill-selected) text-foreground" : "text-muted-foreground"
                      }`}
                    >
                      {opt.label}
                    </button>
                  );
                })}
              </div>
            </div>

            {/* 3. Profile Card */}
            <div className="ceramic-card space-y-3 rounded-[24px] p-[18px]">
              <div className="flex items-center justify-between gap-2">
                <p className="shrink-0 text-sm font-bold text-foreground">โปรไฟล์จาน</p>
                <span className="truncate text-xs text-muted-foreground">{prof.label_th}</span>
              </div>
              <p className="text-xs text-muted-foreground">
                ใช้กำหนดเป้าสัดส่วนจานเพื่อคำนวณคะแนนของคุณ
              </p>
              <ProfilePicker value={profileId} onChange={(next) => void handleProfileChange(next)} />
              <p className="num text-xs text-muted-foreground">
                เป้าหมาย ผัก {formatPct(prof.target.veg)}% · แป้ง {formatPct(prof.target.carb)}% · โปรตีน{" "}
                {formatPct(prof.target.protein)}%
              </p>
            </div>

            {/* 4. Privacy Card (iOS Switch) */}
            <div className="ceramic-card flex items-center justify-between gap-3 rounded-[24px] p-[18px]">
              <div className="space-y-0.5">
                <p className="text-sm font-bold text-foreground">ความเป็นส่วนตัว (On-Device AI)</p>
                <p className="text-xs leading-relaxed text-muted-foreground">
                  รันโมเดล SegFormer บนเครื่อง 100% โดยไม่ส่งรูปขึ้น Cloud AI
                </p>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={onDeviceOnly}
                aria-label="ความเป็นส่วนตัว (On-Device AI)"
                onClick={() => {
                  const next = !onDeviceOnly;
                  setOnDeviceOnly(next);
                  setCloudConfig({ mode: next ? "local" : "auto" });
                  notify(next ? "ใช้ AI บนเครื่องอย่างเดียวแล้ว" : "เปิดโหมด Hybrid Cloud + Local");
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
                    <span className="text-sm font-medium text-foreground">เปลี่ยนชื่อแสดงผล</span>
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
                        placeholder="เช่น คุณสมชาย, แม่แดง"
                        className="h-10 flex-1 rounded-[12px] border border-border bg-(--pill) px-3 text-sm text-foreground outline-none"
                      />
                      <button
                        type="button"
                        onClick={() => void handleSaveName()}
                        className="h-10 cursor-pointer rounded-full bg-primary px-4 text-xs font-semibold text-primary-foreground"
                      >
                        บันทึก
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
                <span className="text-sm font-medium text-foreground">ครอบครัว / ผู้ดูแล</span>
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
                <span className="text-sm font-medium text-foreground">ข้อมูลในเครื่อง</span>
                <span className="num ml-auto text-xs text-muted-foreground">{meals.length} มื้อ</span>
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
                      {isDeletingAccount ? "กำลังลบบัญชี..." : "ลบบัญชี"}
                    </span>
                  </button>
                </>
              )}
            </div>

            {confirmClearLocal && (
              <div className="ceramic-card space-y-3 rounded-[20px] border-destructive/30 p-4">
                <p className="text-xs font-semibold text-foreground">ลบประวัติมื้ออาหารทั้งหมดในเครื่อง?</p>
                <div className="flex gap-2">
                  <button
                    type="button"
                    onClick={async () => {
                      await clearLocalMeals();
                      setConfirmClearLocal(false);
                      notify("ลบข้อมูลในเครื่องแล้ว");
                    }}
                    className="h-10 flex-1 cursor-pointer rounded-full bg-destructive text-xs font-semibold text-destructive-foreground"
                  >
                    ลบทั้งหมด
                  </button>
                  <button
                    type="button"
                    onClick={() => setConfirmClearLocal(false)}
                    className="h-10 cursor-pointer rounded-full bg-(--pill) px-4 text-xs font-semibold text-foreground"
                  >
                    ยกเลิก
                  </button>
                </div>
              </div>
            )}

            {confirmDeleteAccount && (
              <div className="ceramic-card space-y-3 rounded-[20px] border-destructive/30 p-4">
                <p className="text-xs leading-relaxed text-foreground">
                  ลบบัญชีถาวร? โปรไฟล์ มื้ออาหาร รูปภาพ และการเชื่อมต่อผู้ดูแลของบัญชีนี้จะถูกลบถาวร และกู้คืนไม่ได้
                </p>
                <div className="flex gap-2">
                  <button
                    type="button"
                    onClick={() => void handleDeleteAccount()}
                    className="h-10 flex-1 cursor-pointer rounded-full bg-destructive text-xs font-semibold text-destructive-foreground"
                  >
                    ลบบัญชีและข้อมูลทั้งหมด
                  </button>
                  <button
                    type="button"
                    onClick={() => setConfirmDeleteAccount(false)}
                    className="h-10 cursor-pointer rounded-full bg-(--pill) px-4 text-xs font-semibold text-foreground"
                  >
                    ยกเลิก
                  </button>
                </div>
              </div>
            )}

            {/* 6. Medical Disclaimer */}
            <p className="px-1 text-[11px] leading-relaxed text-muted-foreground">
              KinWhy AI ให้ข้อมูลโภชนาการทั่วไปจากภาพถ่ายเพื่อช่วยติดตามสัดส่วนอาหาร ไม่ใช่การวินิจฉัย รักษา หรือคำแนะนำทางการแพทย์ หากมีโรคประจำตัวหรือต้องควบคุมอาหารเฉพาะ โปรดปรึกษาแพทย์หรือนักกำหนดอาหาร
            </p>
          </div>
        </div>
      )}
    </div>
  );
}
