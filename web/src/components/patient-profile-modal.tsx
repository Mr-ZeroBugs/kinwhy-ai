"use client";

import React, { useMemo, useState } from "react";
import Link from "next/link";
import {
  BarChart2,
  ChevronLeft,
  Coffee,
  Drumstick,
  Image as ImageIcon,
  LayoutGrid,
  Leaf,
  Sparkles,
  Wheat,
} from "lucide-react";
import { useLanguage } from "@/components/language-provider";
import { MealMediaImg } from "@/components/meal-media-img";
import { NutritionOverview } from "@/components/nutrition-overview";
import { dailyBalance, dominantGroup, getProfile, type ProfileId } from "@/lib/plate";
import { mealHref } from "@/lib/routes";
import type { CaregiverLink, StoredMeal } from "@/lib/store";

type FilterMode = "all" | "balanced" | "veg" | "carb" | "protein" | "snack";

function startOfDayKey(ts: number): string {
  const d = new Date(ts);
  return `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;
}

export function PatientProfileModal({
  link,
  displayName,
  meals,
  profileId,
  nickname,
  nicknameTag,
  onSaveNickname,
  onNotify,
  onClose,
}: {
  link: CaregiverLink;
  displayName: string;
  meals: StoredMeal[];
  profileId: ProfileId;
  nickname: string;
  nicknameTag: string | null;
  onSaveNickname: (nextLabel: string) => void;
  onNotify?: (msg: string) => void;
  onClose: () => void;
}) {
  const { t } = useLanguage();
  const [activeTab, setActiveTab] = useState<"photos" | "overview">("photos");
  const [activeHighlight, setActiveHighlight] = useState<FilterMode>("all");
  const [showRename, setShowRename] = useState(false);
  const [renameDraft, setRenameDraft] = useState(nickname);

  const FILTERS: { id: FilterMode; title: string }[] = [
    { id: "all", title: t("ทั้งหมด", "All") },
    { id: "balanced", title: t("ครบ 3 หมวด", "Balanced") },
    { id: "veg", title: t("เน้นผัก", "Veg") },
    { id: "carb", title: t("เน้นแป้ง", "Carbs") },
    { id: "protein", title: t("โปรตีน", "Protein") },
    { id: "snack", title: t("ของว่าง", "Snacks") },
  ];

  const prof = getProfile(profileId);

  const allFoodMeals = useMemo(
    () =>
      meals
        .filter((m) => m.status === "done" && m.isFood)
        .slice()
        .sort((a, b) => b.createdAt - a.createdAt),
    [meals],
  );

  const { lifetimeAvg, activeDays } = useMemo(() => {
    const grouped = new Map<string, StoredMeal[]>();
    for (const m of allFoodMeals) {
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
    return { lifetimeAvg: avg, activeDays: grouped.size };
  }, [allFoodMeals, profileId]);

  const filteredMeals = useMemo(() => {
    const hasRatio = (m: StoredMeal) => m.ratio.veg + m.ratio.carb + m.ratio.protein > 0;
    switch (activeHighlight) {
      case "all":
        return allFoodMeals;
      case "balanced":
        return allFoodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "balanced");
      case "veg":
        return allFoodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "veg");
      case "carb":
        return allFoodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "carb");
      case "protein":
        return allFoodMeals.filter((m) => hasRatio(m) && dominantGroup(m.ratio) === "protein");
      case "snack":
        return allFoodMeals.filter((m) => m.mealType !== "main_meal");
    }
  }, [activeHighlight, allFoodMeals]);

  const renderFilterIcon = (id: FilterMode, active: boolean) => {
    const cls = `h-[18px] w-[18px] ${active ? "text-foreground" : "text-muted-foreground"}`;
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
    <div
      role="dialog"
      aria-modal="true"
      aria-label={displayName}
      className="fixed inset-0 z-50 overflow-y-auto bg-background pb-10"
    >
      <div className="mx-auto max-w-[480px] space-y-4 pt-3">
        {/* Top Bar: Back | displayName | spacer */}
        <header className="flex items-center justify-between px-5">
          <button
            type="button"
            onClick={onClose}
            aria-label={t("ปิด", "Close")}
            className="grid h-[34px] w-[34px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground transition-transform active:scale-95"
          >
            <ChevronLeft className="h-5 w-5" />
          </button>

          <h2 className="font-head max-w-[200px] truncate text-base font-semibold text-foreground">
            {displayName}
          </h2>

          <span className="w-[34px]" />
        </header>

        {/* Inline Nickname Editor */}
        {showRename && (
          <div className="mx-5 ceramic-card space-y-2.5 rounded-[20px] p-4">
            <p className="text-xs font-semibold text-foreground">{t("ตั้งชื่อเล่นช่วยจำ", "Set nickname")}</p>
            <input
              type="text"
              value={renameDraft}
              onChange={(e) => setRenameDraft(e.target.value)}
              placeholder={t("เช่น คุณคิงคนไข้, แม่ที่บ้าน", "e.g., Mom, Grandpa")}
              className="h-11 w-full rounded-[12px] border border-border bg-(--pill) px-3 text-sm text-foreground outline-none"
            />
            <p className="text-[11px] text-muted-foreground">
              {t(
                "จะแสดงเป็น #ชื่อเล่น เฉพาะในเครื่องของคุณ (ลบข้อความออกเพื่อล้างชื่อเล่น)",
                "Shown as #nickname on this device only (clear text to remove).",
              )}
            </p>
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => {
                  onSaveNickname(renameDraft);
                  setShowRename(false);
                }}
                className="h-9 flex-1 cursor-pointer rounded-full bg-primary text-xs font-semibold text-primary-foreground"
              >
                {t("บันทึก", "Save")}
              </button>
              <button
                type="button"
                onClick={() => setShowRename(false)}
                className="h-9 cursor-pointer rounded-full bg-(--pill) px-4 text-xs font-semibold text-foreground"
              >
                {t("ยกเลิก", "Cancel")}
              </button>
            </div>
          </div>
        )}

        {/* Header Section: 78x78 Avatar + Name/Badges + 3 Stat Columns */}
        <section className="flex items-center gap-[18px] px-5">
          <div className="grid h-[78px] w-[78px] shrink-0 place-items-center rounded-full bg-(--pill) text-[30px] font-bold text-foreground">
            {displayName.trim().charAt(0).toUpperCase() || "K"}
          </div>

          <div className="min-w-0 flex-1 space-y-2.5">
            <div className="space-y-1">
              <p className="truncate text-sm font-bold text-foreground">{displayName}</p>
              <div className="flex flex-wrap items-center gap-1.5">
                <button
                  type="button"
                  onClick={() => {
                    setRenameDraft(nickname);
                    setShowRename((v) => !v);
                  }}
                  className={
                    nicknameTag
                      ? "cursor-pointer rounded-full bg-accent px-2 py-0.5 text-[11px] font-bold text-foreground"
                      : "cursor-pointer rounded-full border border-border bg-(--pill) px-2 py-0.5 text-[11px] font-semibold text-muted-foreground"
                  }
                >
                  {nicknameTag ?? t("+ ตั้งชื่อเล่น", "+ Nickname")}
                </button>
                <span className="num rounded-full bg-(--pill) px-2 py-0.5 font-mono text-[11px] font-semibold text-muted-foreground">
                  {t(`รหัส ${link.invite_code}`, `Code ${link.invite_code}`)}
                </span>
              </div>
            </div>

            <div className="grid grid-cols-3 text-left">
              <div>
                <p className="num text-[17px] font-bold leading-tight text-foreground">
                  {allFoodMeals.length}
                </p>
                <p className="text-[11px] font-medium text-muted-foreground">{t("มื้อทั้งหมด", "Total meals")}</p>
              </div>
              <div>
                <p className="num text-[17px] font-bold leading-tight text-foreground">
                  {lifetimeAvg !== null ? `${lifetimeAvg}%` : "—"}
                </p>
                <p className="text-[11px] font-medium text-muted-foreground">{t("เฉลี่ยรวม", "Overall avg")}</p>
              </div>
              <div>
                <p className="num text-[17px] font-bold leading-tight text-foreground">{activeDays}</p>
                <p className="text-[11px] font-medium text-muted-foreground">{t("วันที่บันทึก", "Days logged")}</p>
              </div>
            </div>
          </div>
        </section>

        {/* Highlights Filter Row */}
        <div className="overflow-x-auto no-scrollbar">
          <div className="flex items-start gap-3.5 px-5">
            {FILTERS.map((item) => {
              const active = activeHighlight === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setActiveHighlight(item.id)}
                  className="flex w-16 shrink-0 cursor-pointer flex-col items-center gap-1.5"
                >
                  <div
                    className={`grid h-[60px] w-[60px] place-items-center rounded-full ${
                      active ? "border-[2.2px] border-foreground" : "border-[1.2px] border-border"
                    }`}
                  >
                    <span
                      className={`grid h-[52px] w-[52px] place-items-center rounded-full ${
                        active ? "bg-accent" : "bg-(--pill)"
                      }`}
                    >
                      {renderFilterIcon(item.id, active)}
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

        {/* 2-Tab Bar (72px active underline + hairline divider) */}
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
                className={`h-[1.8px] w-[72px] ${
                  activeTab === "photos" ? "bg-foreground" : "bg-transparent"
                }`}
              />
            </button>

            <button
              type="button"
              onClick={() => setActiveTab("overview")}
              aria-label={t("ภาพรวม", "Overview")}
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
                className={`h-[1.8px] w-[72px] ${
                  activeTab === "overview" ? "bg-foreground" : "bg-transparent"
                }`}
              />
            </button>
          </div>
          <hr className="border-border" />
        </div>

        {/* Content */}
        {activeTab === "photos" ? (
          filteredMeals.length === 0 ? (
            <div className="space-y-2.5 px-5 py-11 text-center">
              <ImageIcon className="mx-auto h-8 w-8 text-muted-foreground/55" strokeWidth={1.5} />
              <p className="text-sm font-semibold text-foreground">{t("ยังไม่มีภาพอาหารในหมวดนี้", "No meal photos in this category")}</p>
              <p className="text-xs text-muted-foreground">{t(`โปรไฟล์ ${prof.code}`, `Profile ${prof.code}`)}</p>
            </div>
          ) : (
            <div className="grid grid-cols-3 gap-0.5">
              {filteredMeals.map((meal) => (
                <Link
                  key={meal.id}
                  href={mealHref(meal.id, { readonly: true, profile: profileId })}
                  className="relative aspect-square overflow-hidden bg-muted"
                >
                  <MealMediaImg
                    blob={meal.photoBlob}
                    fallbackSrc={meal.photoSrc}
                    storagePath={meal.photoPath}
                    alt={t("ภาพอาหาร", "Meal photo")}
                    className="h-full w-full"
                  />
                  {meal.mealType !== "main_meal" && (
                    <span className="absolute bottom-1.5 left-1.5 rounded-full bg-black/55 px-1.5 py-0.5 text-[10px] font-bold text-white">
                      {t("รอง", "Snack")}
                    </span>
                  )}
                </Link>
              ))}
            </div>
          )
        ) : (
          <div className="px-5">
            <NutritionOverview
              meals={allFoodMeals}
              profileId={profileId}
              reportTitle={displayName}
              nicknameTag={nicknameTag}
              onNotify={onNotify}
            />
          </div>
        )}
      </div>
    </div>
  );
}
