"use client";

import React, { useMemo } from "react";
import {
  AlertTriangle,
  BadgeCheck,
  CalendarX,
  Coffee,
  HeartPulse,
  Leaf,
  Utensils,
} from "lucide-react";
import { ActivityRings } from "@/components/activity-rings";
import { useLanguage } from "@/components/language-provider";
import { fmtHm, fmtShortDate, WEEKDAYS } from "@/lib/i18n";
import { dailyBalance, dominantGroup, getProfile, scoreWord, type ProfileId } from "@/lib/plate";
import type { StoredMeal } from "@/lib/store";

function startOfLocalDay(ts: number): number {
  const d = new Date(ts);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}

function scoreColorVar(score: number): string {
  if (score >= 70) return "var(--good)";
  if (score >= 50) return "var(--ok)";
  return "var(--low)";
}

export function NutritionOverview({
  meals,
  profileId,
}: {
  meals: StoredMeal[];
  profileId: ProfileId;
  reportTitle?: string;
  nicknameTag?: string | null;
  onNotify?: (msg: string) => void;
}) {
  const { locale, t } = useLanguage();
  const prof = getProfile(profileId);
  const target = prof.target;

  const stats = useMemo(() => {
    const foodMeals = meals
      .filter((m) => m.status === "done" && m.isFood)
      .slice()
      .sort((a, b) => b.createdAt - a.createdAt);
    const todayStart = startOfLocalDay(Date.now());
    const byDay = new Map<number, StoredMeal[]>();
    for (const m of foodMeals) {
      const k = startOfLocalDay(m.createdAt);
      const arr = byDay.get(k) ?? [];
      arr.push(m);
      byDay.set(k, arr);
    }

    const todayMeals = byDay.get(todayStart) ?? [];
    const todayMainCount = todayMeals.filter((m) => m.mealWeight >= 0.8).length;
    const todaySnackCount = todayMeals.length - todayMainCount;
    const todayScored = todayMeals.filter((m) => m.ratio.veg + m.ratio.carb + m.ratio.protein > 0);
    const todayBalance = dailyBalance(todayScored, profileId, locale);

    const last7Days: { key: number; label: string; score: number | null; mealCount: number }[] = [];
    const scores7d: number[] = [];
    const veg7d: number[] = [];
    const carb7d: number[] = [];
    const prot7d: number[] = [];
    let goodDays7d = 0;
    let loggedDays7d = 0;
    let meals7dCount = 0;
    let mainLast7d = 0;
    let snackLast7d = 0;
    let scoredMeals7d = 0;
    let balancedMeals7d = 0;
    const firstMins: number[] = [];
    const lastMins: number[] = [];

    for (let offset = 6; offset >= 0; offset--) {
      const d = new Date(todayStart);
      d.setDate(d.getDate() - offset);
      const k = d.getTime();
      const dayMeals = (byDay.get(k) ?? []).slice().sort((a, b) => a.createdAt - b.createdAt);
      if (dayMeals.length > 0) {
        loggedDays7d += 1;
        meals7dCount += dayMeals.length;
        const mMain = dayMeals.filter((m) => m.mealWeight >= 0.8).length;
        mainLast7d += mMain;
        snackLast7d += dayMeals.length - mMain;

        const first = new Date(dayMeals[0].createdAt);
        const last = new Date(dayMeals[dayMeals.length - 1].createdAt);
        firstMins.push(first.getHours() * 60 + first.getMinutes());
        lastMins.push(last.getHours() * 60 + last.getMinutes());
      }

      const scored = dayMeals.filter((m) => m.ratio.veg + m.ratio.carb + m.ratio.protein > 0);
      scoredMeals7d += scored.length;
      balancedMeals7d += scored.filter((m) => dominantGroup(m.ratio) === "balanced").length;
      const bal = dailyBalance(scored, profileId, locale);
      if (bal) {
        scores7d.push(bal.score);
        veg7d.push(bal.ratio.veg);
        carb7d.push(bal.ratio.carb);
        prot7d.push(bal.ratio.protein);
        if (bal.score >= 70) goodDays7d += 1;
      }

      last7Days.push({
        key: k,
        label: WEEKDAYS[locale][d.getDay()],
        score: bal?.score ?? null,
        mealCount: dayMeals.length,
      });
    }

    const avg = (arr: number[]) =>
      arr.length > 0 ? Math.round(arr.reduce((a, b) => a + b, 0) / arr.length) : null;

    const avgScore7d = avg(scores7d);
    const avgVeg7d = avg(veg7d);
    const avgCarb7d = avg(carb7d);
    const avgProt7d = avg(prot7d);

    let eatingWindowText: string | null = null;
    if (firstMins.length > 0 && lastMins.length > 0) {
      const f = avg(firstMins) ?? 0;
      const l = avg(lastMins) ?? 0;
      const pad = (n: number) => String(n).padStart(2, "0");
      eatingWindowText = `${pad(Math.floor(f / 60))}:${pad(f % 60)} – ${pad(Math.floor(l / 60))}:${pad(l % 60)}`;
    }

    const insights: { kind: "carb" | "veg" | "prot" | "snack" | "days" | "good"; text: string }[] = [];
    if (avgCarb7d !== null && avgCarb7d > target.carb + 8) {
      insights.push({
        kind: "carb",
        text: t(
          `แป้งเฉลี่ย ${avgCarb7d}% สูงกว่าเป้า (${Math.round(target.carb)}%) — ควรระวังน้ำตาลหลังมื้อ`,
          `Carbs averaged ${avgCarb7d}% (target ${Math.round(target.carb)}%) — ease up to steady blood sugar.`,
        ),
      });
    }
    if (avgVeg7d !== null && avgVeg7d < target.veg - 12) {
      insights.push({
        kind: "veg",
        text: t(
          `ผักเฉลี่ย ${avgVeg7d}% ต่ำกว่าเป้า (${Math.round(target.veg)}%) — แนะนำเพิ่มผักใบเขียวในมื้อหลัก`,
          `Veggies averaged ${avgVeg7d}% (target ${Math.round(target.veg)}%) — add leafy greens to meals.`,
        ),
      });
    }
    if (avgProt7d !== null && avgProt7d < target.protein - 8) {
      insights.push({
        kind: "prot",
        text: t(
          `โปรตีนเฉลี่ย ${avgProt7d}% ต่ำกว่าเป้า — ควรได้รับโปรตีนเพียงพอทุกมื้อ`,
          `Protein averaged ${avgProt7d}% — aim for steady protein at every meal.`,
        ),
      });
    }
    if (meals7dCount > 0 && snackLast7d / meals7dCount >= 0.35) {
      insights.push({
        kind: "snack",
        text: t(
          `ของว่าง ${snackLast7d} จาก ${meals7dCount} มื้อใน 7 วัน — ระวังน้ำตาลสะสมระหว่างมื้อ`,
          `${snackLast7d} of ${meals7dCount} meals were snacks — watch added sugar.`,
        ),
      });
    }
    if (loggedDays7d > 0 && loggedDays7d <= 3) {
      insights.push({
        kind: "days",
        text: t(
          `บันทึก ${loggedDays7d}/7 วันล่าสุด — อาจลืมถ่ายบางมื้อหรือกินไม่ตรงเวลา`,
          `Logged ${loggedDays7d}/7 days — try capturing meals regularly.`,
        ),
      });
    }
    if (insights.length === 0 && (avgScore7d ?? 0) >= 70) {
      insights.push({
        kind: "good",
        text: t(
          "สัดส่วนอาหาร 7 วันล่าสุดสมดุลดีมาก รักษาระดับนี้ต่อเนื่อง",
          "Well-balanced week — keep this rhythm going.",
        ),
      });
    }

    return {
      todayBalance,
      todayMainCount,
      todaySnackCount,
      lastMealToday: todayMeals[0]?.createdAt ?? null,
      lastMealOverall: foodMeals[0]?.createdAt ?? null,
      last7Days,
      avgScore7d,
      goodDays7d,
      loggedDays7d,
      avgVeg7d,
      avgCarb7d,
      avgProt7d,
      mainLast7d,
      snackLast7d,
      scoredMeals7d,
      balancedMeals7d,
      eatingWindowText,
      insights: insights.slice(0, 3),
    };
  }, [locale, meals, profileId, t, target.carb, target.protein, target.veg]);

  const badgeText = stats.lastMealToday
    ? t(`มื้อล่าสุด ${fmtHm(stats.lastMealToday)}`, `Last meal ${fmtHm(stats.lastMealToday)}`)
    : stats.lastMealOverall
      ? t(`ล่าสุด ${fmtShortDate(stats.lastMealOverall, "th")}`, `Last ${fmtShortDate(stats.lastMealOverall, "en")}`)
      : t("ยังไม่มีบันทึก", "No entries yet");

  const mainPerDay =
    stats.loggedDays7d > 0 ? (stats.mainLast7d / stats.loggedDays7d).toFixed(1) : "—";

  const macroRow = (label: string, actual: number, goal: number, color: string, isCarb: boolean) => {
    const frac = goal > 0 ? Math.min(1, Math.max(0, actual / goal)) : 0;
    const diff = actual - goal;
    let statusText = t("พอดี", "Ideal");
    let statusColor = "var(--good)";
    if (isCarb && diff > 8) {
      statusText = t("สูงกว่าเป้า", "High");
      statusColor = "var(--carb)";
    } else if (!isCarb && diff < -10) {
      statusText = t("ต่ำกว่าเป้า", "Low");
      statusColor = "var(--ok)";
    } else if (diff > 10) {
      statusText = t("มาก", "Extra");
      statusColor = "var(--foreground)";
    }

    return (
      <div key={label} className="flex items-center gap-2">
        <span className="w-11 shrink-0 text-xs font-semibold text-muted-foreground">{label}</span>
        <div className="relative h-[7px] flex-1 overflow-hidden rounded-full bg-(--track)">
          <div
            className="h-full rounded-full"
            style={{ width: `${Math.max(4, Math.round(frac * 100))}%`, background: color }}
          />
        </div>
        <span className="num w-[34px] shrink-0 text-right text-xs font-bold text-foreground">
          {actual}%
        </span>
        <span
          className="w-14 shrink-0 text-right text-[11px] font-bold"
          style={{ color: statusColor }}
        >
          {statusText}
        </span>
      </div>
    );
  };

  return (
    <div className="space-y-3.5">
      {/* 1. Today Summary Card */}
      <div className="ceramic-card space-y-3 rounded-[20px] p-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold text-foreground">{t("วันนี้", "Today")}</h3>
          <span
            suppressHydrationWarning
            className="num rounded-full bg-(--pill) px-2.5 py-0.5 text-[11px] font-semibold text-muted-foreground"
          >
            {badgeText}
          </span>
        </div>

        {stats.todayBalance ? (
          <>
            <div className="flex items-center gap-4">
              <ActivityRings
                ratio={stats.todayBalance.ratio}
                target={target}
                score={stats.todayBalance.score}
                size={96}
              />
              <div className="min-w-0 flex-1 space-y-1">
                <p className="text-sm font-bold text-foreground">
                  {scoreWord(stats.todayBalance.score, locale)}
                </p>
                <p className="num text-xs font-medium text-muted-foreground">
                  {t(
                    `มื้อหลัก ${stats.todayMainCount} · ของว่าง ${stats.todaySnackCount}`,
                    `${stats.todayMainCount} main · ${stats.todaySnackCount} snack`,
                  )}
                </p>
                <p className="num text-xs font-semibold text-foreground/90">
                  {t("ผัก", "Veg")} {Math.round(stats.todayBalance.ratio.veg)}% · {t("แป้ง", "Carbs")}{" "}
                  {Math.round(stats.todayBalance.ratio.carb)}% · {t("โปรตีน", "Protein")}{" "}
                  {Math.round(stats.todayBalance.ratio.protein)}%
                </p>
              </div>
            </div>

            <hr className="border-border" />

            <p className="text-xs leading-relaxed text-foreground/90">{stats.todayBalance.nextMeal}</p>
          </>
        ) : (
          <div className="flex items-center gap-2.5 py-1 text-muted-foreground">
            <Utensils className="h-4 w-4 shrink-0" />
            <span className="text-sm font-medium">{t("วันนี้ยังไม่มีบันทึกอาหาร", "No meals logged today")}</span>
          </div>
        )}
      </div>

      {/* 2. Clinical Insights Card */}
      {stats.insights.length > 0 && (
        <div className="ceramic-card space-y-2.5 rounded-[20px] p-4">
          <h3 className="text-sm font-bold text-foreground">{t("ข้อสังเกตสำคัญ 7 วัน", "7-Day Insights")}</h3>
          <div className="space-y-2.5">
            {stats.insights.map((item, idx) => (
              <div key={idx} className="flex items-start gap-2.5">
                <span className="mt-0.5 grid w-5 shrink-0 place-items-center">
                  {item.kind === "carb" && <AlertTriangle className="h-4 w-4 text-carb" />}
                  {item.kind === "veg" && <Leaf className="h-4 w-4 text-ok" />}
                  {item.kind === "prot" && <HeartPulse className="h-4 w-4 text-prot" />}
                  {item.kind === "snack" && <Coffee className="h-4 w-4 text-carb" />}
                  {item.kind === "days" && <CalendarX className="h-4 w-4 text-muted-foreground" />}
                  {item.kind === "good" && <BadgeCheck className="h-4 w-4 text-good" />}
                </span>
                <p className="text-xs font-medium leading-relaxed text-foreground/90">{item.text}</p>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* 3. Seven Day Trend Card */}
      <div className="ceramic-card space-y-3.5 rounded-[20px] p-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold text-foreground">{t("แนวโน้ม 7 วัน", "7-Day Trend")}</h3>
          <span
            className="num rounded-full bg-(--pill) px-2.5 py-0.5 text-xs font-bold"
            style={{
              color: stats.avgScore7d !== null ? scoreColorVar(stats.avgScore7d) : "var(--muted-foreground)",
            }}
          >
            {stats.avgScore7d !== null ? t(`เฉลี่ย ${stats.avgScore7d}%`, `Avg ${stats.avgScore7d}%`) : "—"}
          </span>
        </div>

        <div className="grid grid-cols-7 items-end gap-2">
          {stats.last7Days.map((day) => {
            const h =
              day.score !== null
                ? Math.max(8, Math.round(52 * Math.min(1, Math.max(0, day.score / 100))))
                : 0;
            const color = day.score !== null ? scoreColorVar(day.score) : "var(--track)";
            return (
              <div key={day.key} className="flex flex-col items-center gap-1">
                <span
                  className="num h-3.5 text-[11px] font-bold"
                  style={{ color: day.score !== null ? color : "transparent" }}
                >
                  {day.score ?? "0"}
                </span>
                <div className="relative h-[52px] w-3.5 overflow-hidden rounded-full bg-(--track)">
                  {day.score !== null && (
                    <div
                      className="absolute inset-x-0 bottom-0 rounded-full"
                      style={{ height: h, background: color }}
                    />
                  )}
                </div>
                <span
                  suppressHydrationWarning
                  className={`text-[11px] font-semibold ${
                    day.mealCount > 0 ? "text-foreground" : "text-muted-foreground"
                  }`}
                >
                  {day.label}
                </span>
              </div>
            );
          })}
        </div>

        <hr className="border-border" />

        <div className="num flex items-center justify-between text-xs font-medium">
          <span className="text-foreground/90">
            {t(
              `ครบ 3 หมวด ${stats.balancedMeals7d}/${stats.scoredMeals7d} มื้อ`,
              `Balanced ${stats.balancedMeals7d}/${stats.scoredMeals7d}`,
            )}
          </span>
          <span className="text-muted-foreground">
            {t(
              `สมดุลดี (≥70%) · ${stats.goodDays7d}/${stats.loggedDays7d} วัน`,
              `≥70% · ${stats.goodDays7d}/${stats.loggedDays7d}d`,
            )}
          </span>
        </div>
      </div>

      {/* 4. Macro Target Card */}
      <div className="ceramic-card space-y-3 rounded-[20px] p-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold text-foreground">{t("สัดส่วนเฉลี่ย 7 วัน เทียบเป้า", "7-Day Balance")}</h3>
          <span className="num rounded-full bg-(--pill) px-2 py-0.5 text-[11px] font-bold text-muted-foreground">
            {prof.code}
          </span>
        </div>

        {stats.avgScore7d !== null ? (
          <div className="space-y-2.5">
            {macroRow(t("ผัก", "Veg"), stats.avgVeg7d ?? 0, target.veg, "var(--veg)", false)}
            {macroRow(t("แป้ง", "Carbs"), stats.avgCarb7d ?? 0, target.carb, "var(--carb)", true)}
            {macroRow(t("โปรตีน", "Protein"), stats.avgProt7d ?? 0, target.protein, "var(--prot)", false)}
          </div>
        ) : (
          <p className="text-xs text-muted-foreground">{t("ยังไม่มีข้อมูลย้อนหลัง 7 วัน", "No 7-day data yet")}</p>
        )}
      </div>

      {/* 5. Eating Pattern Card */}
      <div className="ceramic-card space-y-3 rounded-[20px] p-4">
        <h3 className="text-sm font-bold text-foreground">{t("รูปแบบการกิน 7 วัน", "Eating Rhythm")}</h3>
        <div className="grid grid-cols-3 items-center divide-x divide-border text-center">
          <div className="space-y-0.5 px-1">
            <p className="num text-sm font-bold text-foreground">{mainPerDay}</p>
            <p className="text-[11px] font-medium text-muted-foreground">{t("มื้อหลัก/วัน", "Main / day")}</p>
          </div>
          <div className="space-y-0.5 px-1">
            <p className="num text-sm font-bold text-foreground">
              {t(`${stats.snackLast7d} ครั้ง`, `${stats.snackLast7d}`)}
            </p>
            <p className="text-[11px] font-medium text-muted-foreground">{t("ของว่าง", "Snacks")}</p>
          </div>
          <div className="space-y-0.5 px-1">
            <p className="num truncate text-sm font-bold text-foreground">
              {stats.eatingWindowText ?? "—"}
            </p>
            <p className="text-[11px] font-medium text-muted-foreground">{t("ช่วงเวลากิน", "Eating window")}</p>
          </div>
        </div>
      </div>
    </div>
  );
}
