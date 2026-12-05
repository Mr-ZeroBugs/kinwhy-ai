"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { Check, ChevronRight, Copy, LogIn, LogOut, Radio, Sparkles, Trash2 } from "lucide-react";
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

function MealThumb({ meal }: { meal: StoredMeal }) {
  const [src, setSrc] = useState<string | null>(null);
  useEffect(() => {
    if (meal.photoBlob) {
      const u = URL.createObjectURL(meal.photoBlob);
      setSrc(u);
      return () => URL.revokeObjectURL(u);
    }
    setSrc(meal.photoSrc ?? null);
  }, [meal.photoBlob, meal.photoSrc]);

  if (!src) {
    return (
      <div className="grid h-14 w-14 shrink-0 place-items-center rounded-2xl bg-secondary text-xs text-muted-foreground">
        จาน
      </div>
    );
  }
  return <img src={src} alt={meal.name || "มื้ออาหาร"} className="h-14 w-14 shrink-0 rounded-2xl object-cover" />;
}

export default function TodayDashboardPage() {
  const { user, signOut } = useAuth();
  const { captureBlob, status, retryModel, deviceState, notify } = useMealCapture();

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
    notify("คัดลอกสรุปส่งผู้ดูแลแล้ว พร้อมวางใน LINE");
    setTimeout(() => setCopied(false), 2000);
  }

  const pctLoaded = status.total ? Math.round((status.loaded / status.total) * 100) : 0;

  return (
    <div className="mx-auto max-w-[1240px] lg:grid lg:grid-cols-[minmax(0,1.02fr)_minmax(0,1fr)] lg:gap-4">
      {/* Left: Photo Hero + Frosted Summary Card */}
      <section className="relative h-[440px] overflow-hidden bg-[#221F1B] lg:sticky lg:top-6 lg:my-6 lg:ml-6 lg:h-[calc(100vh-48px)] lg:min-h-[540px] lg:max-h-[840px] lg:rounded-[30px]">
        <img src={heroPhotoUrl} alt={latestMeal?.name || DEMO_DEFAULT.name} className="h-full w-full object-cover" />
        {heroMaskUrl && (
          <img
            src={heroMaskUrl}
            alt=""
            className="pointer-events-none absolute inset-0 h-full w-full object-cover opacity-55 mix-blend-color"
          />
        )}
        <div className="pointer-events-none absolute inset-0 bg-gradient-to-b from-black/35 via-transparent to-black/45" />

        {/* Top Bar: Brand + Account/Login status */}
        <div className="absolute inset-x-3.5 top-4 flex items-center justify-between gap-2">
          <div className="glass-panel inline-flex h-10 items-center gap-2 rounded-full px-3.5 text-sm font-bold text-foreground">
            <KinWhyLogo size={22} />
            <span className="font-head">KinWhy AI</span>
          </div>

          <div className="flex items-center gap-2">
            {user ? (
              <button
                type="button"
                onClick={() => signOut()}
                className="glass-panel inline-flex h-10 cursor-pointer items-center gap-1.5 rounded-full px-3.5 text-xs font-semibold text-foreground transition-colors hover:brightness-105"
                title={user.email ?? ""}
              >
                <span className="max-w-[120px] truncate">{user.email}</span>
                <LogOut className="h-3.5 w-3.5 text-muted-foreground" />
              </button>
            ) : (
              <Link
                href="/login"
                className="glass-panel inline-flex h-10 items-center gap-1.5 rounded-full px-3.5 text-xs font-semibold text-foreground transition-colors hover:brightness-105"
              >
                <LogIn className="h-3.5 w-3.5 text-primary" />
                <span>เข้าสู่ระบบ / Guest</span>
              </Link>
            )}
          </div>
        </div>

        {/* Bottom Glass Summary Card */}
        <Link
          href={latestMeal ? `/meal/${encodeURIComponent(latestMeal.id)}` : "#samples"}
          className="glass-panel absolute inset-x-3 bottom-3.5 block rounded-[24px] p-4 transition-all hover:brightness-[1.02] sm:inset-x-4 sm:bottom-4"
        >
          <div className="flex items-center gap-3.5">
            <PlateSvg ratio={heroRatio} size={62} target={prof.target} />
            <div className="min-w-0">
              <div className="text-xs text-muted-foreground">
                {balance ? `งบดุลวันนี้ · ${balance.mealCount} มื้อ (${prof.code})` : `ตัวอย่าง · ${DEMO_DEFAULT.name}`}
              </div>
              <div className="font-head text-lg font-bold leading-snug text-foreground">{scoreWord(heroScore)}</div>
            </div>
            <div className="ml-auto">
              <ScoreRing score={heroScore} size={60} />
            </div>
          </div>

          <div className="mt-3 flex flex-wrap gap-1.5">
            <span className="inline-flex items-center gap-1.5 rounded-full bg-foreground/5 px-2.5 py-1 text-xs font-medium">
              <i className="h-2 w-2 rounded-full bg-veg" /> ผัก <b className="num">{Math.round(heroRatio.veg)}%</b>
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-foreground/5 px-2.5 py-1 text-xs font-medium">
              <i className="h-2 w-2 rounded-full bg-carb" /> ข้าว-แป้ง <b className="num">{Math.round(heroRatio.carb)}%</b>
            </span>
            <span className="inline-flex items-center gap-1.5 rounded-full bg-foreground/5 px-2.5 py-1 text-xs font-medium">
              <i className="h-2 w-2 rounded-full bg-prot" /> โปรตีน <b className="num">{Math.round(heroRatio.protein)}%</b>
            </span>
          </div>
        </Link>
      </section>

      {/* Right: Workspace Body */}
      <div className="mx-auto w-full max-w-[620px] space-y-5 px-4 py-6 lg:px-6 lg:py-10">
        {deviceState !== "off" && (
          <div className="inline-flex items-center gap-2 rounded-full border border-border bg-card px-3.5 py-1.5 text-xs font-semibold">
            <Radio className={`h-3.5 w-3.5 ${deviceState === "live" ? "text-good" : "text-ok"}`} />
            <span>
              {deviceState === "live" ? "กล้องห้อยคอ: เชื่อมต่อแล้ว (รอรับภาพ)" : "กำลังเชื่อมกล้องห้อยคอ…"}
            </span>
          </div>
        )}

        {status.state === "loading" && (
          <Card>
            <CardContent className="flex items-center justify-between gap-3 p-3.5 text-xs">
              <span>{status.total ? `กำลังเตรียมโมเดลในเครื่อง ${pctLoaded}%` : "กำลังเตรียมโมเดล…"}</span>
              <div className="h-1.5 w-28 overflow-hidden rounded-full bg-secondary">
                <div className="h-full bg-primary transition-[width]" style={{ width: `${pctLoaded}%` }} />
              </div>
            </CardContent>
          </Card>
        )}

        {status.state === "error" && (
          <Card>
            <CardContent className="flex items-center justify-between gap-3 p-3.5 text-xs text-destructive">
              <span>โหลดโมเดลในเครื่องไม่สำเร็จ: {status.message}</span>
              <Button size="sm" variant="outline" onClick={retryModel}>
                ลองใหม่
              </Button>
            </CardContent>
          </Card>
        )}

        <header className="space-y-1">
          <div className="flex items-center justify-between gap-2">
            <span className="font-head text-sm font-semibold text-primary">{greetingTh()}</span>
            <Badge variant={user ? "default" : "outline"} className="text-[11px]">
              {user ? "ซิงก์ Supabase แล้ว" : "โหมด Guest (ในเครื่อง)"}
            </Badge>
          </div>
          <h1 className="font-head text-2xl font-bold tracking-tight sm:text-3xl">
            {todaysMeals.length ? "งบดุลอาหารวันนี้" : "วันนี้กินอะไรดี"}
          </h1>
          <p className="text-sm text-muted-foreground">
            {todaysMeals.length
              ? `${todaysMeals.length} มื้อ · ${thaiDateLabel()}`
              : `${thaiDateLabel()} · แตะปุ่มถ่ายมื้อนี้ หรือลองกับเมนูตัวอย่างด้านล่าง`}
          </p>
        </header>

        {/* 3 Plate Profiles Switcher */}
        <ProfilePicker value={profileId} onChange={handleProfileChange} />

        {/* Daily Cumulative Balance + Next Meal + Caregiver Summary */}
        {balance && (
          <Card>
            <CardHeader className="pb-3">
              <div className="flex items-center justify-between gap-2">
                <CardTitle>งบดุลสะสมวันนี้</CardTitle>
                <span className="num text-xs font-medium text-muted-foreground">
                  {snackCount > 0
                    ? `มื้อหลัก ${mainCount} · ของว่าง ${snackCount} (ถ่วงน้ำหนัก ${balance.totalWeight})`
                    : `${balance.mealCount} มื้อ`}
                </span>
              </div>
              <CardDescription>คำนวณแบบถ่วงน้ำหนัก (มื้อหลัก 1.0× · ของว่าง 0.35×)</CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              <ShareBars ratio={balance.ratio} target={prof.target} />

              <div className="rounded-2xl border border-border bg-accent p-3.5">
                <div className="mb-1 flex items-center gap-1.5 text-xs font-bold text-primary">
                  <Sparkles className="h-3.5 w-3.5" />
                  <span>แนะนำมื้อถัดไป</span>
                </div>
                <p className="text-sm leading-relaxed text-foreground">{balance.nextMeal}</p>
              </div>

              <Button variant="secondary" className="w-full sm:w-auto" onClick={handleCopySummary}>
                {copied ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
                <span>คัดลอกสรุปส่งผู้ดูแล / แพทย์ (LINE)</span>
              </Button>
            </CardContent>
          </Card>
        )}

        {/* Logged Meals Today */}
        {todaysMeals.length > 0 && (
          <section id="today-meals" className="space-y-2.5">
            <h2 className="font-head text-sm font-semibold text-muted-foreground">มื้อที่บันทึกวันนี้</h2>
            <div className="space-y-2.5">
              {todaysMeals.map((m) => {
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
                                ของว่าง 0.35×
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
                        {sc !== null && <ScoreRing score={sc} size={44} />}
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
                                : "border-border bg-background text-muted-foreground"
                            }`}
                          >
                            มื้อหลัก 1.0×
                          </button>
                          <button
                            type="button"
                            onClick={() => handleToggleMealType(m, "snack")}
                            className={`cursor-pointer rounded-full border px-2.5 py-0.5 text-[11px] font-semibold transition-colors ${
                              isSnack
                                ? "border-good bg-accent text-primary"
                                : "border-border bg-background text-muted-foreground"
                            }`}
                          >
                            ของว่าง 0.35×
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

        {/* Interactive Sample Selector */}
        <section id="samples" className="space-y-2.5">
          <div className="flex items-baseline justify-between gap-2">
            <h2 className="font-head text-sm font-semibold text-muted-foreground">
              ลองวิเคราะห์กับรูปตัวอย่าง (โมเดล v7)
            </h2>
          </div>
          <div className="grid grid-cols-4 gap-2.5">
            {SAMPLES.map((s) => {
              const ratio = sampleMeta[s.key]?.ratio;
              const sc = ratio ? scoreRatio(ratio, profileId) : null;
              return (
                <button
                  key={s.key}
                  type="button"
                  onClick={() => handleRunSample(s.key)}
                  className="group relative cursor-pointer space-y-1.5 text-left"
                >
                  <div className="relative aspect-square overflow-hidden rounded-2xl bg-muted">
                    <img
                      src={`/samples/${s.key}.jpg`}
                      alt={s.name}
                      className="h-full w-full object-cover transition-transform duration-300 group-hover:scale-105"
                    />
                    {sc !== null && (
                      <span
                        className="num absolute top-1.5 right-1.5 rounded-full px-2 py-0.5 text-xs font-bold text-white shadow-sm"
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

        {/* Explainer Card */}
        <Card>
          <CardContent className="flex items-start gap-4 p-5">
            <PlateSvg ratio={prof.target} size={86} target={prof.target} />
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
      </div>
    </div>
  );
}
