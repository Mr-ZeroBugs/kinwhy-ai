"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import {
  Check,
  ChevronRight,
  Copy,
  LogIn,
  Moon,
  Radio,
  Sparkles,
  Sun,
  Sunrise,
  Trash2,
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { KinWhyLogo, PlateSvg, ScoreRing } from "@/components/plate-svg";
import { ProfilePicker } from "@/components/profile-picker";
import { ShareBars } from "@/components/share-bars";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import {
  dailyBalance,
  formatCaregiverSummary,
  getProfile,
  mealWeight,
  scoreRatio,
  scoreWord,
  type MealType,
  type ProfileId,
} from "@/lib/plate";
import {
  deleteCloudMeal,
  deleteLocalMeal,
  getPref,
  listCloudMeals,
  listLocalMeals,
  onLocalMealsChange,
  putLocalMeal,
  setPref,
  updateCloudMealType,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const SLOTS = [
  { id: "morning", label: "เช้า", from: 0, to: 11, Icon: Sunrise },
  { id: "lunch", label: "กลางวัน", from: 11, to: 16, Icon: Sun },
  { id: "dinner", label: "เย็น", from: 16, to: 24, Icon: Moon },
] as const;

function startOfTodayMs(): number {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

function shortDateTh(): string {
  const d = new Date();
  const months = [
    "ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.",
    "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค.",
  ];
  return `${d.getDate()} ${months[d.getMonth()]}`;
}

function fullDateTh(): string {
  const d = new Date();
  const months = [
    "มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน",
    "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม",
  ];
  return `${d.getDate()} ${months[d.getMonth()]} ${d.getFullYear() + 543}`;
}

function timeLabel(ts: number): string {
  const d = new Date(ts);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")} น.`;
}

function useMealPhotoUrl(meal?: StoredMeal): string | null {
  const [src, setSrc] = useState<string | null>(null);
  useEffect(() => {
    if (!meal) {
      setSrc(null);
      return;
    }
    if (meal.photoBlob) {
      const u = URL.createObjectURL(meal.photoBlob);
      setSrc(u);
      return () => URL.revokeObjectURL(u);
    }
    setSrc(meal.photoSrc ?? null);
  }, [meal, meal?.photoBlob, meal?.photoSrc]);
  return src;
}

function MealThumb({ meal }: { meal: StoredMeal }) {
  const src = useMealPhotoUrl(meal);
  if (!src) {
    return (
      <div className="grid h-12 w-12 shrink-0 place-items-center rounded-2xl bg-secondary text-xs text-muted-foreground">
        จาน
      </div>
    );
  }
  return <img src={src} alt={meal.name || ""} className="h-12 w-12 shrink-0 rounded-2xl object-cover" />;
}

function MealSlotTile({
  label,
  Icon,
  meal,
  profileId,
  onCapture,
}: {
  label: string;
  Icon: typeof Sunrise;
  meal?: StoredMeal;
  profileId: ProfileId;
  onCapture: () => void;
}) {
  const src = useMealPhotoUrl(meal);

  if (!meal) {
    return (
      <button
        type="button"
        onClick={onCapture}
        className="ceramic-card group flex aspect-square cursor-pointer flex-col items-center justify-center gap-2 rounded-[22px] p-2 text-center transition-all hover:-translate-y-0.5 active:scale-[0.97]"
      >
        <span className="grid h-10 w-10 place-items-center rounded-full bg-accent text-primary transition-transform group-hover:scale-105">
          <Icon className="h-5 w-5" />
        </span>
        <span className="font-head text-xs font-bold text-foreground">{label}</span>
      </button>
    );
  }

  const st = meal.status ?? "done";
  const hasRatio = meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0;
  const sc = st === "done" && meal.isFood && hasRatio ? scoreRatio(meal.ratio, profileId) : null;

  return (
    <Link
      href={`/meal/${encodeURIComponent(meal.id)}`}
      className="relative aspect-square overflow-hidden rounded-[22px] bg-[#2D2620] shadow-[0_6px_18px_-8px_rgba(32,24,16,0.28)] transition-transform hover:-translate-y-0.5"
    >
      {src && <img src={src} alt={label} className="absolute inset-0 h-full w-full object-cover" />}
      <div className="absolute inset-0 bg-gradient-to-t from-black/70 via-black/15 to-transparent" />
      {sc !== null && (
        <span
          className="num absolute top-2 right-2 rounded-full px-2 py-0.5 text-[11px] font-bold text-white shadow-sm"
          style={{
            background: sc >= 70 ? "var(--good)" : sc >= 50 ? "var(--ok)" : "var(--low)",
          }}
        >
          {sc}
        </span>
      )}
      <div className="absolute inset-x-2.5 bottom-2 leading-tight text-white">
        <div className="font-head text-xs font-bold">{label}</div>
      </div>
    </Link>
  );
}

export default function TodayDashboardPage() {
  const { user } = useAuth();
  const { triggerCapture, status, retryModel, deviceState, notify } = useMealCapture();

  const [profileId, setProfileId] = useState<ProfileId>("standard");
  const [meals, setMeals] = useState<StoredMeal[]>([]);
  const [copied, setCopied] = useState(false);

  const prof = useMemo(() => getProfile(profileId), [profileId]);

  useEffect(() => {
    setProfileId(getPref<ProfileId>("plateProfile", "standard"));
  }, []);

  useEffect(() => {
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
              ? { ...cm, photoBlob: hit.photoBlob, overlayBlob: hit.overlayBlob, photoSrc: hit.photoSrc, name: hit.name }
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

  const todaysMeals = useMemo(() => {
    const t0 = startOfTodayMs();
    return meals.filter((m) => m.createdAt >= t0);
  }, [meals]);

  const scoredToday = useMemo(
    () =>
      todaysMeals.filter(
        (m) =>
          (m.status ?? "done") === "done" &&
          m.isFood &&
          m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
      ),
    [todaysMeals],
  );

  const balance = useMemo(() => {
    return dailyBalance(
      scoredToday.map((m) => ({
        ratio: m.ratio,
        weight: m.mealWeight,
        mealType: m.mealType,
      })),
      profileId,
    );
  }, [scoredToday, profileId]);

  const mainCount = useMemo(
    () => scoredToday.filter((m) => (m.mealWeight ?? 1) >= 0.8).length,
    [scoredToday],
  );
  const snackCount = scoredToday.length - mainCount;

  const slotMeals = useMemo(() => {
    return SLOTS.map((slot) => {
      const list = todaysMeals.filter((m) => {
        const h = new Date(m.createdAt).getHours();
        return h >= slot.from && h < slot.to;
      });
      return { ...slot, primary: list[0] };
    });
  }, [todaysMeals]);

  function handleProfileChange(next: ProfileId) {
    setProfileId(next);
    setPref("plateProfile", next);
    notify(`เปลี่ยนโปรไฟล์เป็น ${getProfile(next).code}`);
  }

  async function handleToggleMealType(meal: StoredMeal, nextType: MealType) {
    const nextWeight = mealWeight(nextType);
    const updated = { ...meal, mealType: nextType, mealWeight: nextWeight };
    setMeals((prev) => prev.map((m) => (m.id === meal.id ? updated : m)));
    await putLocalMeal(updated);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase) {
      await updateCloudMealType(supabase, meal.id, nextType);
    }
    notify(nextType === "snack" ? "ตั้งเป็นของว่าง (0.35×)" : "ตั้งเป็นมื้อหลัก (1.0×)");
  }

  async function handleDeleteMeal(id: string) {
    setMeals((prev) => prev.filter((m) => m.id !== id));
    await deleteLocalMeal(id);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase) {
      await deleteCloudMeal(supabase, id);
    }
    notify("ลบมื้ออาหารแล้ว");
  }

  async function handleCopySummary() {
    if (!balance) return;
    const text = formatCaregiverSummary({
      dateText: fullDateTh(),
      balance,
      mainCount,
      snackCount,
      profile: profileId,
    });
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
    }
    setCopied(true);
    notify("คัดลอกสรุปส่ง LINE แล้ว");
    setTimeout(() => setCopied(false), 2000);
  }

  const pctLoaded = status.total ? Math.round((status.loaded / status.total) * 100) : 0;

  return (
    <div className="mx-auto w-full max-w-[480px] space-y-4 px-4 pt-5 pb-6">
      {/* Clean Top Bar */}
      <header className="flex items-center justify-between gap-2">
        <div className="flex min-w-0 items-center gap-2.5">
          <div className="glass-chip grid h-9 w-9 shrink-0 place-items-center rounded-full">
            <KinWhyLogo size={22} />
          </div>
          <div className="min-w-0 leading-tight">
            <h1 className="truncate font-head text-base font-bold text-foreground">KinWhy AI</h1>
            <p className="text-xs text-muted-foreground">วันนี้ · {shortDateTh()}</p>
          </div>
        </div>

        <Link
          href="/login"
          className="glass-chip inline-flex h-9 max-w-[160px] shrink-0 items-center gap-1.5 rounded-full px-3 text-xs font-semibold text-foreground transition-colors hover:bg-white"
        >
          {user ? (
            <>
              <span className="grid h-5 w-5 shrink-0 place-items-center rounded-full bg-primary text-[10px] font-bold text-white">
                {(user.email || "U")[0].toUpperCase()}
              </span>
              <span className="truncate">{user.email?.split("@")[0]}</span>
            </>
          ) : (
            <>
              <LogIn className="h-3.5 w-3.5 shrink-0 text-primary" />
              <span>เข้าสู่ระบบ</span>
            </>
          )}
        </Link>
      </header>

      {/* Optional Wearable / Model Progress Pills */}
      {deviceState !== "off" && (
        <div className="glass-panel inline-flex items-center gap-2 rounded-full px-3.5 py-1.5 text-xs font-semibold">
          <Radio className={`h-3.5 w-3.5 ${deviceState === "live" ? "text-good" : "text-ok"}`} />
          <span>{deviceState === "live" ? "กล้องห้อยคอพร้อมรับภาพ" : "กำลังเชื่อมกล้องห้อยคอ…"}</span>
        </div>
      )}

      {status.state === "loading" && (
        <Card>
          <CardContent className="flex items-center justify-between gap-3 p-3.5 text-xs">
            <span className="truncate">กำลังเตรียมโมเดล {pctLoaded}%</span>
            <div className="h-1.5 w-24 shrink-0 overflow-hidden rounded-full bg-secondary">
              <div className="h-full bg-primary transition-[width]" style={{ width: `${pctLoaded}%` }} />
            </div>
          </CardContent>
        </Card>
      )}

      {status.state === "error" && (
        <Card>
          <CardContent className="flex items-center justify-between gap-2 p-3.5 text-xs text-destructive">
            <span className="truncate">เตรียมโมเดลไม่สำเร็จ</span>
            <Button size="sm" variant="outline" onClick={retryModel} className="h-8 shrink-0 px-3">
              ลองใหม่
            </Button>
          </CardContent>
        </Card>
      )}

      {/* Today Overview Glass Card */}
      <section className="glass-panel rounded-[28px] p-5">
        {balance ? (
          <div className="space-y-4">
            <div className="flex items-center gap-3.5">
              <PlateSvg ratio={balance.ratio} size={68} target={prof.target} />
              <div className="min-w-0 flex-1">
                <div className="text-xs font-medium text-muted-foreground">
                  งบดุลวันนี้ · {snackCount > 0 ? `หลัก ${mainCount} · ว่าง ${snackCount}` : `${balance.mealCount} มื้อ`}
                </div>
                <div className="truncate font-head text-lg font-bold text-foreground">{scoreWord(balance.score)}</div>
              </div>
              <ScoreRing score={balance.score} size={58} />
            </div>

            <ShareBars ratio={balance.ratio} target={prof.target} />

            <div className="rounded-2xl border border-primary/15 bg-accent/80 p-3.5">
              <div className="mb-1 flex items-center gap-1.5 text-xs font-bold text-primary">
                <Sparkles className="h-3.5 w-3.5 shrink-0" />
                <span>แนะนำมื้อถัดไป</span>
              </div>
              <p className="text-xs leading-relaxed text-foreground">{balance.nextMeal}</p>
            </div>

            <Button variant="secondary" size="sm" className="w-full" onClick={handleCopySummary}>
              {copied ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
              <span>ส่งสรุปให้ครอบครัว / แพทย์ (LINE)</span>
            </Button>
          </div>
        ) : (
          <div className="space-y-4">
            <div className="flex items-center gap-4">
              <PlateSvg ratio={prof.target} size={72} target={prof.target} />
              <div className="min-w-0 flex-1 space-y-1">
                <div className="text-xs font-semibold text-primary">เป้าหมาย {prof.code}</div>
                <h2 className="font-head text-lg font-bold leading-snug text-foreground">ยังไม่มีมื้อวันนี้</h2>
                <p className="text-xs leading-relaxed text-muted-foreground">
                  แตะปุ่มกล้องด้านล่างเพื่อถ่ายจานอาหารของคุณ
                </p>
              </div>
            </div>

            <div className="grid grid-cols-3 gap-2 pt-1 text-center text-xs">
              <div className="rounded-2xl bg-white/75 px-2 py-2 ring-1 ring-black/5">
                <div className="text-[11px] text-muted-foreground">ผัก</div>
                <b className="num font-bold text-veg">{prof.target.veg}%</b>
              </div>
              <div className="rounded-2xl bg-white/75 px-2 py-2 ring-1 ring-black/5">
                <div className="text-[11px] text-muted-foreground">แป้ง</div>
                <b className="num font-bold text-carb">{prof.target.carb}%</b>
              </div>
              <div className="rounded-2xl bg-white/75 px-2 py-2 ring-1 ring-black/5">
                <div className="text-[11px] text-muted-foreground">โปรตีน</div>
                <b className="num font-bold text-prot">{prof.target.protein}%</b>
              </div>
            </div>
          </div>
        )}
      </section>

      {/* 3 Daily Meal Slots */}
      <section aria-label="มื้อหลักวันนี้" className="grid grid-cols-3 gap-2.5">
        {slotMeals.map((slot) => (
          <MealSlotTile
            key={slot.id}
            label={slot.label}
            Icon={slot.Icon}
            meal={slot.primary}
            profileId={profileId}
            onCapture={triggerCapture}
          />
        ))}
      </section>

      {/* 3 Plate Profiles Switcher */}
      <ProfilePicker value={profileId} onChange={handleProfileChange} />

      {/* Today's Recorded Meals List */}
      {todaysMeals.length > 0 && (
        <section id="today-meals" className="space-y-2.5">
          <h2 className="px-1 font-head text-xs font-semibold text-muted-foreground">รายการมื้อวันนี้</h2>
          <div className="space-y-2.5">
            {todaysMeals.map((m) => {
              const st = m.status ?? "done";
              const hasRatio = m.ratio.veg + m.ratio.carb + m.ratio.protein > 0;
              const sc = st === "done" && m.isFood && hasRatio ? scoreRatio(m.ratio, profileId) : null;
              const isSnack = m.mealType !== "main_meal";
              return (
                <Card key={m.id} className="overflow-hidden">
                  <div className="p-3.5">
                    <Link href={`/meal/${encodeURIComponent(m.id)}`} className="flex min-w-0 items-center gap-3">
                      <MealThumb meal={m} />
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
                          {isSnack && (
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
                    </Link>

                    <div className="mt-2.5 flex items-center justify-between gap-2 border-t border-border pt-2.5">
                      <div className="flex items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => handleToggleMealType(m, "main_meal")}
                          className={`cursor-pointer rounded-full border px-2.5 py-0.5 text-[11px] font-semibold transition-colors ${
                            !isSnack
                              ? "border-good bg-accent text-primary"
                              : "border-border bg-white/60 text-muted-foreground"
                          }`}
                        >
                          มื้อหลัก
                        </button>
                        <button
                          type="button"
                          onClick={() => handleToggleMealType(m, "snack")}
                          className={`cursor-pointer rounded-full border px-2.5 py-0.5 text-[11px] font-semibold transition-colors ${
                            isSnack
                              ? "border-good bg-accent text-primary"
                              : "border-border bg-white/60 text-muted-foreground"
                          }`}
                        >
                          ของว่าง
                        </button>
                      </div>

                      <button
                        type="button"
                        onClick={() => handleDeleteMeal(m.id)}
                        aria-label="ลบมื้อนี้"
                        className="cursor-pointer rounded-full p-1.5 text-muted-foreground transition-colors hover:bg-secondary hover:text-destructive"
                      >
                        <Trash2 className="h-4 w-4" />
                      </button>
                    </div>
                  </div>
                </Card>
              );
            })}
          </div>
        </section>
      )}
    </div>
  );
}
