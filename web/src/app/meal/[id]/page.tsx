"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import {
  ArrowLeft,
  Check,
  ChevronDown,
  Eye,
  EyeOff,
  Fish,
  Leaf,
  Loader2,
  RotateCcw,
  Trash2,
  Wheat,
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { PlateSvg, ScoreRing } from "@/components/plate-svg";
import { ShareBars } from "@/components/share-bars";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import {
  DEFAULT_PROFILE,
  advice,
  getProfile,
  mealWeight,
  plateArea,
  scoreRatio,
  scoreWord,
  type MealType,
  type ProfileId,
} from "@/lib/plate";
import {
  deleteCloudMeal,
  deleteLocalMeal,
  getCloudMeal,
  getLocalMeal,
  getPref,
  onLocalMealsChange,
  putLocalMeal,
  updateCloudMealType,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

function formatDayTime(ts: number): string {
  const d = new Date(ts);
  const months = [
    "ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.",
    "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค.",
  ];
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  return `${d.getDate()} ${months[d.getMonth()]} ${d.getFullYear() + 543} · ${hh}:${mm} น.`;
}

function TipBadge({ tip }: { tip: string }) {
  if (tip.startsWith("ผัก")) {
    return (
      <span className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-veg/15 text-veg">
        <Leaf className="h-4 w-4" />
      </span>
    );
  }
  if (tip.startsWith("ข้าว")) {
    return (
      <span className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-carb/15 text-carb">
        <Wheat className="h-4 w-4" />
      </span>
    );
  }
  if (tip.startsWith("โปรตีน") || tip.startsWith("เนื้อสัตว์")) {
    return (
      <span className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-prot/15 text-prot">
        <Fish className="h-4 w-4" />
      </span>
    );
  }
  return (
    <span className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-accent text-primary">
      <Check className="h-4 w-4" />
    </span>
  );
}

export default function MealDetailPage() {
  const params = useParams<{ id: string }>();
  const router = useRouter();
  const { user } = useAuth();
  const { reanalyzeMeal, notify } = useMealCapture();

  const [meal, setMeal] = useState<StoredMeal | null | undefined>(undefined);
  const [profileId, setProfileId] = useState<ProfileId>(DEFAULT_PROFILE);
  const [showMask, setShowMask] = useState(true);
  const [photoUrl, setPhotoUrl] = useState<string | null>(null);
  const [overlayUrl, setOverlayUrl] = useState<string | null>(null);

  const id = decodeURIComponent(String(params?.id || ""));
  const prof = useMemo(() => getProfile(profileId), [profileId]);

  useEffect(() => {
    setProfileId(getPref<ProfileId>("plateProfile", DEFAULT_PROFILE));
    let active = true;

    async function load() {
      const local = await getLocalMeal(id);
      if (local) {
        if (active) setMeal(local);
        return;
      }
      const supabase = getSupabaseBrowserClient();
      if (user && supabase) {
        const cloud = await getCloudMeal(supabase, id);
        if (active) setMeal(cloud);
        return;
      }
      if (active) setMeal(null);
    }

    void load();
    const unsub = onLocalMealsChange(() => {
      void load();
    });
    return () => {
      active = false;
      unsub();
    };
  }, [id, user]);

  useEffect(() => {
    let url1: string | null = null;
    if (meal?.photoBlob) {
      url1 = URL.createObjectURL(meal.photoBlob);
      setPhotoUrl(url1);
    } else if (meal?.photoSrc) {
      setPhotoUrl(meal.photoSrc);
    } else {
      setPhotoUrl(null);
    }

    let url2: string | null = null;
    if (meal?.overlayBlob) {
      url2 = URL.createObjectURL(meal.overlayBlob);
      setOverlayUrl(url2);
    } else {
      setOverlayUrl(null);
    }

    return () => {
      if (url1) URL.revokeObjectURL(url1);
      if (url2) URL.revokeObjectURL(url2);
    };
  }, [meal?.photoBlob, meal?.photoSrc, meal?.overlayBlob]);

  if (meal === undefined) {
    return (
      <div className="mx-auto max-w-xl px-4 py-16 text-center text-sm text-muted-foreground">
        กำลังโหลดรายละเอียดมื้อ…
      </div>
    );
  }

  if (meal === null) {
    return (
      <div className="mx-auto max-w-xl space-y-4 px-4 py-16 text-center">
        <h1 className="font-head text-2xl font-bold">ไม่พบมื้ออาหารนี้</h1>
        <p className="text-sm text-muted-foreground">อาจถูกลบออกไปแล้ว หรือบันทึกไว้บนอุปกรณ์อื่น</p>
        <Button asChild>
          <Link href="/">กลับหน้าหลัก</Link>
        </Button>
      </div>
    );
  }

  const status = meal.status ?? "done";
  const hasPlateRatio = meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0;
  const computedArea = meal.classAreas
    ? plateArea(meal.classAreas, profileId)
    : {
        foodCoverage: 1,
        liquidCoverage: 0,
        fruitPct: 0,
        ratio: meal.ratio,
        score: hasPlateRatio ? scoreRatio(meal.ratio, profileId) : null,
        profile: profileId,
        target: prof.target,
      };
  const score = meal.isFood && hasPlateRatio ? scoreRatio(meal.ratio, profileId) : null;
  const tips =
    meal.isFood && score !== null ? advice({ ...computedArea, ratio: meal.ratio, score }, profileId) : [];
  const isSnack = meal.mealType !== "main_meal";

  async function handleSetMealType(nextType: MealType) {
    if (!meal) return;
    const updated: StoredMeal = { ...meal, mealType: nextType, mealWeight: mealWeight(nextType) };
    setMeal(updated);
    await putLocalMeal(updated);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase) {
      await updateCloudMealType(supabase, meal.id, nextType);
    }
    notify(nextType === "snack" ? "ตั้งเป็นของว่าง (0.35×)" : "ตั้งเป็นมื้อหลัก (1.0×)");
  }

  async function handleDelete() {
    if (!meal) return;
    if (!window.confirm("ลบมื้อนี้ออกจากประวัติ?")) return;
    await deleteLocalMeal(meal.id);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase) {
      await deleteCloudMeal(supabase, meal.id);
    }
    notify("ลบมื้ออาหารแล้ว");
    router.push("/");
  }

  return (
    <div className="mx-auto max-w-[680px]">
      {/* Top Photo + Light Liquid Glass Overlay Controls */}
      <div className="relative h-[400px] overflow-hidden bg-[#2D2620] sm:mt-4 sm:rounded-[32px]">
        {photoUrl ? (
          <img src={photoUrl} alt={meal.name || "รูปมื้ออาหาร"} className="h-full w-full object-cover" />
        ) : (
          <div className="grid h-full place-items-center px-6 text-center text-sm text-white/75">
            บันทึกเฉพาะสัดส่วนอาหารเพื่อความเป็นส่วนตัว
          </div>
        )}
        {overlayUrl && showMask && (
          <img
            src={overlayUrl}
            alt=""
            className="pointer-events-none absolute inset-0 h-full w-full object-cover opacity-55 mix-blend-color"
          />
        )}
        <div className="pointer-events-none absolute inset-0 bg-gradient-to-b from-black/25 via-transparent to-black/35" />

        {status === "analyzing" && (
          <div className="absolute inset-0 grid place-items-center bg-black/30 backdrop-blur-[2px]">
            <div className="glass-panel flex items-center gap-2.5 rounded-full px-5 py-2.5 text-sm font-semibold">
              <Loader2 className="h-4 w-4 animate-spin text-primary" />
              <span>กำลังแยกพื้นที่หมู่อาหาร…</span>
            </div>
          </div>
        )}

        <div className="absolute inset-x-3.5 top-4 flex items-center justify-between">
          <Link
            href="/"
            aria-label="กลับ"
            className="glass-chip grid h-10 w-10 place-items-center rounded-full text-foreground transition-colors hover:bg-white/90"
          >
            <ArrowLeft className="h-5 w-5" />
          </Link>
          <button
            type="button"
            onClick={handleDelete}
            aria-label="ลบมื้อนี้"
            className="glass-chip grid h-10 w-10 cursor-pointer place-items-center rounded-full text-foreground transition-colors hover:bg-white/90 hover:text-destructive"
          >
            <Trash2 className="h-4 w-4" />
          </button>
        </div>

        {overlayUrl && (
          <div className="absolute bottom-10 left-4">
            <button
              type="button"
              onClick={() => setShowMask((v) => !v)}
              className="glass-chip inline-flex cursor-pointer items-center gap-1.5 rounded-full px-3.5 py-2 text-xs font-semibold text-foreground transition-colors hover:bg-white/90"
            >
              {showMask ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
              <span>{showMask ? "ซ่อนสีหมู่อาหาร" : "แสดงสีหมู่อาหาร"}</span>
            </button>
          </div>
        )}
      </div>

      {/* Overlapping Light Liquid Glass Result Sheet */}
      <div className="relative z-10 -mt-7 space-y-4 px-3 pb-10 sm:px-0">
        <div className="glass-panel space-y-4 rounded-[28px] p-5">
          <div className="flex items-center justify-between gap-2 text-xs font-medium text-muted-foreground">
            <span>{formatDayTime(meal.createdAt)}</span>
            {meal.source === "wearable" && <Badge variant="secondary">จากกล้องห้อยคอ</Badge>}
          </div>

          {status === "analyzing" ? (
            <div className="py-6 text-center">
              <h2 className="font-head text-lg font-bold">กำลังวิเคราะห์สัดส่วนจาน</h2>
              <p className="mt-1 text-sm text-muted-foreground">กำลังแยกพื้นที่ผัก ข้าว-แป้ง และโปรตีนในภาพ</p>
            </div>
          ) : status === "error" ? (
            <div className="space-y-3 py-4 text-center">
              <h2 className="font-head text-lg font-bold text-destructive">วิเคราะห์ไม่สำเร็จ</h2>
              <p className="text-sm text-muted-foreground">{meal.error || "กรุณาลองอีกครั้ง"}</p>
              {meal.photoBlob && (
                <Button onClick={() => reanalyzeMeal(meal)} className="gap-1.5">
                  <RotateCcw className="h-4 w-4" />
                  <span>ลองวิเคราะห์ใหม่</span>
                </Button>
              )}
            </div>
          ) : !meal.isFood ? (
            <div className="py-6 text-center">
              <h2 className="font-head text-lg font-bold">ไม่พบจานอาหารในภาพ</h2>
              <p className="mt-1 text-sm text-muted-foreground">ลองถ่ายจากมุมบนให้เห็นทั้งจานและมีแสงเพียงพอ</p>
            </div>
          ) : score === null ? (
            <div className="py-6 text-center">
              <h2 className="font-head text-lg font-bold">ไม่มีผัก ข้าว หรือโปรตีนให้เทียบ</h2>
              <p className="mt-1 text-sm text-muted-foreground">
                จานนี้มีแต่ผลไม้หรือเครื่องดื่ม จึงไม่ได้ให้คะแนน {prof.code}
              </p>
            </div>
          ) : (
            <>
              <div className="flex items-center gap-4">
                <PlateSvg ratio={meal.ratio} size={84} target={prof.target} />
                <div className="min-w-0">
                  <div className="font-head text-xl font-bold">{meal.name || scoreWord(score)}</div>
                  <div className="text-xs text-muted-foreground">คะแนนโปรไฟล์ {prof.code} จาก 100</div>
                </div>
                <div className="ml-auto">
                  <ScoreRing score={score} size={74} />
                </div>
              </div>

              <ShareBars ratio={meal.ratio} target={prof.target} />

              <div className="space-y-2 border-t border-border pt-3.5">
                <span className="block text-xs font-semibold text-muted-foreground">
                  ขนาดมื้อ (น้ำหนักในงบดุลสะสมวันนี้)
                </span>
                <div className="grid grid-cols-2 gap-1.5 rounded-2xl bg-black/[0.04] p-1">
                  <button
                    type="button"
                    onClick={() => handleSetMealType("main_meal")}
                    className={`cursor-pointer rounded-xl px-3 py-2.5 text-xs font-semibold transition-all ${
                      !isSnack
                        ? "bg-white text-primary shadow-xs ring-1 ring-primary/15"
                        : "text-muted-foreground hover:text-foreground"
                    }`}
                  >
                    มื้อหลัก · 1.0×
                  </button>
                  <button
                    type="button"
                    onClick={() => handleSetMealType("snack")}
                    className={`cursor-pointer rounded-xl px-3 py-2.5 text-xs font-semibold transition-all ${
                      isSnack
                        ? "bg-white text-primary shadow-xs ring-1 ring-primary/15"
                        : "text-muted-foreground hover:text-foreground"
                    }`}
                  >
                    ของว่าง / จานเล็ก · 0.35×
                  </button>
                </div>
              </div>
            </>
          )}
        </div>

        {tips.length > 0 && (
          <Card>
            <CardContent className="space-y-3 p-5">
              <h3 className="font-head text-base font-bold">ปรับจานนี้ให้ดีขึ้น</h3>
              <ul className="space-y-2.5">
                {tips.map((tip, i) => (
                  <li key={i} className="flex items-start gap-3 text-sm leading-relaxed">
                    <TipBadge tip={tip} />
                    <span>{tip}</span>
                  </li>
                ))}
              </ul>
            </CardContent>
          </Card>
        )}

        {computedArea.liquidCoverage > 0.05 && (
          <div className="ceramic-card rounded-2xl px-4 py-3 text-xs text-muted-foreground">
            พบน้ำซุปหรือเครื่องดื่มในภาพ ส่วนนี้จะไม่นับรวมในสัดส่วนจาน
          </div>
        )}

        {meal.isFood && (
          <details className="ceramic-card group rounded-[24px] p-5">
            <summary className="flex cursor-pointer list-none items-center justify-between font-head text-sm font-bold text-foreground">
              <span>สิ่งที่ระบบตรวจพบในภาพ</span>
              <ChevronDown className="h-4 w-4 text-muted-foreground transition-transform group-open:rotate-180" />
            </summary>
            <div className="mt-3 space-y-3">
              {meal.detected && meal.detected.length > 0 && (
                <div className="divide-y divide-border text-sm">
                  {meal.detected.map((d) => (
                    <div key={d.name} className="flex justify-between py-2">
                      <span>{d.name}</span>
                      <span className="num text-muted-foreground">{d.pct}% ของภาพ</span>
                    </div>
                  ))}
                </div>
              )}
              <div className="flex flex-wrap gap-x-3 gap-y-1.5 pt-1 text-xs text-muted-foreground">
                <span className="inline-flex items-center gap-1.5">
                  <i className="h-2.5 w-2.5 rounded-full bg-veg" /> ผัก
                </span>
                <span className="inline-flex items-center gap-1.5">
                  <i className="h-2.5 w-2.5 rounded-full bg-carb" /> ข้าว-แป้ง
                </span>
                <span className="inline-flex items-center gap-1.5">
                  <i className="h-2.5 w-2.5 rounded-full bg-prot" /> โปรตีน
                </span>
                <span className="inline-flex items-center gap-1.5">
                  <i className="h-2.5 w-2.5 rounded-full bg-fruit" /> ผลไม้ (ไม่นับในจาน)
                </span>
              </div>
              <p className="text-xs leading-relaxed text-muted-foreground">
                สัดส่วนคิดจากพื้นที่ที่มองเห็นในภาพ ไม่ใช่น้ำหนัก · รุ่น {meal.modelVersion || "-"}
                {meal.ms ? ` · ${meal.ms} ms` : ""}
              </p>
            </div>
          </details>
        )}
      </div>
    </div>
  );
}
