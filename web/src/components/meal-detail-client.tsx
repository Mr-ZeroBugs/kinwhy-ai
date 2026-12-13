"use client";

import React, { useEffect, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import {
  ChevronLeft,
  Eye,
  EyeOff,
  Loader2,
  RefreshCw,
  Sparkles,
  Trash2,
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useLanguage } from "@/components/language-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { MealMediaImg } from "@/components/meal-media-img";
import { PlateSvg } from "@/components/plate-svg";
import { ShareBars } from "@/components/share-bars";
import {
  advice,
  CLASS_NAMES_EN,
  CLASS_NAMES_TH,
  DEFAULT_PROFILE,
  detectedFromClassAreas,
  getProfile,
  mealWeight,
  plateSummaryTitle,
  scoreRatio,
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

const VALID_PROFILES: ReadonlySet<string> = new Set([
  "default",
  "kid",
  "senior",
  "diabetes",
  "kidney",
]);

export function MealDetailClient({ id }: { id: string }) {
  const router = useRouter();
  const { user } = useAuth();
  const { locale, t } = useLanguage();
  const { reanalyzeMeal, notify } = useMealCapture();

  const [meal, setMeal] = useState<StoredMeal | null>(null);
  const [loading, setLoading] = useState(true);
  const [showOverlay, setShowOverlay] = useState(true);
  const [profileId, setProfileId] = useState<ProfileId>(DEFAULT_PROFILE);
  const [isReadOnly, setIsReadOnly] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [deleting, setDeleting] = useState(false);

  useEffect(() => {
    setLoading(true);
    setMeal(null);
    setConfirmDelete(false);

    const search = typeof window !== "undefined" ? new URLSearchParams(window.location.search) : null;
    const ro = search?.get("readonly") === "1";
    const profileParam = search?.get("profile");
    setIsReadOnly(ro);

    if (profileParam && VALID_PROFILES.has(profileParam)) {
      setProfileId(profileParam as ProfileId);
    } else {
      setProfileId(getPref<ProfileId>("plateProfile", DEFAULT_PROFILE));
    }

    let cancelled = false;
    const load = async () => {
      if (!ro) {
        const local = await getLocalMeal(id);
        if (local) {
          if (!cancelled) {
            setMeal(local);
            setLoading(false);
          }
          return;
        }
      }
      const supabase = getSupabaseBrowserClient();
      if (supabase) {
        const cloud = await getCloudMeal(supabase, id);
        if (!cancelled) {
          setMeal(cloud);
        }
      }
      if (!cancelled) {
        setLoading(false);
      }
    };
    void load();

    const unsub = onLocalMealsChange(() => {
      if (ro) return;
      void getLocalMeal(id).then((m) => {
        if (!cancelled && m) setMeal(m);
      });
    });

    return () => {
      cancelled = true;
      unsub();
    };
  }, [id]);

  useEffect(() => {
    if (!confirmDelete) return;
    const onHwBack = (ev: Event) => {
      ev.preventDefault();
      if (!deleting) setConfirmDelete(false);
    };
    window.addEventListener("kinwhy:hardware-back", onHwBack);
    return () => window.removeEventListener("kinwhy:hardware-back", onHwBack);
  }, [confirmDelete, deleting]);

  const prof = getProfile(profileId);

  const handleDone = () => {
    if (typeof window !== "undefined" && window.history.length > 1) {
      router.back();
    } else {
      router.push(isReadOnly ? "/care" : "/history");
    }
  };

  const handleToggleType = async (nextType: MealType) => {
    if (!meal || isReadOnly) return;
    const updated: StoredMeal = {
      ...meal,
      mealType: nextType,
      mealWeight: mealWeight(nextType),
    };
    setMeal(updated);
    await putLocalMeal(updated);
    const supabase = getSupabaseBrowserClient();
    if (user && supabase) {
      await updateCloudMealType(supabase, meal.id, nextType);
    }
    notify(
      nextType === "main_meal"
        ? t("บันทึกเป็น มื้อหลัก แล้ว", "Saved as Main meal")
        : t("บันทึกเป็น ของว่าง แล้ว", "Saved as Snack"),
    );
  };

  const handleDelete = async () => {
    if (!meal || isReadOnly || deleting) return;
    setDeleting(true);
    try {
      await deleteLocalMeal(meal.id);
      const supabase = getSupabaseBrowserClient();
      if (user && supabase) {
        await deleteCloudMeal(supabase, meal.id, [meal.photoPath, meal.overlayPath]);
      }
      notify(t("ลบมื้ออาหารแล้ว", "Meal deleted"));
      router.push("/history");
    } finally {
      setDeleting(false);
      setConfirmDelete(false);
    }
  };

  const topBar = (
    <header className="sticky top-0 z-20 -mx-5 flex h-12 items-center justify-between border-b border-border/50 bg-background/85 px-4 backdrop-blur-md">
      <button
        type="button"
        onClick={handleDone}
        className="inline-flex min-w-[60px] cursor-pointer items-center gap-0.5 text-[15px] font-medium text-primary"
        aria-label={t("ย้อนกลับ", "Back")}
      >
        <ChevronLeft className="h-5 w-5 -ml-1" />
        <span className="sr-only">{t("กลับ", "Back")}</span>
      </button>
      <h1 className="font-head text-[17px] font-semibold text-foreground">{t("ผลวิเคราะห์", "Analysis")}</h1>
      <button
        type="button"
        onClick={handleDone}
        className="min-w-[60px] cursor-pointer text-right text-[15px] font-semibold text-primary"
      >
        {t("เสร็จ", "Done")}
      </button>
    </header>
  );

  if (loading) {
    return (
      <div className="space-y-4 px-5 pb-10">
        {topBar}
        <div className="h-[280px] w-full animate-pulse rounded-[22px] bg-muted" />
        <div className="h-44 w-full animate-pulse rounded-[20px] bg-muted" />
      </div>
    );
  }

  if (!meal) {
    return (
      <div className="space-y-4 px-5 pb-10">
        {topBar}
        <div className="ceramic-card space-y-4 rounded-[20px] px-5 py-10 text-center">
          <p className="font-head text-base font-semibold text-foreground">{t("ไม่พบข้อมูลมื้ออาหารนี้", "Meal not found")}</p>
          <Link
            href={isReadOnly ? "/care" : "/"}
            className="inline-flex h-10 items-center rounded-full bg-primary px-5 text-xs font-semibold text-primary-foreground"
          >
            {t("กลับหน้าหลัก", "Back to Home")}
          </Link>
        </div>
      </div>
    );
  }

  const hasOverlay = Boolean(meal.overlayBlob || meal.overlayPath);
  const inferenceSourceLabel =
    meal.via === "local" ? t("ออฟไลน์ (ในเครื่อง)", "Offline (On-Device)") : "Cloud AI";

  const hasRatio = meal.ratio.veg + meal.ratio.carb + meal.ratio.protein > 0;
  const displayAdvice =
    locale === "en" && meal.isFood && hasRatio
      ? advice(
          {
            foodCoverage: 1,
            liquidCoverage: 0,
            fruitPct: 0,
            ratio: meal.ratio,
            score: scoreRatio(meal.ratio, profileId),
            profile: profileId,
            target: prof.target,
          },
          profileId,
          "en",
        )
      : (meal.advice ?? []);

  const thToEnName = new Map(
    Object.entries(CLASS_NAMES_TH).map(([key, thName]) => [thName, CLASS_NAMES_EN[key] ?? thName]),
  );
  const displayDetected =
    meal.classAreas && Object.keys(meal.classAreas).length > 0
      ? detectedFromClassAreas(meal.classAreas, locale)
      : (meal.detected ?? []).map((item) => ({
          ...item,
          name: locale === "en" ? (thToEnName.get(item.name) ?? item.name) : item.name,
        }));

  return (
    <div className="space-y-4 px-5 pb-10">
      {topBar}

      {/* Photo Frame (280px height matching iOS MealDetailView) */}
      <div className="relative h-[280px] w-full overflow-hidden rounded-[22px] bg-muted">
        <MealMediaImg
          blob={meal.photoBlob}
          fallbackSrc={meal.photoSrc}
          storagePath={meal.photoPath}
          alt={t("ภาพมื้ออาหาร", "Meal photo")}
          className="h-full w-full"
        />

        {showOverlay && hasOverlay && (
          <MealMediaImg
            blob={meal.overlayBlob}
            storagePath={meal.overlayPath}
            alt={t("เลเยอร์แยกกลุ่มอาหาร", "Food segmentation overlay")}
            className="pointer-events-none absolute inset-0 h-full w-full bg-transparent opacity-65"
          />
        )}

        {hasOverlay && (
          <button
            type="button"
            onClick={() => setShowOverlay((v) => !v)}
            className="absolute right-3 bottom-3 inline-flex cursor-pointer items-center gap-1.5 rounded-full bg-black/65 px-3 py-1.5 text-xs font-semibold text-white backdrop-blur-md transition-opacity hover:bg-black/75"
          >
            {showOverlay ? <Eye className="h-3.5 w-3.5" /> : <EyeOff className="h-3.5 w-3.5" />}
            <span>{showOverlay ? t("ซ่อนสีแยกส่วน", "Hide overlay") : t("แสดงสีแยกส่วน", "Show overlay")}</span>
          </button>
        )}
      </div>

      {meal.status === "analyzing" ? (
        <div className="ceramic-card space-y-2.5 rounded-[20px] p-5 text-center">
          <Loader2 className="mx-auto h-6 w-6 animate-spin text-primary" />
          <p className="font-head text-base font-semibold text-foreground">{t("กำลังวิเคราะห์จานอาหาร...", "Analyzing plate...")}</p>
          <p className="text-xs text-muted-foreground">{t("ประเมินพื้นที่ผัก ข้าว-แป้ง และโปรตีน", "Measuring vegetables, carbs, and protein")}</p>
        </div>
      ) : meal.status === "error" ? (
        <div className="ceramic-card space-y-3 rounded-[20px] p-5 text-center">
          <p className="text-sm font-semibold text-destructive">{meal.error || t("วิเคราะห์ไม่สำเร็จ", "Analysis failed")}</p>
          {!isReadOnly && meal.photoBlob && (
            <button
              type="button"
              onClick={() => void reanalyzeMeal(meal)}
              className="inline-flex h-10 cursor-pointer items-center gap-1.5 rounded-full bg-primary px-4 text-xs font-semibold text-primary-foreground"
            >
              <RefreshCw className="h-3.5 w-3.5" />
              {t("ลองวิเคราะห์ใหม่", "Retry analysis")}
            </button>
          )}
        </div>
      ) : !meal.isFood ? (
        <div className="ceramic-card space-y-2 rounded-[20px] p-5 text-center">
          <p className="font-head text-base font-semibold text-foreground">{t("ภาพนี้ไม่ใช่อาหารบนจาน", "No food detected")}</p>
          <p className="text-xs text-muted-foreground">{t("AI ตรวจไม่พบอาหารชัดเจน จึงไม่นำมานับรวมในสถิติ", "AI did not detect a clear meal, so it will not be counted in your stats.")}</p>
        </div>
      ) : (
        <>
          {/* Plate Summary + Share Bars + Meal Type Capsule */}
          <div className="ceramic-card space-y-4 rounded-[20px] p-4">
            <div className="flex items-center gap-4">
              <PlateSvg ratio={meal.ratio} size={64} target={prof.target} />
              <div className="min-w-0 flex-1">
                <h2 className="font-head text-[17px] font-semibold leading-snug text-foreground">
                  {plateSummaryTitle(meal.ratio, locale)}
                </h2>
                <p className="mt-0.5 text-xs text-muted-foreground">
                  {t(`โปรไฟล์ ${prof.code}`, `Profile ${prof.code}`)} · {inferenceSourceLabel}
                </p>
              </div>
            </div>

            <ShareBars ratio={meal.ratio} target={prof.target} />

            {!isReadOnly && (
              <div className="grid grid-cols-2 gap-1 rounded-full bg-(--pill) p-1">
                {(
                  [
                    { id: "main_meal", label: t("มื้อหลัก", "Main meal") },
                    { id: "snack", label: t("ของว่าง", "Snack") },
                  ] as { id: MealType; label: string }[]
                ).map((opt) => {
                  const active =
                    meal.mealType === opt.id || (opt.id === "snack" && meal.mealType === "drink");
                  return (
                    <button
                      key={opt.id}
                      type="button"
                      onClick={() => void handleToggleType(opt.id)}
                      className={`cursor-pointer rounded-full py-1.5 text-xs font-semibold transition-all ${
                        active ? "bg-background text-foreground shadow-xs" : "text-muted-foreground"
                      }`}
                    >
                      {opt.label}
                    </button>
                  );
                })}
              </div>
            )}
          </div>

          {/* Advice Card */}
          {displayAdvice.length > 0 && (
            <div className="ceramic-card space-y-2.5 rounded-[20px] p-4">
              <div className="flex items-center gap-1.5">
                <Sparkles className="h-4 w-4 text-primary" />
                <h3 className="text-[15px] font-semibold text-foreground">{t("คำแนะนำ", "Tips")}</h3>
              </div>
              <ul className="space-y-1.5 text-[13px] leading-relaxed text-foreground/90">
                {displayAdvice.map((tip, i) => (
                  <li key={i} className="flex items-start gap-2">
                    <span className="mt-1.5 h-1.5 w-1.5 shrink-0 rounded-full bg-primary/70" />
                    <span>{tip}</span>
                  </li>
                ))}
              </ul>
            </div>
          )}

          {/* Detected Food Components Card */}
          {displayDetected.length > 0 && (
            <div className="ceramic-card space-y-2.5 rounded-[20px] p-4">
              <h3 className="text-[15px] font-semibold text-foreground">{t("องค์ประกอบที่พบ", "Detected items")}</h3>
              <div className="divide-y divide-border/50">
                {displayDetected.map((item) => (
                  <div
                    key={item.name}
                    className="flex items-center justify-between py-2 first:pt-0 last:pb-0 text-[13px]"
                  >
                    <span className="font-medium text-foreground">{item.name}</span>
                    <span className="font-semibold tabular-nums text-muted-foreground">
                      {item.pct.toFixed(1)}%
                    </span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </>
      )}

      {!isReadOnly && (
        <button
          type="button"
          onClick={() => setConfirmDelete(true)}
          className="ceramic-card flex h-12 w-full cursor-pointer items-center justify-center gap-2 rounded-[20px] text-sm font-semibold text-destructive transition-colors hover:bg-destructive/5"
        >
          <Trash2 className="h-4 w-4" />
          <span>{t("ลบมื้อนี้", "Delete meal")}</span>
        </button>
      )}

      <p className="px-3 pb-4 text-center text-[11px] leading-relaxed text-muted-foreground">
        {t(
          "ผลวิเคราะห์เป็นการประเมินโดย AI จากภาพถ่าย เพื่อช่วยติดตามสัดส่วนอาหารทั่วไป ไม่ใช่คำแนะนำทางการแพทย์",
          "AI analysis estimates plate proportions from photos for general nutrition tracking and is not medical advice.",
        )}
      </p>

      {/* Delete Confirmation Modal */}
      {confirmDelete && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-5 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-labelledby="delete-meal-title"
        >
          <div className="w-full max-w-xs space-y-4 rounded-[24px] border border-border bg-card p-5 text-center shadow-2xl">
            <div className="space-y-1.5">
              <h3 id="delete-meal-title" className="font-head text-base font-semibold text-foreground">
                {t("ลบมื้อนี้?", "Delete this meal?")}
              </h3>
              <p className="text-xs leading-relaxed text-muted-foreground">
                {t(
                  "การลบจะเอามื้อนี้ออกจากประวัติและคำนวณสถิติใหม่",
                  "Deleting will remove this meal from your history and recalculate stats.",
                )}
              </p>
            </div>
            <div className="grid grid-cols-2 gap-2.5">
              <button
                type="button"
                onClick={() => setConfirmDelete(false)}
                disabled={deleting}
                className="h-10 cursor-pointer rounded-full bg-(--pill) text-sm font-semibold text-foreground"
              >
                {t("ยกเลิก", "Cancel")}
              </button>
              <button
                type="button"
                onClick={() => void handleDelete()}
                disabled={deleting}
                className="h-10 cursor-pointer rounded-full bg-destructive text-sm font-semibold text-destructive-foreground disabled:opacity-60"
              >
                {deleting ? t("กำลังลบ...", "Deleting...") : t("ลบ", "Delete")}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
