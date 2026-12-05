"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { ChevronRight } from "lucide-react";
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

const DAY_MS = 86_400_000;
const TH_SHORT_DAYS = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"];
const TH_MON = ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."];
const TH_DAYS = ["อาทิตย์", "จันทร์", "อังคาร", "พุธ", "พฤหัสบดี", "ศุกร์", "เสาร์"];

function startOfDay(ts: number): number {
  const d = new Date(ts);
  d.setHours(0, 0, 0, 0);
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
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => {
    if (meal.photoBlob) {
      const u = URL.createObjectURL(meal.photoBlob);
      setUrl(u);
      return () => URL.revokeObjectURL(u);
    }
    setUrl(meal.photoSrc ?? null);
  }, [meal.photoBlob, meal.photoSrc]);

  if (!url) {
    return (
      <div className="grid h-14 w-14 shrink-0 place-items-center rounded-2xl bg-secondary text-xs text-muted-foreground">
        จาน
      </div>
    );
  }
  return <img src={url} alt={meal.name || ""} className="h-14 w-14 shrink-0 rounded-2xl object-cover" />;
}

export default function HistoryPage() {
  const { user } = useAuth();
  const { triggerCapture } = useMealCapture();
  const [meals, setMeals] = useState<StoredMeal[]>([]);
  const [profileId, setProfileId] = useState<ProfileId>(DEFAULT_PROFILE);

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
        const merged = cloud.map((cm) => {
          const hit = byId.get(cm.id);
          return hit ? { ...cm, photoBlob: hit.photoBlob, photoSrc: hit.photoSrc, name: hit.name } : cm;
        });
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
    () => meals.filter((m) => (m.status ?? "done") === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0),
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

  const weekAvg = useMemo(() => {
    const recent = foodMeals.filter((m) => m.createdAt >= today - 6 * DAY_MS);
    return dailyBalance(
      recent.map((m) => ({ ratio: m.ratio, weight: m.mealWeight, mealType: m.mealType })),
      profileId,
    );
  }, [foodMeals, profileId, today]);

  const groupedByDay = useMemo(() => {
    const map = new Map<number, StoredMeal[]>();
    for (const m of meals) {
      const d = startOfDay(m.createdAt);
      const arr = map.get(d) ?? [];
      arr.push(m);
      map.set(d, arr);
    }
    return [...map.entries()];
  }, [meals]);

  return (
    <div className="mx-auto max-w-[680px] space-y-6 px-4 py-7">
      <header className="space-y-1">
        <div className="flex items-center justify-between gap-2">
          <h1 className="font-head text-2xl font-bold">ประวัติ</h1>
          <Badge variant="outline">โปรไฟล์ {prof.code}</Badge>
        </div>
        <p className="text-sm text-muted-foreground">7 วันล่าสุด · คำนวณแบบถ่วงน้ำหนักมื้อหลักและของว่าง</p>
      </header>

      <Card>
        <CardContent className="space-y-5 p-5">
          <div className="grid grid-cols-7 gap-2 text-center">
            {weekDays.map((d) => {
              const isToday = d.start === today;
              return (
                <div key={d.start} className="flex flex-col items-center gap-1.5">
                  {d.avg ? (
                    <PlateSvg ratio={d.avg.ratio} size={38} target={prof.target} />
                  ) : (
                    <svg width={38} height={38} aria-hidden="true">
                      <circle
                        cx={19}
                        cy={19}
                        r={17}
                        fill="none"
                        stroke="var(--border)"
                        strokeWidth="1.5"
                        strokeDasharray="3 3"
                      />
                    </svg>
                  )}
                  <span className={`text-xs ${isToday ? "font-bold text-primary" : "text-muted-foreground"}`}>
                    {TH_SHORT_DAYS[new Date(d.start).getDay()]}
                  </span>
                </div>
              );
            })}
          </div>

          {weekAvg ? (
            <div className="space-y-4 border-t border-border pt-4">
              <div>
                <div className="font-head text-lg font-bold">{scoreWord(weekAvg.score)}</div>
                <div className="num text-xs text-muted-foreground">
                  เฉลี่ย {Math.round(weekAvg.score)} คะแนน จาก {weekAvg.mealCount} มื้อ
                </div>
              </div>
              <ShareBars ratio={weekAvg.ratio} target={prof.target} />
            </div>
          ) : (
            <div className="space-y-3 border-t border-border pt-4">
              <p className="text-sm text-muted-foreground">
                ยังไม่มีมื้อในสัปดาห์นี้ พอถ่ายหรือเพิ่มมื้อแล้วแต่ละวันจะแสดงเป็นจานสรุปตรงนี้
              </p>
              <Button onClick={triggerCapture}>ถ่ายมื้อแรก</Button>
            </div>
          )}
        </CardContent>
      </Card>

      {groupedByDay.map(([d, list]) => {
        const dayFood = list.filter((m) => (m.status ?? "done") === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0);
        const dAvg = dailyBalance(
          dayFood.map((m) => ({ ratio: m.ratio, weight: m.mealWeight, mealType: m.mealType })),
          profileId,
        );
        return (
          <section key={d} className="space-y-2.5">
            <div className="flex items-baseline justify-between px-1">
              <h2 className="font-head text-sm font-semibold text-muted-foreground">
                {dayLabel(d)}
                {dAvg ? ` · เฉลี่ย ${Math.round(dAvg.score)}` : ""}
              </h2>
            </div>

            <div className="space-y-2">
              {list.map((m) => {
                const st = m.status ?? "done";
                const hasRatio = m.ratio.veg + m.ratio.carb + m.ratio.protein > 0;
                const sc = st === "done" && m.isFood && hasRatio ? scoreRatio(m.ratio, profileId) : null;
                return (
                  <Link key={m.id} href={`/meal/${encodeURIComponent(m.id)}`} className="block">
                    <Card className="transition-colors hover:bg-secondary/60">
                      <div className="flex items-center gap-3 p-3.5">
                        <MealThumbnail meal={m} />
                        <div className="min-w-0 flex-1">
                          <div className="flex items-center gap-2">
                            <span className="truncate font-head text-sm font-bold text-foreground">
                              {st === "analyzing"
                                ? "กำลังวิเคราะห์…"
                                : st === "error"
                                  ? "วิเคราะห์ไม่สำเร็จ"
                                  : !m.isFood
                                    ? "ไม่พบจานอาหาร"
                                    : m.name || (sc !== null ? scoreWord(sc) : "ผลไม้/เครื่องดื่ม")}
                            </span>
                            {m.mealType !== "main_meal" && (
                              <Badge variant="secondary" className="text-[10px]">
                                ของว่าง
                              </Badge>
                            )}
                          </div>
                          <div className="num text-xs text-muted-foreground">
                            {timeLabel(m.createdAt)}
                            {sc !== null
                              ? ` · ผัก ${Math.round(m.ratio.veg)} · แป้ง ${Math.round(m.ratio.carb)} · โปรตีน ${Math.round(m.ratio.protein)}`
                              : ""}
                          </div>
                        </div>
                        {sc !== null && <ScoreRing score={sc} size={44} />}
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
