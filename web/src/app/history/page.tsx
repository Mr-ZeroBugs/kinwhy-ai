"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { Calendar, ChevronRight, X } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { PlateSvg, ScoreRing } from "@/components/plate-svg";
import { ShareBars } from "@/components/share-bars";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import {
  DEFAULT_PROFILE,
  dailyBalance,
  getProfile,
  scoreRatio,
  scoreWord,
  type ProfileId,
} from "@/lib/plate";
import {
  getPref,
  listCloudMeals,
  listLocalMeals,
  onLocalMealsChange,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useMediaUrl } from "@/lib/use-media-url";

const DAY_MS = 86_400_000;
const TH_SHORT_DAYS = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"];
const TH_MON = ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."];
const TH_DAYS = ["อาทิตย์", "จันทร์", "อังคาร", "พุธ", "พฤหัสบดี", "ศุกร์", "เสาร์"];

function startOfDay(ts: number): number {
  const d = new Date(ts);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

function toDateInputVal(ts: number): string {
  const d = new Date(ts);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function fromDateInputVal(s: string): number | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
  if (!m) return null;
  const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]), 0, 0, 0, 0);
  return d.getTime();
}

function dayLabel(ts: number): string {
  const d0 = startOfDay(ts);
  const today = startOfDay(Date.now());
  if (d0 === today) return "วันนี้";
  if (d0 === today - DAY_MS) return "เมื่อวาน";
  const d = new Date(ts);
  return `วัน${TH_DAYS[d.getDay()]} ${d.getDate()} ${TH_MON[d.getMonth()]}`;
}

function timeLabel(ts: number): string {
  const d = new Date(ts);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")} น.`;
}

function MealThumbnail({ meal }: { meal: StoredMeal }) {
  const url = useMediaUrl(meal.photoBlob, meal.photoSrc, meal.photoPath);
  if (!url) {
    return (
      <div className="grid h-12 w-12 shrink-0 place-items-center rounded-2xl bg-secondary text-xs text-muted-foreground">
        จาน
      </div>
    );
  }
  return <img src={url} alt={meal.name || ""} className="h-12 w-12 shrink-0 rounded-2xl object-cover" />;
}

export default function HistoryPage() {
  const { user } = useAuth();
  const { triggerCapture } = useMealCapture();
  const [meals, setMeals] = useState<StoredMeal[]>([]);
  const [profileId, setProfileId] = useState<ProfileId>(DEFAULT_PROFILE);
  const [selectedDay, setSelectedDay] = useState<number | null>(null);

  const prof = useMemo(() => getProfile(profileId), [profileId]);

  useEffect(() => {
    setProfileId(getPref<ProfileId>("plateProfile", DEFAULT_PROFILE));
    let active = true;
    async function load() {
      const local = await listLocalMeals();
      const supabase = getSupabaseBrowserClient();
      if (user && supabase) {
        const cloud = await listCloudMeals(supabase, user.id);
        const byId = new Map(local.map((m) => [m.id, m]));
        const cloudIds = new Set(cloud.map((c) => c.id));
        const merged = [
          ...cloud.map((cm) => {
            const hit = byId.get(cm.id);
            return hit
              ? {
                  ...cm,
                  photoBlob: hit.photoBlob,
                  overlayBlob: hit.overlayBlob,
                  photoSrc: hit.photoSrc,
                  photoPath: cm.photoPath || hit.photoPath,
                  overlayPath: cm.overlayPath || hit.overlayPath,
                  name: hit.name,
                }
              : cm;
          }),
          ...local.filter((lm) => !cloudIds.has(lm.id)),
        ].sort((a, b) => b.createdAt - a.createdAt);
        if (active) setMeals(merged);
      } else if (active) {
        setMeals(local);
      }
    }
    void load();
    const unsub = onLocalMealsChange(() => {
      void load();
    });
    return () => {
      active = false;
      unsub();
    };
  }, [user]);

  const today = startOfDay(Date.now());
  const foodMeals = useMemo(
    () =>
      meals.filter(
        (m) => (m.status ?? "done") === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
      ),
    [meals],
  );

  const weekDays = useMemo(() => {
    return Array.from({ length: 7 }, (_, i) => {
      const start = today - (6 - i) * DAY_MS;
      const dayMeals = foodMeals.filter((m) => m.createdAt >= start && m.createdAt < start + DAY_MS);
      const avg = dailyBalance(
        dayMeals.map((m) => ({ ratio: m.ratio, weight: m.mealWeight, mealType: m.mealType })),
        profileId,
      );
      return { start, avg };
    });
  }, [foodMeals, profileId, today]);

  const activeSummary = useMemo(() => {
    const subset =
      selectedDay !== null
        ? foodMeals.filter((m) => m.createdAt >= selectedDay && m.createdAt < selectedDay + DAY_MS)
        : foodMeals.filter((m) => m.createdAt >= today - 6 * DAY_MS);
    return dailyBalance(
      subset.map((m) => ({ ratio: m.ratio, weight: m.mealWeight, mealType: m.mealType })),
      profileId,
    );
  }, [foodMeals, profileId, selectedDay, today]);

  const groupedByDay = useMemo(() => {
    const map = new Map<number, StoredMeal[]>();
    for (const m of meals) {
      const d = startOfDay(m.createdAt);
      if (selectedDay !== null && d !== selectedDay) continue;
      const arr = map.get(d) ?? [];
      arr.push(m);
      map.set(d, arr);
    }
    return [...map.entries()];
  }, [meals, selectedDay]);

  return (
    <div className="mx-auto w-full max-w-[480px] space-y-4 px-4 py-6">
      <header className="flex items-center justify-between gap-2">
        <div className="min-w-0">
          <h1 className="font-head text-2xl font-bold">ประวัติ</h1>
          <p className="text-xs text-muted-foreground">
            {selectedDay !== null ? `กรองเฉพาะ ${dayLabel(selectedDay)}` : "สรุปสมดุลอาหาร 7 วันล่าสุด"}
          </p>
        </div>
        <div className="flex shrink-0 items-center gap-1.5">
          <label className="glass-chip relative inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-full px-3 text-xs font-semibold text-foreground">
            <Calendar className="h-3.5 w-3.5 text-primary" />
            <span>{selectedDay !== null ? toDateInputVal(selectedDay).slice(5) : "เลือกวัน"}</span>
            <input
              type="date"
              aria-label="เลือกวันในปฏิทิน"
              value={selectedDay !== null ? toDateInputVal(selectedDay) : ""}
              max={toDateInputVal(today)}
              onChange={(e) => setSelectedDay(fromDateInputVal(e.target.value))}
              className="absolute inset-0 cursor-pointer opacity-0"
            />
          </label>
          <Badge variant="outline" className="shrink-0">
            {prof.code}
          </Badge>
        </div>
      </header>

      <Card>
        <CardContent className="space-y-4 p-4">
          <div className="grid grid-cols-7 gap-1 text-center">
            {weekDays.map((d) => {
              const isToday = d.start === today;
              const isPicked = selectedDay === d.start;
              return (
                <button
                  key={d.start}
                  type="button"
                  onClick={() => setSelectedDay((cur) => (cur === d.start ? null : d.start))}
                  className={`flex cursor-pointer flex-col items-center gap-1 rounded-2xl py-1.5 transition-colors ${
                    isPicked ? "bg-accent ring-1 ring-primary/40" : "hover:bg-white/60"
                  }`}
                >
                  {d.avg ? (
                    <PlateSvg ratio={d.avg.ratio} size={32} target={prof.target} />
                  ) : (
                    <svg width={32} height={32} aria-hidden="true">
                      <circle
                        cx={16}
                        cy={16}
                        r={14}
                        fill="none"
                        stroke="var(--border)"
                        strokeWidth="1.5"
                        strokeDasharray="3 3"
                      />
                    </svg>
                  )}
                  <span className={`text-[11px] ${isPicked || isToday ? "font-bold text-primary" : "text-muted-foreground"}`}>
                    {TH_SHORT_DAYS[new Date(d.start).getDay()]}
                  </span>
                </button>
              );
            })}
          </div>

          {selectedDay !== null && (
            <div className="flex items-center justify-between border-t border-border pt-2.5 text-xs">
              <span className="font-semibold text-primary">{dayLabel(selectedDay)}</span>
              <button
                type="button"
                onClick={() => setSelectedDay(null)}
                className="inline-flex cursor-pointer items-center gap-1 text-muted-foreground hover:text-foreground"
              >
                <X className="h-3.5 w-3.5" />
                <span>ดูทุกวัน</span>
              </button>
            </div>
          )}

          {activeSummary ? (
            <div className="space-y-3 border-t border-border pt-3.5">
              <div>
                <div className="font-head text-base font-bold">{scoreWord(activeSummary.score)}</div>
                <div className="num text-xs text-muted-foreground">
                  เฉลี่ย {Math.round(activeSummary.score)} คะแนน · {activeSummary.mealCount} มื้อ
                </div>
              </div>
              <ShareBars ratio={activeSummary.ratio} target={prof.target} />
            </div>
          ) : (
            <div className="space-y-3 border-t border-border pt-3.5">
              <p className="text-xs leading-relaxed text-muted-foreground">
                {selectedDay !== null
                  ? "ยังไม่มีมื้ออาหารในวันที่เลือก"
                  : "ยังไม่มีประวัติในสัปดาห์นี้ เมื่อบันทึกมื้อแล้วแต่ละวันจะสรุปเป็นจานไว้ตรงนี้"}
              </p>
              {selectedDay === null && (
                <Button size="sm" onClick={triggerCapture}>
                  ถ่ายมื้อแรก
                </Button>
              )}
            </div>
          )}
        </CardContent>
      </Card>

      {groupedByDay.map(([d, list]) => {
        const dayFood = list.filter(
          (m) => (m.status ?? "done") === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
        );
        const dAvg = dailyBalance(
          dayFood.map((m) => ({ ratio: m.ratio, weight: m.mealWeight, mealType: m.mealType })),
          profileId,
        );
        return (
          <section key={d} className="space-y-2">
            <h2 className="px-1 font-head text-xs font-semibold text-muted-foreground">
              {dayLabel(d)}
              {dAvg ? ` · เฉลี่ย ${Math.round(dAvg.score)}` : ""}
            </h2>

            <div className="space-y-2">
              {list.map((m) => {
                const st = m.status ?? "done";
                const hasRatio = m.ratio.veg + m.ratio.carb + m.ratio.protein > 0;
                const sc = st === "done" && m.isFood && hasRatio ? scoreRatio(m.ratio, profileId) : null;
                return (
                  <Link key={m.id} href={`/meal/${encodeURIComponent(m.id)}`} className="block">
                    <Card className="transition-colors hover:bg-white">
                      <div className="flex min-w-0 items-center gap-3 p-3.5">
                        <MealThumbnail meal={m} />
                        <div className="min-w-0 flex-1">
                          <div className="flex items-center gap-1.5">
                            <span className="truncate font-head text-sm font-bold text-foreground">
                              {st === "analyzing"
                                ? "กำลังวิเคราะห์…"
                                : st === "error"
                                  ? "ไม่สำเร็จ"
                                  : !m.isFood
                                    ? "ไม่พบอาหาร"
                                    : m.name || (sc !== null ? scoreWord(sc) : "ผลไม้/น้ำ")}
                            </span>
                            {m.mealType !== "main_meal" && (
                              <Badge variant="secondary" className="shrink-0 text-[10px]">
                                ของว่าง
                              </Badge>
                            )}
                          </div>
                          <div className="num truncate text-[11px] text-muted-foreground">
                            {timeLabel(m.createdAt)}
                            {sc !== null
                              ? ` · ผัก ${Math.round(m.ratio.veg)}% แป้ง ${Math.round(m.ratio.carb)}% โปรตีน ${Math.round(m.ratio.protein)}%`
                              : ""}
                          </div>
                        </div>
                        {sc !== null && <ScoreRing score={sc} size={40} />}
                        <ChevronRight className="h-4 w-4 shrink-0 text-muted-foreground" />
                      </div>
                    </Card>
                  </Link>
                );
              })}
            </div>
          </section>
        );
      })}
    </div>
  );
}
