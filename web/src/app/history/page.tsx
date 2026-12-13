"use client";

import React, { useMemo, useState } from "react";
import Link from "next/link";
import { Calendar, ChevronLeft, ChevronRight, Utensils, X } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { MealMediaImg } from "@/components/meal-media-img";
import { PlateSvg, ScoreRing } from "@/components/plate-svg";
import { dailyBalance, getProfile, plateSummaryTitle, scoreRatio, scoreWord, thaiDateKey } from "@/lib/plate";
import { putLocalMeal, syncMealToCloud, type StoredMeal } from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { mealHref } from "@/lib/routes";
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

const FULL_MONTHS_TH = ["มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน", "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"];
const SHORT_MONTHS_TH = ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."];
const WEEKDAYS_TH = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"];

function startOfDayKey(ts: number): string {
  const d = new Date(ts);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

function keyToDate(k: string): Date {
  const [y, m, d] = k.split("-").map(Number);
  return new Date(y, (m || 1) - 1, d || 1);
}

function fullDateTh(d: Date): string {
  return `${d.getDate()} ${FULL_MONTHS_TH[d.getMonth()]} ${d.getFullYear() + 543}`;
}

function fmtTime(ts: number): string {
  const d = new Date(ts);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")} น.`;
}

function fmtHmOnly(d: Date): string {
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

function formatCaptureRange(range: { from: number; to: number }): string {
  const from = new Date(range.from);
  const to = new Date(range.to);
  const sameDay =
    from.getFullYear() === to.getFullYear() &&
    from.getMonth() === to.getMonth() &&
    from.getDate() === to.getDate();
  if (sameDay) {
    return `ช่วง ${fmtHmOnly(from)} – ${fmtHmOnly(to)} น.`;
  }
  return `ช่วง ${from.getDate()} ${SHORT_MONTHS_TH[from.getMonth()]} ${fmtHmOnly(from)} – ${to.getDate()} ${SHORT_MONTHS_TH[to.getMonth()]} ${fmtHmOnly(to)}`;
}

function candidateThaiDays(meal: StoredMeal): string[] {
  const keys: string[] = [];
  if (meal.capturedRange) {
    const startKey = thaiDateKey(meal.capturedRange.from);
    const endKey = thaiDateKey(meal.capturedRange.to);
    const [sy, sm, sd] = startKey.split("-").map(Number);
    let cursorMs = Date.UTC(sy, (sm || 1) - 1, sd || 1);
    const [ey, em, ed] = endKey.split("-").map(Number);
    const endMs = Date.UTC(ey, (em || 1) - 1, ed || 1);
    for (let i = 0; i < 7 && cursorMs <= endMs; i++) {
      const d = new Date(cursorMs);
      keys.push(
        `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(d.getUTCDate()).padStart(2, "0")}`,
      );
      cursorMs += 86_400_000;
    }
    if (!keys.includes(endKey)) {
      keys.push(endKey);
    }
  } else {
    keys.push(thaiDateKey(meal.createdAt));
  }
  return keys;
}

function mergeThaiDayWithTime(dayKey: string, baseTs: number): number {
  const [y, m, d] = dayKey.split("-").map(Number);
  const bkk = new Date(baseTs + 7 * 3600 * 1000);
  const hh = bkk.getUTCHours();
  const mm = bkk.getUTCMinutes();
  const ss = bkk.getUTCSeconds();
  return Date.UTC(y, (m || 1) - 1, d || 1, hh, mm, ss) - 7 * 3600 * 1000;
}

function scoreColorVar(score: number): string {
  if (score >= 70) return "var(--good)";
  if (score >= 50) return "var(--ok)";
  return "var(--low)";
}

function mealRowTitle(meal: StoredMeal): string {
  if (!meal.isFood) return "ไม่พบอาหาร";
  if (meal.name && meal.name.trim()) return meal.name;
  if (meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0) {
    return plateSummaryTitle(meal.ratio);
  }
  return "ผลไม้/น้ำ";
}

export default function HistoryPage() {
  const { user } = useAuth();
  const { notify } = useMealCapture();
  const { meals, profileId } = useKinWhyData();
  const prof = getProfile(profileId);

  const now = new Date();
  const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const todayKey = startOfDayKey(todayStart);

  const [monthCursor, setMonthCursor] = useState(() => new Date(now.getFullYear(), now.getMonth(), 1));
  const [selectedDayKey, setSelectedDayKey] = useState<string | null>(null);
  const [showCalendar, setShowCalendar] = useState(false);
  const [dateConfirmMeal, setDateConfirmMeal] = useState<StoredMeal | null>(null);
  const [customDateInput, setCustomDateInput] = useState("");

  const applyConfirmedDate = async (meal: StoredMeal, dayKey: string) => {
    if (!dayKey) return;
    const updatedTs = mergeThaiDayWithTime(dayKey, meal.createdAt);
    const updated: StoredMeal = {
      ...meal,
      createdAt: updatedTs,
      needsDateConfirm: false,
    };
    await putLocalMeal(updated);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase && updated.isFood) {
      const sc =
        updated.ratio.veg + updated.ratio.carb + updated.ratio.protein > 0
          ? scoreRatio(updated.ratio, profileId)
          : null;
      await syncMealToCloud(supabase, user.id, updated, sc).catch(() => {});
    }
    setDateConfirmMeal(null);
    notify("ยืนยันวันที่บันทึกอาหารแล้ว");
  };

  const { groups, dayMap, monthAvgScore, monthGoodDays, monthLoggedDays } = useMemo(() => {
    const map = new Map<string, { id: string; date: Date; meals: StoredMeal[]; balance: ReturnType<typeof dailyBalance> }>();
    const byDay = new Map<string, StoredMeal[]>();
    for (const m of meals) {
      const k = startOfDayKey(m.createdAt);
      const arr = byDay.get(k) ?? [];
      arr.push(m);
      byDay.set(k, arr);
    }

    const sortedKeys = Array.from(byDay.keys()).sort((a, b) => (a < b ? 1 : -1));
    const list: { id: string; date: Date; meals: StoredMeal[]; balance: ReturnType<typeof dailyBalance> }[] = [];

    for (const k of sortedKeys) {
      const dayMeals = (byDay.get(k) ?? []).slice().sort((a, b) => b.createdAt - a.createdAt);
      const scored = dayMeals.filter(
        (m) => m.status === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
      );
      const bal = dailyBalance(scored, profileId);
      const g = { id: k, date: keyToDate(k), meals: dayMeals, balance: bal };
      list.push(g);
      map.set(k, g);
    }

    const ty = monthCursor.getFullYear();
    const tm = monthCursor.getMonth();
    const monthGroups = list.filter((g) => g.date.getFullYear() === ty && g.date.getMonth() === tm);
    const monthScores = monthGroups.map((g) => g.balance?.score).filter((s): s is number => s !== undefined);
    const avg =
      monthScores.length > 0
        ? Math.round(monthScores.reduce((a, b) => a + b, 0) / monthScores.length)
        : null;
    const good = monthScores.filter((s) => s >= 70).length;
    const logged = monthGroups.filter((g) => g.meals.some((m) => m.status === "done" && m.isFood)).length;

    return {
      groups: list,
      dayMap: map,
      monthAvgScore: avg,
      monthGoodDays: good,
      monthLoggedDays: logged,
    };
  }, [meals, monthCursor, profileId]);

  const last7Days = useMemo(() => {
    const items: { key: string; label: string; dayNumber: number; score: number | null; isToday: boolean }[] = [];
    for (let offset = 6; offset >= 0; offset--) {
      const d = new Date(todayStart);
      d.setDate(d.getDate() - offset);
      const k = startOfDayKey(d.getTime());
      items.push({
        key: k,
        label: WEEKDAYS_TH[d.getDay()],
        dayNumber: d.getDate(),
        score: dayMap.get(k)?.balance?.score ?? null,
        isToday: offset === 0,
      });
    }
    return items;
  }, [dayMap, todayStart]);

  const monthCells = useMemo(() => {
    const year = monthCursor.getFullYear();
    const month = monthCursor.getMonth();
    const firstWeekday = new Date(year, month, 1).getDay();
    const daysInMonth = new Date(year, month + 1, 0).getDate();
    const cells: (Date | null)[] = Array(firstWeekday).fill(null);
    for (let day = 1; day <= daysInMonth; day++) {
      cells.push(new Date(year, month, day));
    }
    return cells;
  }, [monthCursor]);

  const canGoNext =
    monthCursor.getFullYear() < now.getFullYear() ||
    (monthCursor.getFullYear() === now.getFullYear() && monthCursor.getMonth() < now.getMonth());

  const renderMealGroupCard = (groupMeals: StoredMeal[]) => (
    <div className="ceramic-card overflow-hidden rounded-[24px] p-0.5">
      {groupMeals.map((meal, idx) => {
        const hasRatio = meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0;
        return (
          <React.Fragment key={meal.id}>
            <Link
              href={mealHref(meal.id)}
              className="flex items-center gap-3 px-3.5 py-3 transition-colors active:bg-accent"
            >
              <MealMediaImg
                blob={meal.photoBlob}
                fallbackSrc={meal.photoSrc}
                storagePath={meal.photoPath}
                alt={mealRowTitle(meal)}
                className="h-12 w-12 shrink-0 rounded-[12px]"
              />

              <div className="min-w-0 flex-1 space-y-0.5">
                <div className="flex items-center gap-1.5">
                  <span className="truncate text-sm font-semibold text-foreground">
                    {mealRowTitle(meal)}
                  </span>
                  {meal.mealType !== "main_meal" && (
                    <span className="shrink-0 rounded-full bg-muted px-1.5 py-0.5 text-[11px] font-semibold text-muted-foreground">
                      ของว่าง
                    </span>
                  )}
                  {meal.capturedRange && (
                    <span className="shrink-0 rounded-full bg-muted px-1.5 py-0.5 text-[11px] font-semibold text-muted-foreground">
                      ซิงก์ออฟไลน์
                    </span>
                  )}
                  {meal.needsDateConfirm && (
                    <button
                      type="button"
                      onClick={(e) => {
                        e.preventDefault();
                        e.stopPropagation();
                        setCustomDateInput(thaiDateKey(meal.createdAt));
                        setDateConfirmMeal(meal);
                      }}
                      className="shrink-0 cursor-pointer rounded-full bg-ok/15 px-2 py-0.5 text-[11px] font-bold text-ok"
                    >
                      ยืนยันวัน
                    </button>
                  )}
                </div>
                <p className="num text-[11px] text-muted-foreground">
                  {meal.capturedRange ? formatCaptureRange(meal.capturedRange) : fmtTime(meal.createdAt)}
                </p>
              </div>

              {meal.status === "done" && meal.isFood && hasRatio && (
                <PlateSvg ratio={meal.ratio} size={34} target={prof.target} />
              )}

              <ChevronRight className="h-3.5 w-3.5 shrink-0 text-muted-foreground/60" />
            </Link>

            {idx < groupMeals.length - 1 && <hr className="ml-[74px] border-border" />}
          </React.Fragment>
        );
      })}
    </div>
  );

  const selectedGroup = selectedDayKey ? dayMap.get(selectedDayKey) : undefined;

  return (
    <div className="space-y-[18px] px-5 pt-3.5">
      {/* Header matching HistoryView.swift */}
      <header className="flex items-center justify-between">
        <div>
          <h1 className="font-head text-[32px] font-bold leading-tight tracking-tight text-foreground">
            ประวัติ
          </h1>
          <p className="text-xs font-medium text-muted-foreground">สถิติและบันทึกอาหารรายวัน</p>
        </div>

        <button
          type="button"
          onClick={() => setShowCalendar((v) => !v)}
          aria-pressed={showCalendar}
          className={`flex cursor-pointer items-center gap-1.5 rounded-full px-3 py-2 text-xs font-semibold transition-all active:scale-94 ${
            showCalendar
              ? "bg-primary text-primary-foreground"
              : "bg-(--pill) text-foreground"
          }`}
        >
          <Calendar className="h-[13px] w-[13px]" />
          <span>ปฏิทิน</span>
        </button>
      </header>

      {/* Monthly History KPI Strip */}
      <section className="ceramic-card space-y-2.5 rounded-[24px] p-3.5">
        <p suppressHydrationWarning className="text-xs font-semibold text-muted-foreground">
          สรุป{FULL_MONTHS_TH[monthCursor.getMonth()]} {monthCursor.getFullYear() + 543}
        </p>

        <div className="grid grid-cols-3 items-start divide-x divide-border text-center">
          <div className="space-y-0.5 px-1">
            <p className="text-[11px] font-medium text-muted-foreground">เฉลี่ยเดือนนี้</p>
            <p
              className="num font-head text-[22px] font-semibold leading-tight"
              style={{
                color:
                  monthAvgScore !== null ? scoreColorVar(monthAvgScore) : "var(--muted-foreground)",
              }}
            >
              {monthAvgScore !== null ? `${monthAvgScore}%` : "—"}
            </p>
            <p className="text-[10.5px] font-medium leading-tight text-muted-foreground/85">
              ความใกล้เคียงเป้า {prof.code}
            </p>
          </div>

          <div className="space-y-0.5 px-1">
            <p className="text-[11px] font-medium text-muted-foreground">สมดุลดี</p>
            <p
              className="num font-head text-[22px] font-semibold leading-tight"
              style={{ color: monthGoodDays > 0 ? "var(--good)" : "var(--muted-foreground)" }}
            >
              {monthGoodDays}
            </p>
            <p className="num text-[11px] font-medium text-muted-foreground/85">วัน (≥70%)</p>
          </div>

          <div className="space-y-0.5 px-1">
            <p className="text-[11px] font-medium text-muted-foreground">บันทึกแล้ว</p>
            <p className="num font-head text-[22px] font-semibold leading-tight text-foreground">
              {monthLoggedDays}
            </p>
            <p className="text-[11px] font-medium text-muted-foreground/85">วันในเดือนนี้</p>
          </div>
        </div>
      </section>

      {/* Interactive 7-Day Strip (1:1 WeekStripView with day numbers inside 32x32 rings) */}
      <section className="ceramic-card space-y-2.5 rounded-[24px] p-3.5">
        <div className="flex items-center justify-between">
          <p className="text-xs font-semibold text-muted-foreground">7 วันล่าสุด</p>
          {selectedDayKey && (
            <button
              type="button"
              onClick={() => setSelectedDayKey(null)}
              className="cursor-pointer text-[11px] font-semibold text-foreground"
            >
              ดูทั้งหมด
            </button>
          )}
        </div>

        <div className="grid grid-cols-7 gap-1">
          {last7Days.map((day) => {
            const active = selectedDayKey === day.key;
            const ringSize = 32;
            const stroke = day.score !== null ? 3.5 : 2;
            const r = (ringSize - stroke) / 2;
            const circ = 2 * Math.PI * r;
            const pct = day.score !== null ? Math.min(1, Math.max(0.05, day.score / 100)) : 0;
            const color = day.score !== null ? scoreColorVar(day.score) : "var(--muted-foreground)";

            return (
              <button
                key={day.key}
                type="button"
                onClick={() => setSelectedDayKey((cur) => (cur === day.key ? null : day.key))}
                className={`flex cursor-pointer flex-col items-center gap-[5px] rounded-[12px] py-1.5 transition-all active:scale-92 ${
                  active
                    ? "border border-foreground/35 bg-foreground/14"
                    : "border border-transparent"
                }`}
              >
                <div
                  className={`relative grid h-8 w-8 place-items-center transition-transform ${
                    day.isToday || active ? "scale-105" : ""
                  }`}
                >
                  <svg width={ringSize} height={ringSize} className="-rotate-90">
                    {day.score !== null ? (
                      <>
                        <circle
                          cx={ringSize / 2}
                          cy={ringSize / 2}
                          r={r}
                          fill="none"
                          stroke={color}
                          strokeOpacity={0.18}
                          strokeWidth={stroke}
                        />
                        <circle
                          cx={ringSize / 2}
                          cy={ringSize / 2}
                          r={r}
                          fill="none"
                          stroke={color}
                          strokeWidth={stroke}
                          strokeLinecap="round"
                          strokeDasharray={circ}
                          strokeDashoffset={circ * (1 - pct)}
                        />
                      </>
                    ) : (
                      <circle
                        cx={ringSize / 2}
                        cy={ringSize / 2}
                        r={r}
                        fill="none"
                        stroke="currentColor"
                        strokeWidth={stroke}
                        strokeDasharray="2 4"
                        className={active ? "text-foreground/60" : "text-muted-foreground/25"}
                      />
                    )}
                  </svg>
                  <span
                    suppressHydrationWarning
                    className={`num absolute text-[11px] ${
                      day.score !== null
                        ? "font-bold text-foreground"
                        : active
                          ? "font-medium text-foreground"
                          : "font-medium text-muted-foreground"
                    }`}
                  >
                    {day.dayNumber}
                  </span>
                </div>

                <span
                  suppressHydrationWarning
                  className={`text-[11px] ${
                    day.isToday || active
                      ? "font-bold text-foreground"
                      : "font-medium text-muted-foreground"
                  }`}
                >
                  {day.label}
                </span>
              </button>
            );
          })}
        </div>
      </section>

      {/* Expandable Monthly Calendar Card */}
      {showCalendar && (
        <section className="ceramic-card space-y-3.5 rounded-[24px] p-4">
          <div className="flex items-center justify-between">
            <button
              type="button"
              aria-label="เดือนก่อนหน้า"
              onClick={() =>
                setMonthCursor((d) => new Date(d.getFullYear(), d.getMonth() - 1, 1))
              }
              className="grid h-[30px] w-[30px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground transition-transform active:scale-90"
            >
              <ChevronLeft className="h-3.5 w-3.5" />
            </button>

            <h2 suppressHydrationWarning className="font-head text-sm font-bold text-foreground">
              {FULL_MONTHS_TH[monthCursor.getMonth()]} {monthCursor.getFullYear() + 543}
            </h2>

            <button
              type="button"
              disabled={!canGoNext}
              aria-label="เดือนถัดไป"
              onClick={() =>
                canGoNext && setMonthCursor((d) => new Date(d.getFullYear(), d.getMonth() + 1, 1))
              }
              className={`grid h-[30px] w-[30px] place-items-center rounded-full ${
                canGoNext
                  ? "cursor-pointer bg-(--pill) text-foreground active:scale-90"
                  : "cursor-default bg-(--pill)/40 text-muted-foreground/35"
              }`}
            >
              <ChevronRight className="h-3.5 w-3.5" />
            </button>
          </div>

          <div className="grid grid-cols-7 gap-1 text-center text-[11px] font-semibold text-muted-foreground">
            {WEEKDAYS_TH.map((w) => (
              <span key={w}>{w}</span>
            ))}
          </div>

          <div className="grid grid-cols-7 gap-x-1 gap-y-2 text-center">
            {monthCells.map((date, idx) => {
              if (!date) return <span key={`empty-${idx}`} className="h-9" />;
              const k = startOfDayKey(date.getTime());
              const isFuture = date.getTime() > todayStart;
              const isToday = k === todayKey;
              const isSelected = selectedDayKey === k;
              const grp = dayMap.get(k);
              const score = grp?.balance?.score;
              const hasAnyMeal = Boolean(grp && grp.meals.length > 0);

              return (
                <button
                  key={k}
                  type="button"
                  disabled={isFuture}
                  onClick={() => setSelectedDayKey((cur) => (cur === k ? null : k))}
                  className={`flex h-[38px] flex-col items-center justify-center gap-0.5 ${
                    isFuture ? "cursor-default" : "cursor-pointer"
                  }`}
                >
                  <span
                    suppressHydrationWarning
                    className={`num grid h-[30px] w-[30px] place-items-center rounded-full text-[13px] transition-colors ${
                      isSelected
                        ? "bg-primary font-bold text-primary-foreground"
                        : score !== undefined
                          ? "border-2 font-bold text-foreground"
                          : isToday
                            ? "bg-accent font-bold text-foreground"
                            : isFuture
                              ? "font-medium text-muted-foreground/35"
                              : "font-medium text-foreground"
                    }`}
                    style={
                      !isSelected && score !== undefined
                        ? { borderColor: scoreColorVar(score) }
                        : undefined
                    }
                  >
                    {date.getDate()}
                  </span>
                  <span
                    className="h-1 w-1 rounded-full"
                    style={{
                      background:
                        score !== undefined
                          ? scoreColorVar(score)
                          : hasAnyMeal
                            ? "color-mix(in srgb, var(--foreground) 55%, transparent)"
                            : "transparent",
                    }}
                  />
                </button>
              );
            })}
          </div>
        </section>
      )}

      {/* Content: Selected Day OR All Days List / Empty State */}
      {selectedDayKey ? (
        <section className="space-y-3">
          <div className="flex items-center justify-between px-1">
            <h2 className="text-sm font-bold text-foreground">
              {fullDateTh(keyToDate(selectedDayKey))}
            </h2>
            <button
              type="button"
              onClick={() => setSelectedDayKey(null)}
              className="cursor-pointer rounded-full bg-accent px-2.5 py-1 text-xs font-semibold text-foreground"
            >
              ดูทั้งหมด
            </button>
          </div>

          {selectedGroup ? (
            <>
              {selectedGroup.balance && (
                <div className="ceramic-card flex items-center gap-3.5 rounded-[20px] p-3.5">
                  <ScoreRing score={selectedGroup.balance.score} size={52} />
                  <div className="space-y-1">
                    <p className="text-sm font-bold text-foreground">
                      {scoreWord(selectedGroup.balance.score)}
                    </p>
                    <p className="num text-xs font-medium text-muted-foreground">
                      ผัก {Math.round(selectedGroup.balance.ratio.veg)}% · แป้ง{" "}
                      {Math.round(selectedGroup.balance.ratio.carb)}% · โปรตีน{" "}
                      {Math.round(selectedGroup.balance.ratio.protein)}%
                    </p>
                  </div>
                </div>
              )}

              {renderMealGroupCard(selectedGroup.meals)}
            </>
          ) : (
            <div className="glass-panel space-y-2.5 rounded-[24px] py-8 text-center">
              <Utensils className="mx-auto h-[30px] w-[30px] text-muted-foreground/55" strokeWidth={1.6} />
              <p className="text-sm font-semibold text-foreground">ไม่มีบันทึกอาหารในวันนี้</p>
              <p className="text-xs text-muted-foreground">เลือกวันที่มีวงแหวนสีหรือกดดูทั้งหมด</p>
            </div>
          )}
        </section>
      ) : groups.length === 0 ? (
        <div className="glass-panel space-y-2.5 rounded-[24px] py-11 text-center">
          <Calendar className="mx-auto h-9 w-9 text-muted-foreground/60" strokeWidth={1.5} />
          <p className="font-head text-base font-semibold text-foreground">ยังไม่มีประวัติ</p>
          <p className="text-xs text-muted-foreground">มื้ออาหารที่บันทึกจะแสดงเรียงตามวัน</p>
        </div>
      ) : (
        <div className="space-y-4">
          {groups.map((grp) => (
            <section key={grp.id} className="space-y-2.5">
              <div className="flex items-center justify-between px-1">
                <h2 className="text-sm font-bold text-foreground">{fullDateTh(grp.date)}</h2>
                {grp.balance && (
                  <span
                    className="num rounded-full px-2.5 py-1 text-xs font-bold text-white"
                    style={{ background: scoreColorVar(grp.balance.score) }}
                  >
                    {grp.balance.score}
                  </span>
                )}
              </div>

              {renderMealGroupCard(grp.meals)}
            </section>
          ))}
        </div>
      )}

      {dateConfirmMeal && (
        <div role="dialog" aria-modal="true" className="fixed inset-0 z-50 grid place-items-center bg-black/50 p-5">
          <div className="ceramic-card w-full max-w-sm space-y-4 rounded-[24px] p-5">
            <div className="flex items-center justify-between">
              <h2 className="font-head text-base font-bold text-foreground">ยืนยันวันที่ของมื้อนี้</h2>
              <button
                type="button"
                onClick={() => setDateConfirmMeal(null)}
                aria-label="ปิด"
                className="grid h-7 w-7 cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </div>

            {dateConfirmMeal.capturedRange && (
              <p className="text-xs text-muted-foreground">
                {formatCaptureRange(dateConfirmMeal.capturedRange)}
              </p>
            )}

            <div className="flex flex-wrap gap-2">
              {candidateThaiDays(dateConfirmMeal).map((dk) => (
                <button
                  key={dk}
                  type="button"
                  onClick={() => void applyConfirmedDate(dateConfirmMeal, dk)}
                  className="cursor-pointer rounded-full bg-(--pill) px-3.5 py-2 text-xs font-semibold text-foreground transition-colors hover:bg-primary hover:text-primary-foreground"
                >
                  {fullDateTh(keyToDate(dk))}
                </button>
              ))}
            </div>

            <div className="space-y-2 pt-1">
              <label className="block text-[11px] font-medium text-muted-foreground">
                หรือเลือกวันเอง
              </label>
              <div className="flex gap-2">
                <input
                  type="date"
                  value={customDateInput}
                  onChange={(e) => setCustomDateInput(e.target.value)}
                  className="h-10 flex-1 rounded-[12px] border border-border bg-background px-3 text-xs font-medium text-foreground outline-none focus:border-primary"
                />
                <button
                  type="button"
                  disabled={!customDateInput}
                  onClick={() => void applyConfirmedDate(dateConfirmMeal, customDateInput)}
                  className="h-10 cursor-pointer rounded-full bg-primary px-4 text-xs font-bold text-primary-foreground disabled:opacity-50"
                >
                  ยืนยัน
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
