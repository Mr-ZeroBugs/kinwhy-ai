"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import {
  Camera,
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
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  dailyBalance,
  formatCaregiverSummary,
  getProfile,
  mealWeight,
  scoreRatio,
  scoreWord,
  type MealType,
  type PlateRatio,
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

const SAMPLES: { key: string; name: string }[] = [
  { key: "khaopad_goong_real", name: "ข้าวผัดกุ้ง" },
  { key: "kaomangai_real", name: "ข้าวมันไก่" },
  { key: "padthai_real", name: "ผัดไทย" },
  { key: "kaprao_real", name: "กะเพราหมูสับ" },
  { key: "fish_corn_broccoli", name: "ปลา ข้าวโพด บรอกโคลี" },
  { key: "chicken_broccoli_rice", name: "ไก่ บรอกโคลี ข้าว" },
  { key: "shrimp_rice_veggies", name: "กุ้ง ข้าว ผักรวม" },
  { key: "nutrition5k_plate", name: "ไก่ ผักย่าง" },
];

const DEMO_DEFAULT: { photo: string; mask: string; name: string; ratio: PlateRatio } = {
  photo: "/samples/khaopad_goong_real.jpg",
  mask: "/demo/khaopad_goong_real-mask.png",
  name: "ข้าวผัดกุ้ง",
  ratio: { veg: 35.1, carb: 49.4, protein: 15.5 },
};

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

function greetingTh(): string {
  const h = new Date().getHours();
  if (h < 11) return "สวัสดีตอนเช้า";
  if (h < 16) return "สวัสดีตอนกลางวัน";
  return "สวัสดีตอนเย็น";
}

function thaiDateLabel(): string {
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
      <div className="grid h-14 w-14 shrink-0 place-items-center rounded-2xl bg-secondary text-xs text-muted-foreground">
        จาน
      </div>
    );
  }
  return <img src={src} alt={meal.name || "มื้ออาหาร"} className="h-14 w-14 shrink-0 rounded-2xl object-cover" />;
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
        className="ceramic-card group flex aspect-[1/1.1] cursor-pointer flex-col items-center justify-center gap-1.5 rounded-[22px] p-2.5 text-center transition-all hover:-translate-y-0.5 active:scale-[0.98]"
      >
        <span className="grid h-10 w-10 place-items-center rounded-full bg-accent text-primary transition-transform group-hover:scale-105">
          <Icon className="h-5 w-5" />
        </span>
        <span className="font-head text-sm font-bold text-foreground">{label}</span>
        <span className="inline-flex items-center gap-1 text-[11px] font-medium text-muted-foreground">
          <Camera className="h-3 w-3" />
          <span>แตะเพื่อถ่าย</span>
        </span>
      </button>
    );
  }

  const st = meal.status ?? "done";
  const hasRatio = meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0;
  const sc = st === "done" && meal.isFood && hasRatio ? scoreRatio(meal.ratio, profileId) : null;
  const sub =
    st === "analyzing"
      ? "กำลังวิเคราะห์"
      : st === "error"
        ? "ไม่สำเร็จ"
        : sc === null
          ? meal.isFood
            ? "ผลไม้/น้ำ"
            : "ไม่พบอาหาร"
          : scoreWord(sc);

  return (
    <Link
      href={`/meal/${encodeURIComponent(meal.id)}`}
      className="relative aspect-[1/1.1] overflow-hidden rounded-[22px] bg-[#2D2620] shadow-[0_6px_18px_-8px_rgba(32,24,16,0.28)] transition-transform hover:-translate-y-0.5"
    >
      {src && <img src={src} alt={label} className="absolute inset-0 h-full w-full object-cover" />}
      <div className="absolute inset-0 bg-gradient-to-t from-black/70 via-black/15 to-transparent" />
      {sc !== null && (
        <span
          className="num absolute top-2 right-2 rounded-full px-2 py-0.5 text-xs font-bold text-white shadow-sm"
          style={{
            background: sc >= 70 ? "var(--good)" : sc >= 50 ? "var(--ok)" : "var(--low)",
          }}
        >
          {sc}
        </span>
      )}
      <div className="absolute inset-x-2.5 bottom-2.5 leading-tight text-white">
        <div className="font-head text-sm font-bold">{label}</div>
        <div className="truncate text-[11px] text-white/85">{sub}</div>
      </div>
    </Link>
  );
}

export default function TodayDashboardPage() {
  const { user } = useAuth();
  const { captureBlob, triggerCapture, status, retryModel, deviceState, notify } = useMealCapture();

  const [profileId, setProfileId] = useState<ProfileId>("standard");
  const [meals, setMeals] = useState<StoredMeal[]>([]);
  const [sampleMeta, setSampleMeta] = useState<Record<string, { ratio: PlateRatio }>>({});
  const [heroPhotoUrl, setHeroPhotoUrl] = useState<string>(DEMO_DEFAULT.photo);
  const [heroMaskUrl, setHeroMaskUrl] = useState<string | undefined>(DEMO_DEFAULT.mask);
  const [copied, setCopied] = useState(false);

  const prof = useMemo(() => getProfile(profileId), [profileId]);

  useEffect(() => {
    setProfileId(getPref<ProfileId>("plateProfile", "standard"));
    fetch("/demo/samples.json")
      .then((r) => r.json())
      .then((data) => setSampleMeta(data))
      .catch(() => {});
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
            return hit ? { ...cm, photoBlob: hit.photoBlob, overlayBlob: hit.overlayBlob, photoSrc: hit.photoSrc, name: hit.name } : cm;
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
      return { ...slot, primary: list[0], extras: list.slice(1) };
    });
  }, [todaysMeals]);

  const extraMeals = useMemo(() => slotMeals.flatMap((s) => s.extras), [slotMeals]);

  const latestMeal = scoredToday[0] ?? todaysMeals[0];
  const heroRatio = balance ? balance.ratio : DEMO_DEFAULT.ratio;
  const heroScore = balance ? balance.score : scoreRatio(DEMO_DEFAULT.ratio, profileId);

  useEffect(() => {
    if (!latestMeal) {
      setHeroPhotoUrl(DEMO_DEFAULT.photo);
      setHeroMaskUrl(DEMO_DEFAULT.mask);
      return;
    }
    let u1: string | null = null;
    let u2: string | null = null;
    if (latestMeal.photoBlob) {
      u1 = URL.createObjectURL(latestMeal.photoBlob);
      setHeroPhotoUrl(u1);
    } else {
      setHeroPhotoUrl(latestMeal.photoSrc || DEMO_DEFAULT.photo);
    }
    if (latestMeal.overlayBlob) {
      u2 = URL.createObjectURL(latestMeal.overlayBlob);
      setHeroMaskUrl(u2);
    } else {
      setHeroMaskUrl(undefined);
    }
    return () => {
      if (u1) URL.revokeObjectURL(u1);
      if (u2) URL.revokeObjectURL(u2);
    };
  }, [latestMeal]);

  function handleProfileChange(next: ProfileId) {
    setProfileId(next);
    setPref("plateProfile", next);
    notify(`เปลี่ยนโปรไฟล์เป็น ${getProfile(next).code}`);
  }

  async function handleRunSample(key: string) {
    const res = await fetch(`/samples/${key}.jpg`);
    const blob = await res.blob();
    await captureBlob(blob);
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
    notify("ลบมื้ออาหารออกแล้ว");
  }

  async function handleCopySummary() {
    if (!balance) return;
    const text = formatCaregiverSummary({
      dateText: thaiDateLabel(),
      balance,
      mainCount,
      snackCount,
      profile: profileId,
    });
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
    }
    setCopied(true);
    notify("คัดลอกสรุปส่งครอบครัว/ผู้ดูแลแล้ว พร้อมวางใน LINE");
    setTimeout(() => setCopied(false), 2000);
  }

  const pctLoaded = status.total ? Math.round((status.loaded / status.total) * 100) : 0;

  return (
    <div className="mx-auto max-w-[1220px] lg:grid lg:grid-cols-[minmax(0,1.02fr)_minmax(0,1fr)] lg:gap-4">
      {/* Left: Photo Hero + Light Liquid Glass Summary Sheet */}
      <section className="relative h-[430px] overflow-hidden bg-[#2D2620] lg:sticky lg:top-6 lg:my-6 lg:ml-6 lg:h-[calc(100vh-48px)] lg:min-h-[540px] lg:max-h-[840px] lg:rounded-[32px]">
        <img src={heroPhotoUrl} alt={latestMeal?.name || DEMO_DEFAULT.name} className="h-full w-full object-cover" />
        {heroMaskUrl && (
          <img
            src={heroMaskUrl}
            alt=""
            className="pointer-events-none absolute inset-0 h-full w-full object-cover opacity-55 mix-blend-color"
          />
        )}
        <div className="pointer-events-none absolute inset-0 bg-gradient-to-b from-black/25 via-transparent to-black/35" />

        {/* Top Bar: Frosted Liquid Glass Brand + Account Pill */}
        <div className="absolute inset-x-3.5 top-4 flex items-center justify-between gap-2">
          <div className="glass-chip inline-flex h-10 items-center gap-2 rounded-full px-3.5 text-sm font-bold text-foreground">
            <KinWhyLogo size={22} />
            <span className="font-head">KinWhy AI</span>
          </div>

          <Link
            href="/login"
            className="glass-chip inline-flex h-10 items-center gap-2 rounded-full px-3.5 text-xs font-semibold text-foreground transition-all hover:bg-white/85"
          >
            {user ? (
              <>
                <span className="grid h-6 w-6 place-items-center rounded-full bg-primary text-[11px] font-bold text-white">
                  {(user.email || "U")[0].toUpperCase()}
                </span>
                <span className="max-w-[120px] truncate">{user.email?.split("@")[0]}</span>
              </>
            ) : (
              <>
                <LogIn className="h-3.5 w-3.5 text-primary" />
                <span>เข้าสู่ระบบ</span>
              </>
            )}
          </Link>
        </div>

        {/* Bottom Light Liquid Glass Card */}
        <Link
          href={latestMeal ? `/meal/${encodeURIComponent(latestMeal.id)}` : "#samples"}
          className="glass-panel absolute inset-x-3 bottom-3.5 block rounded-[26px] p-4 transition-transform hover:-translate-y-0.5 sm:inset-x-4 sm:bottom-4"
        >
          <div className="flex items-center gap-3.5">
            <PlateSvg ratio={heroRatio} size={62} target={prof.target} />
            <div className="min-w-0">
              <div className="text-xs font-medium text-muted-foreground">
                {balance ? `งบดุลวันนี้ · ${balance.mealCount} มื้อ (${prof.code})` : `ตัวอย่าง · ${DEMO_DEFAULT.name}`}
              </div>
              <div className="font-head text-lg font-bold leading-snug text-foreground">{scoreWord(heroScore)}</div>
            </div>
            <div className="ml-auto">
              <ScoreRing score={heroScore} size={60} />
            </div>
          </div>

          <div className="mt-3 flex flex-wrap gap-1.5">
            <span className="inline-flex items-center gap-1.5 rounded-full bg-white/70 px-2.5 py-1 text-xs font-medium ring-1 ring-black/5">
              <i className="h-2 w-2 rounded-full bg-veg" /> ผัก <b className="num">{Math.round(heroRatio.veg)}%</b>
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-white/70 px-2.5 py-1 text-xs font-medium ring-1 ring-black/5">
              <i className="h-2 w-2 rounded-full bg-carb" /> ข้าว-แป้ง <b className="num">{Math.round(heroRatio.carb)}%</b>
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-white/70 px-2.5 py-1 text-xs font-medium ring-1 ring-black/5">
              <i className="h-2 w-2 rounded-full bg-prot" /> โปรตีน <b className="num">{Math.round(heroRatio.protein)}%</b>
            </span>
          </div>
        </Link>
      </section>

      {/* Right: Calm Daylight Workspace */}
      <div className="mx-auto w-full max-w-[600px] space-y-5 px-4 py-6 lg:px-6 lg:py-10">
        {deviceState !== "off" && (
          <div className="glass-panel inline-flex items-center gap-2 rounded-full px-3.5 py-1.5 text-xs font-semibold">
            <Radio className={`h-3.5 w-3.5 ${deviceState === "live" ? "text-good" : "text-ok"}`} />
            <span>
              {deviceState === "live" ? "กล้องห้อยคอ: เชื่อมต่อแล้ว (รอรับภาพ)" : "กำลังเชื่อมกล้องห้อยคอ…"}
            </span>
          </div>
        )}

        {status.state === "loading" && (
          <Card>
            <CardContent className="flex items-center justify-between gap-3 p-3.5 text-xs">
              <span>{status.total ? `กำลังเตรียมระบบวิเคราะห์ออฟไลน์ ${pctLoaded}%` : "กำลังเตรียมระบบวิเคราะห์…"}</span>
              <div className="h-1.5 w-28 overflow-hidden rounded-full bg-secondary">
                <div className="h-full bg-primary transition-[width]" style={{ width: `${pctLoaded}%` }} />
              </div>
            </CardContent>
          </Card>
        )}

        {status.state === "error" && (
          <Card>
            <CardContent className="flex items-center justify-between gap-3 p-3.5 text-xs text-destructive">
              <span>เตรียมระบบวิเคราะห์ไม่สำเร็จ</span>
              <Button size="sm" variant="outline" onClick={retryModel}>
                ลองใหม่
              </Button>
            </CardContent>
          </Card>
        )}

        <header className="space-y-1">
          <div className="font-head text-sm font-semibold text-primary">{greetingTh()}</div>
          <h1 className="font-head text-2xl font-bold tracking-tight sm:text-3xl">
            {todaysMeals.length ? "มื้อของวันนี้" : "วันนี้กินอะไรดี"}
          </h1>
          <p className="text-sm text-muted-foreground">
            {todaysMeals.length
              ? `${todaysMeals.length} มื้อ · ${thaiDateLabel()}`
              : `${thaiDateLabel()} · ถ่ายจากมุมบนให้เห็นทั้งจาน`}
          </p>
        </header>

        {/* 3 Daily Meal Slots (เช้า · กลางวัน · เย็น) */}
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

        {/* Daily Cumulative Balance + Next Meal + Caregiver Summary */}
        {balance && (
          <Card>
            <CardHeader className="pb-3">
              <div className="flex items-center justify-between gap-2">
                <CardTitle>งบดุลสะสมวันนี้</CardTitle>
                <span className="num text-xs font-medium text-muted-foreground">
                  {snackCount > 0 ? `มื้อหลัก ${mainCount} · ของว่าง ${snackCount}` : `${balance.mealCount} มื้อ`}
                </span>
              </div>
              <CardDescription>สัดส่วนรวมตลอดวัน เทียบเป้าหมายโปรไฟล์ {prof.code}</CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              <ShareBars ratio={balance.ratio} target={prof.target} />

              <div className="rounded-2xl border border-primary/15 bg-accent/80 p-3.5">
                <div className="mb-1 flex items-center gap-1.5 text-xs font-bold text-primary">
                  <Sparkles className="h-3.5 w-3.5" />
                  <span>แนะนำมื้อถัดไป</span>
                </div>
                <p className="text-sm leading-relaxed text-foreground">{balance.nextMeal}</p>
              </div>

              <Button variant="secondary" className="w-full sm:w-auto" onClick={handleCopySummary}>
                {copied ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
                <span>ส่งสรุปให้ครอบครัว / แพทย์ (LINE)</span>
              </Button>
            </CardContent>
          </Card>
        )}

        {/* Additional Meals Today (including quick Main/Snack toggle) */}
        {extraMeals.length > 0 && (
          <section id="today-meals" className="space-y-2.5">
            <h2 className="font-head text-sm font-semibold text-muted-foreground">มื้ออื่นวันนี้</h2>
            <div className="space-y-2.5">
              {extraMeals.map((m) => {
                const st = m.status ?? "done";
                const hasRatio = m.ratio.veg + m.ratio.carb + m.ratio.protein > 0;
                const sc = st === "done" && m.isFood && hasRatio ? scoreRatio(m.ratio, profileId) : null;
                const isSnack = m.mealType !== "main_meal";
                return (
                  <Card key={m.id} className="overflow-hidden">
                    <div className="p-3.5">
                      <Link href={`/meal/${encodeURIComponent(m.id)}`} className="flex items-center gap-3">
                        <MealThumb meal={m} />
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
                            {isSnack && (
                              <Badge variant="secondary" className="text-[10px]">
                                ของว่าง
                              </Badge>
                            )}
                          </div>
                          <div className="num text-xs text-muted-foreground">
                            {timeLabel(m.createdAt)}
                            {sc !== null
                              ? ` · ผัก ${Math.round(m.ratio.veg)}% · แป้ง ${Math.round(m.ratio.carb)}% · โปรตีน ${Math.round(m.ratio.protein)}%`
                              : ""}
                          </div>
                        </div>
                        {sc !== null && <ScoreRing score={sc} size={42} />}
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

        {/* Horizontal Swipeable Sample Shelf on Mobile */}
        <section id="samples" className="space-y-2.5">
          <h2 className="font-head text-sm font-semibold text-muted-foreground">ลองดูตัวอย่างจานอาหาร</h2>
          <div className="no-scrollbar -mx-4 flex gap-3 overflow-x-auto px-4 pb-1 sm:mx-0 sm:grid sm:grid-cols-4 sm:overflow-visible sm:px-0">
            {SAMPLES.map((s) => {
              const ratio = sampleMeta[s.key]?.ratio;
              const sc = ratio ? scoreRatio(ratio, profileId) : null;
              return (
                <button
                  key={s.key}
                  type="button"
                  onClick={() => handleRunSample(s.key)}
                  className="group w-[124px] shrink-0 cursor-pointer space-y-1.5 text-left sm:w-auto"
                >
                  <div className="relative aspect-square overflow-hidden rounded-[20px] bg-muted shadow-xs">
                    <img
                      src={`/samples/${s.key}.jpg`}
                      alt={s.name}
                      className="h-full w-full object-cover transition-transform duration-300 group-hover:scale-105"
                    />
                    {sc !== null && (
                      <span
                        className="num absolute top-2 right-2 rounded-full px-2 py-0.5 text-xs font-bold text-white shadow-sm"
                        style={{
                          background: sc >= 70 ? "var(--good)" : sc >= 50 ? "var(--ok)" : "var(--low)",
                        }}
                      >
                        {sc}
                      </span>
                    )}
                  </div>
                  <div className="truncate text-xs font-medium text-muted-foreground group-hover:text-foreground">
                    {s.name}
                  </div>
                </button>
              );
            })}
          </div>
        </section>

        {/* Clean Plate Explainer */}
        {todaysMeals.length === 0 && (
          <Card>
            <CardContent className="flex items-start gap-4 p-5">
              <PlateSvg ratio={prof.target} size={82} target={prof.target} />
              <div className="space-y-1.5">
                <h3 className="font-head text-base font-bold">
                  จาน {prof.code} · {prof.label_th}
                </h3>
                <div className="flex flex-wrap gap-x-3 gap-y-1 text-xs text-foreground">
                  <span className="inline-flex items-center gap-1.5">
                    <i className="h-2.5 w-2.5 rounded-full bg-veg" /> ผัก <b>{prof.target.veg}%</b>
                  </span>
                  <span className="inline-flex items-center gap-1.5">
                    <i className="h-2.5 w-2.5 rounded-full bg-carb" /> ข้าว-แป้ง <b>{prof.target.carb}%</b>
                  </span>
                  <span className="inline-flex items-center gap-1.5">
                    <i className="h-2.5 w-2.5 rounded-full bg-prot" /> โปรตีน <b>{prof.target.protein}%</b>
                  </span>
                </div>
                <p className="text-xs leading-relaxed text-muted-foreground">
                  อ้างอิง: {prof.source_th} · สัดส่วนคิดจากพื้นที่ที่มองเห็นบนจาน ผลไม้กินแยกหลังอาหาร
                </p>
              </div>
            </CardContent>
          </Card>
        )}
      </div>
    </div>
  );
}
