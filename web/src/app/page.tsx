"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import {
  Camera,
  Copy,
  Drumstick,
  Ellipsis,
  Leaf,
  Plus,
  Share2,
  User,
  UserPlus,
  Utensils,
  Wheat,
  X,
} from "lucide-react";
import { ActivityRings } from "@/components/activity-rings";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { MealMediaImg } from "@/components/meal-media-img";
import { PlateSvg } from "@/components/plate-svg";
import {
  dailyBalance,
  formatCaregiverSummary,
  getProfile,
  plateSummaryTitle,
  scoreWord,
} from "@/lib/plate";
import type { CaregiverLink, StoredMeal } from "@/lib/store";
import { mealHref } from "@/lib/routes";
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

const SHORT_WEEKDAYS_TH = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"];
const FULL_MONTHS_TH = ["มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน", "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"];

function fullDateTh(d: Date): string {
  return `${d.getDate()} ${FULL_MONTHS_TH[d.getMonth()]} ${d.getFullYear() + 543}`;
}

function startOfDayTs(ts: number): number {
  const d = new Date(ts);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}

function fmtHm(ts: number): string {
  const d = new Date(ts);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

export default function TodayPage() {
  const router = useRouter();
  const { user } = useAuth();
  const {
    triggerCapture,
    bleState,
    bleDeviceName,
    bleReceivedBytes,
    triggerBleCapture,
    notify,
  } = useMealCapture();
  const { meals, profileId, followedPatients, profilesById, patientMealsById } = useKinWhyData();

  const [menuOpen, setMenuOpen] = useState(false);
  const [storyModal, setStoryModal] = useState<{ title: string; items: StoredMeal[] } | null>(null);
  const [storyIdx, setStoryIdx] = useState(0);

  useEffect(() => {
    if (!storyModal) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setStoryModal(null);
      } else if (e.key === "ArrowLeft") {
        setStoryIdx((i) => Math.max(0, i - 1));
      } else if (e.key === "ArrowRight") {
        setStoryIdx((i) => {
          if (i + 1 < storyModal.items.length) return i + 1;
          setStoryModal(null);
          return i;
        });
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [storyModal]);

  const prof = getProfile(profileId);

  const snap = useMemo(() => {
    const todayStart = startOfDayTs(Date.now());
    const todays = meals.filter((m) => m.createdAt >= todayStart);
    const chronological = todays.slice().sort((a, b) => a.createdAt - b.createdAt);
    const scored = chronological.filter(
      (m) => m.status === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
    );
    const balance = dailyBalance(scored, profileId);
    const mainCount = scored.filter((m) => m.mealWeight >= 0.8).length;
    const snackCount = scored.length - mainCount;

    const byDay = new Map<number, StoredMeal[]>();
    for (const m of meals) {
      const k = startOfDayTs(m.createdAt);
      const list = byDay.get(k) ?? [];
      list.push(m);
      byDay.set(k, list);
    }

    const last7: { key: number; label: string; score: number | null; hasMeal: boolean }[] = [];
    const scores7d: number[] = [];
    const veg7d: number[] = [];
    const carb7d: number[] = [];
    const prot7d: number[] = [];

    for (let offset = 6; offset >= 0; offset--) {
      const d = new Date(todayStart);
      d.setDate(d.getDate() - offset);
      const k = d.getTime();
      const dayMeals = byDay.get(k) ?? [];
      const dayFood = dayMeals.some((m) => m.status === "done" && m.isFood);
      const dayScored = dayMeals.filter(
        (m) => m.status === "done" && m.isFood && m.ratio.veg + m.ratio.carb + m.ratio.protein > 0,
      );
      const dayBal = dailyBalance(dayScored, profileId);
      if (dayBal) {
        scores7d.push(dayBal.score);
        veg7d.push(dayBal.ratio.veg);
        carb7d.push(dayBal.ratio.carb);
        prot7d.push(dayBal.ratio.protein);
      }
      last7.push({
        key: k,
        label: SHORT_WEEKDAYS_TH[d.getDay()],
        score: dayBal?.score ?? null,
        hasMeal: dayFood,
      });
    }

    const avg = (arr: number[]) =>
      arr.length > 0 ? Math.round(arr.reduce((a, b) => a + b, 0) / arr.length) : null;

    let streak = 0;
    const cursor = new Date(todayStart);
    const hasTodayFood = (byDay.get(cursor.getTime()) ?? []).some((m) => m.status === "done" && m.isFood);
    if (!hasTodayFood) cursor.setDate(cursor.getDate() - 1);
    while ((byDay.get(cursor.getTime()) ?? []).some((m) => m.status === "done" && m.isFood)) {
      streak += 1;
      cursor.setDate(cursor.getDate() - 1);
    }

    return {
      chronological,
      balance,
      mainCount,
      snackCount,
      last7,
      avgScore7d: avg(scores7d),
      avgVeg7d: avg(veg7d),
      avgCarb7d: avg(carb7d),
      avgProt7d: avg(prot7d),
      streakDays: streak,
    };
  }, [meals, profileId]);

  const userInitial = (() => {
    const raw =
      (user?.user_metadata?.full_name as string | undefined) ||
      (user?.user_metadata?.name as string | undefined) ||
      user?.email?.split("@")[0] ||
      "";
    return raw.trim().charAt(0).toUpperCase();
  })();

  const handleCopySummary = async () => {
    if (!snap.balance) return;
    const text = formatCaregiverSummary({
      dateText: fullDateTh(new Date()),
      balance: snap.balance,
      mainCount: snap.mainCount,
      snackCount: snap.snackCount,
      profile: profileId,
    });
    await navigator.clipboard.writeText(text).catch(() => {});
    notify("คัดลอกสรุปส่ง LINE แล้ว");
    setMenuOpen(false);
  };

  const handleShareSummary = async () => {
    if (!snap.balance) return;
    const text = formatCaregiverSummary({
      dateText: fullDateTh(new Date()),
      balance: snap.balance,
      mainCount: snap.mainCount,
      snackCount: snap.snackCount,
      profile: profileId,
    });
    if (navigator.share) {
      await navigator.share({ title: "KinWhy AI สรุปวันนี้", text }).catch(() => {});
    } else {
      await handleCopySummary();
    }
    setMenuOpen(false);
  };

  const openPatientStory = (link: CaregiverLink, idx: number) => {
    const todayStart = startOfDayTs(Date.now());
    const pMeals = (patientMealsById[link.patient_id] ?? [])
      .filter((m) => m.status === "done" && m.isFood && m.createdAt >= todayStart)
      .slice()
      .sort((a, b) => a.createdAt - b.createdAt);
    const title = profilesById[link.patient_id]?.display_name || `สมาชิก ${idx + 1}`;
    if (pMeals.length > 0) {
      setStoryIdx(0);
      setStoryModal({ title, items: pMeals });
    } else {
      router.push("/care");
    }
  };

  const hasToday = snap.chronological.length > 0;
  const latestMeal = snap.chronological[snap.chronological.length - 1];

  return (
    <div className="space-y-6 px-5 pt-4">
      {/* Header */}
      <header className="flex items-center justify-between">
        <h1 className="font-head text-[32px] font-semibold leading-tight tracking-tight text-foreground">
          วันนี้
        </h1>

        <Link
          href="/login"
          aria-label="บัญชีผู้ใช้"
          className="grid h-10 w-10 shrink-0 place-items-center rounded-full transition-transform active:scale-95"
        >
          {user ? (
            <span className="grid h-10 w-10 place-items-center rounded-full bg-primary text-[15px] font-semibold text-primary-foreground">
              {userInitial || "U"}
            </span>
          ) : (
            <span className="grid h-10 w-10 place-items-center rounded-full bg-(--pill) text-foreground">
              <User className="h-[17px] w-[17px]" strokeWidth={1.9} />
            </span>
          )}
        </Link>
      </header>

      {/* IG-style Story Rail */}
      <section aria-label="สตอรี่มื้ออาหารวันนี้" className="-mx-5 overflow-x-auto no-scrollbar">
        <div className="flex items-start gap-3.5 px-5 py-0.5">
          {/* My Story Circle */}
          <div className="relative flex w-[72px] shrink-0 flex-col items-center gap-1.5">
            <button
              type="button"
              onClick={() => {
                if (hasToday) {
                  setStoryIdx(0);
                  setStoryModal({ title: "ของฉัน", items: snap.chronological });
                } else {
                  triggerCapture();
                }
              }}
              aria-label={hasToday ? "ดูสตอรี่มื้ออาหารของฉันวันนี้" : "เพิ่มมื้ออาหาร"}
              className="relative grid h-[72px] w-[72px] cursor-pointer place-items-center rounded-full transition-transform active:scale-95"
            >
              <span
                className={
                  hasToday
                    ? "absolute inset-[1px] rounded-full border-[2.5px] border-brand"
                    : "absolute inset-[1px] rounded-full border-[1.5px] border-dashed border-border"
                }
              />
              <span className="grid h-[60px] w-[60px] place-items-center overflow-hidden rounded-full bg-card">
                {latestMeal ? (
                  <MealMediaImg
                    blob={latestMeal.photoBlob}
                    fallbackSrc={latestMeal.photoSrc}
                    storagePath={latestMeal.photoPath}
                    alt="มื้อล่าสุดวันนี้"
                    className="h-full w-full rounded-full"
                  />
                ) : (
                  <Utensils className="h-5 w-5 text-foreground" strokeWidth={1.8} />
                )}
              </span>
            </button>

            <button
              type="button"
              onClick={triggerCapture}
              aria-label="เพิ่มมื้ออาหาร"
              className="absolute right-0 top-[50px] grid h-[22px] w-[22px] cursor-pointer place-items-center rounded-full bg-primary text-primary-foreground ring-2 ring-background transition-transform active:scale-90"
            >
              <Plus className="h-3 w-3" strokeWidth={2.5} />
            </button>

            <span className="truncate text-[11px] font-semibold text-foreground">ของฉัน</span>
          </div>

          {/* Followed Patients */}
          {followedPatients.map((link, idx) => {
            const pMeals = patientMealsById[link.patient_id] ?? [];
            const todayStart = startOfDayTs(Date.now());
            const pToday = pMeals.filter((m) => m.status === "done" && m.isFood && m.createdAt >= todayStart);
            const latest = pToday[pToday.length - 1] ?? pMeals[0];
            const name = profilesById[link.patient_id]?.display_name || `สมาชิก ${idx + 1}`;
            return (
              <button
                key={link.id}
                type="button"
                onClick={() => openPatientStory(link, idx)}
                className="flex w-[72px] shrink-0 cursor-pointer flex-col items-center gap-1.5 transition-transform active:scale-95"
              >
                <div className="relative grid h-[72px] w-[72px] place-items-center rounded-full">
                  <span
                    className={
                      pToday.length > 0
                        ? "absolute inset-[1px] rounded-full border-[2.5px] border-brand"
                        : "absolute inset-[1px] rounded-full border-[1.5px] border-border"
                    }
                  />
                  <span className="grid h-[60px] w-[60px] place-items-center overflow-hidden rounded-full bg-(--pill)">
                    {latest ? (
                      <MealMediaImg
                        storagePath={latest.photoPath}
                        alt={name}
                        className="h-full w-full rounded-full"
                      />
                    ) : (
                      <User className="h-5 w-5 text-muted-foreground" strokeWidth={1.8} />
                    )}
                  </span>
                </div>
                <span className="w-full truncate text-center text-[11px] font-medium text-foreground">
                  {name}
                </span>
              </button>
            );
          })}

          {/* Follow by code */}
          <Link
            href="/care?follow=1"
            className="flex w-[72px] shrink-0 flex-col items-center gap-1.5 transition-transform active:scale-95"
          >
            <div className="relative grid h-[72px] w-[72px] place-items-center rounded-full">
              <span className="absolute inset-[2px] rounded-full border-[1.5px] border-dashed border-border" />
              <span className="grid h-[60px] w-[60px] place-items-center rounded-full bg-(--pill) text-muted-foreground">
                <UserPlus className="h-5 w-5" strokeWidth={1.8} />
              </span>
            </div>
            <span className="truncate text-[11px] font-medium text-muted-foreground">ติดตาม</span>
          </Link>
        </div>
      </section>

      {/* BLE Live Pill */}
      {bleState !== "disconnected" && (
        <div className="liquid-glass-dock flex items-center justify-between gap-3 rounded-full px-4 py-2.5">
          <Link href="/care?camera=1" className="flex min-w-0 items-center gap-2">
            <span
              className={`h-2 w-2 shrink-0 rounded-full ${
                bleState === "connected" || bleState === "receiving"
                  ? "animate-pulse bg-good"
                  : "animate-pulse bg-ok"
              }`}
            />
            <span className="truncate text-xs font-semibold text-foreground">
              {bleState === "receiving"
                ? `กำลังรับภาพ ${Math.round(bleReceivedBytes / 1024)} KB`
                : bleDeviceName || (bleState === "scanning" ? "กำลังค้นหากล้อง..." : "กำลังเชื่อมต่อ...")}
            </span>
            {bleState === "connected" && (
              <span className="shrink-0 rounded-full bg-good/15 px-2 py-0.5 text-[10px] font-bold text-good">
                เชื่อมต่อแล้ว
              </span>
            )}
          </Link>
          {bleState === "connected" && (
            <button
              type="button"
              onClick={() => void triggerBleCapture()}
              className="shrink-0 cursor-pointer rounded-full bg-primary px-3.5 py-1.5 text-xs font-semibold text-primary-foreground"
            >
              ถ่ายภาพ
            </button>
          )}
        </div>
      )}

      {/* Hero Card (Activity Rings + Score + Next Meal) */}
      <section className="ceramic-card relative space-y-4 rounded-[24px] p-5">
        {snap.balance && (
          <div className="absolute right-4 top-4">
            <button
              type="button"
              onClick={() => setMenuOpen((v) => !v)}
              aria-label="แชร์หรือคัดลอกสรุป"
              className="grid h-8 w-8 cursor-pointer place-items-center rounded-full bg-(--pill) text-muted-foreground hover:text-foreground"
            >
              <Ellipsis className="h-4 w-4" />
            </button>
            {menuOpen && (
              <>
                <div
                  aria-hidden="true"
                  onClick={() => setMenuOpen(false)}
                  className="fixed inset-0 z-10"
                />
                <div className="ceramic-card absolute right-0 top-10 z-20 w-48 overflow-hidden rounded-[16px] p-1">
                  <button
                    type="button"
                    onClick={() => void handleShareSummary()}
                    className="flex w-full cursor-pointer items-center gap-2 rounded-[12px] px-3 py-2 text-left text-xs font-medium text-foreground hover:bg-(--pill)"
                  >
                    <Share2 className="h-3.5 w-3.5" />
                    แชร์สรุปวันนี้
                  </button>
                  <button
                    type="button"
                    onClick={() => void handleCopySummary()}
                    className="flex w-full cursor-pointer items-center gap-2 rounded-[12px] px-3 py-2 text-left text-xs font-medium text-foreground hover:bg-(--pill)"
                  >
                    <Copy className="h-3.5 w-3.5" />
                    คัดลอกสรุปส่ง LINE
                  </button>
                </div>
              </>
            )}
          </div>
        )}

        <div className="flex justify-center pt-1">
          <ActivityRings
            ratio={snap.balance?.ratio ?? { veg: 0, carb: 0, protein: 0 }}
            target={prof.target}
            score={snap.balance?.score}
            size={176}
          />
        </div>

        {snap.balance ? (
          <>
            <div className="space-y-0.5 text-center">
              <h2 className="font-head text-xl font-semibold text-foreground">
                {scoreWord(snap.balance.score)}
              </h2>
              <p className="text-xs font-medium text-muted-foreground">
                {snap.mainCount > 0 && snap.snackCount > 0
                  ? `${snap.mainCount} มื้อหลัก · ${snap.snackCount} ของว่าง`
                  : snap.mainCount > 0
                    ? `${snap.mainCount} มื้อหลัก`
                    : `${snap.snackCount} ของว่าง`}
              </p>
            </div>

            <div className="grid grid-cols-3 items-center divide-x divide-border pt-0.5 text-center">
              {[
                { label: "ผัก", val: snap.balance.ratio.veg, t: prof.target.veg, color: "var(--veg)" },
                { label: "แป้ง", val: snap.balance.ratio.carb, t: prof.target.carb, color: "var(--carb)" },
                { label: "โปรตีน", val: snap.balance.ratio.protein, t: prof.target.protein, color: "var(--prot)" },
              ].map((m) => (
                <div key={m.label} className="space-y-0.5">
                  <div className="flex items-center justify-center gap-1.5 text-[11px] font-medium text-muted-foreground">
                    <span className="h-1.5 w-1.5 rounded-full" style={{ background: m.color }} />
                    <span>{m.label}</span>
                  </div>
                  <p className="num text-base font-medium text-foreground">
                    {Math.round(m.val)}
                    <span className="text-[11px] text-muted-foreground">/{Math.round(m.t)}%</span>
                  </p>
                </div>
              ))}
            </div>

            <div className="border-t border-border pt-3">
              <p className="text-xs leading-relaxed text-foreground/85">{snap.balance.nextMeal}</p>
            </div>
          </>
        ) : (
          <div className="space-y-3.5 text-center">
            <div className="space-y-1">
              <h2 className="font-head text-xl font-semibold text-foreground">พร้อมบันทึกมื้อแรก</h2>
              <p className="text-[13px] text-muted-foreground">
                ถ่ายภาพจานอาหาร แล้ว AI จะประเมินสัดส่วนให้
              </p>
            </div>
            <button
              type="button"
              onClick={triggerCapture}
              className="flex h-[52px] w-full cursor-pointer items-center justify-center gap-2 rounded-full bg-primary text-[15px] font-semibold text-primary-foreground transition-transform active:scale-98"
            >
              <Camera className="h-4 w-4" />
              ถ่ายมื้อแรก
            </button>
          </div>
        )}
      </section>

      {/* Stats Section */}
      <section className="space-y-3">
          <h3 className="px-1 text-[13px] font-medium text-muted-foreground">สถิติของคุณ</h3>

          <div className="grid grid-cols-2 gap-3">
            {/* 7-Day Average Score */}
            <div className="ceramic-card flex min-h-[140px] flex-col justify-between rounded-[20px] p-3.5">
              <div>
                <p className="truncate text-xs font-medium text-muted-foreground">คะแนนเฉลี่ย 7 วัน</p>
                <p className="num font-head mt-1 text-[30px] font-light leading-none text-foreground">
                  {snap.avgScore7d ?? "—"}
                </p>
              </div>
              <div className="grid grid-cols-7 items-end gap-1 pt-3">
                {snap.last7.map((d) => {
                  const h = d.score !== null ? Math.max(6, Math.round((d.score / 100) * 42)) : 0;
                  return (
                    <div key={d.key} className="flex flex-col items-center gap-1">
                      <div className="relative h-[42px] w-1.5 overflow-hidden rounded-full bg-(--track)">
                        {d.score !== null && (
                          <div
                            className="absolute inset-x-0 bottom-0 rounded-full bg-foreground"
                            style={{ height: h }}
                          />
                        )}
                      </div>
                      <span className="text-[11px] font-medium text-muted-foreground">{d.label}</span>
                    </div>
                  );
                })}
              </div>
            </div>

            {/* Streak */}
            <div className="ceramic-card flex min-h-[140px] flex-col justify-between rounded-[20px] p-3.5">
              <div>
                <p className="truncate text-xs font-medium text-muted-foreground">บันทึกต่อเนื่อง</p>
                <p className="num font-head mt-1 flex items-baseline gap-1 leading-none text-foreground">
                  <span className="text-[30px] font-light">{snap.streakDays}</span>
                  <span className="text-[13px] font-medium text-muted-foreground">วัน</span>
                </p>
              </div>
              <div className="grid grid-cols-7 gap-1 pt-3">
                {snap.last7.map((d) => (
                  <div key={d.key} className="flex flex-col items-center gap-1.5">
                    <span
                      className={`h-2 w-2 rounded-full ${
                        d.hasMeal ? "bg-foreground" : "bg-(--track)"
                      }`}
                    />
                    <span className="text-[11px] font-medium text-muted-foreground">{d.label}</span>
                  </div>
                ))}
              </div>
            </div>
          </div>

          {/* Full-width 7-Day Average Ratio Card */}
          <div className="ceramic-card space-y-3 rounded-[20px] p-4">
            <div className="flex items-center justify-between">
              <p className="text-xs font-medium text-muted-foreground">สัดส่วนเฉลี่ย 7 วัน</p>
              <span className="num text-[11px] font-medium text-muted-foreground">{prof.code}</span>
            </div>

            <div className="space-y-2.5">
              {[
                { label: "ผัก", actual: snap.avgVeg7d, target: prof.target.veg, color: "var(--veg)" },
                { label: "แป้ง", actual: snap.avgCarb7d, target: prof.target.carb, color: "var(--carb)" },
                { label: "โปรตีน", actual: snap.avgProt7d, target: prof.target.protein, color: "var(--prot)" },
              ].map((row) => {
                const tInt = Math.max(1, Math.round(row.target));
                const frac = row.actual !== null ? Math.min(1, Math.max(0.06, row.actual / tInt)) : 0;
                return (
                  <div key={row.label} className="space-y-1">
                    <div className="flex items-center justify-between">
                      <span className="flex items-center gap-1.5 text-[13px] font-medium text-foreground">
                        <span className="h-1.5 w-1.5 rounded-full" style={{ background: row.color }} />
                        {row.label}
                      </span>
                      <span className="num text-xs font-medium text-muted-foreground">
                        {row.actual !== null ? `${row.actual}/${tInt}%` : `—/${tInt}%`}
                      </span>
                    </div>
                    <div className="h-[5px] w-full overflow-hidden rounded-full bg-(--track)">
                      {frac > 0 && (
                        <div
                          className="h-full rounded-full transition-[width] duration-500"
                          style={{ width: `${Math.round(frac * 100)}%`, background: row.color }}
                        />
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
      </section>

      {/* Full-Screen Dark IG Story Viewer Modal (1:1 MealStoryViewer) */}
      {storyModal && storyModal.items[storyIdx] && (() => {
        const current = storyModal.items[storyIdx];
        const hasRatio = current.ratio.veg + current.ratio.carb + current.ratio.protein > 0;
        const storyTitle =
          current.status === "analyzing"
            ? "กำลังวิเคราะห์..."
            : current.status === "error"
              ? "วิเคราะห์ไม่สำเร็จ"
              : !current.isFood
                ? "ไม่พบอาหาร"
                : current.name && current.name.trim()
                  ? current.name
                  : hasRatio
                    ? plateSummaryTitle(current.ratio)
                    : "ผลไม้ / เครื่องดื่ม";

        return (
          <div
            role="dialog"
            aria-modal="true"
            aria-label={storyModal.title}
            className="fixed inset-0 z-50 flex flex-col gap-3 bg-black text-white"
          >
            {/* Progress bars */}
            <div className="flex gap-1 px-3 pt-[max(12px,env(safe-area-inset-top))]">
              {storyModal.items.map((item, i) => (
                <div key={item.id} className="h-[2.5px] flex-1 overflow-hidden rounded-full bg-white/28">
                  <div className={`h-full bg-white ${i <= storyIdx ? "w-full" : "w-0"}`} />
                </div>
              ))}
            </div>

            {/* Top Bar */}
            <div className="flex items-center justify-between px-3.5">
              <div className="flex min-w-0 items-center gap-2.5">
                <MealMediaImg
                  blob={current.photoBlob}
                  fallbackSrc={current.photoSrc}
                  storagePath={current.photoPath}
                  alt={storyModal.title}
                  className="h-[34px] w-[34px] shrink-0 rounded-full border border-white/60"
                />
                <div className="min-w-0 space-y-0.5">
                  <div className="flex items-center gap-1.5">
                    <span className="truncate text-xs font-bold text-white">{storyModal.title}</span>
                    <span className="num text-[11px] font-medium text-white/78">
                      {fmtHm(current.createdAt)} น.
                    </span>
                    <span className="rounded-full bg-white/18 px-1.5 py-0.5 text-[10px] font-semibold text-white/90">
                      {current.mealType === "main_meal" ? "มื้อหลัก" : "ของว่าง"}
                    </span>
                  </div>
                  <p className="num text-[10px] text-white/72">
                    มื้อที่ {storyIdx + 1} จาก {storyModal.items.length}
                  </p>
                </div>
              </div>

              <button
                type="button"
                onClick={() => setStoryModal(null)}
                aria-label="ปิด"
                className="grid h-[34px] w-[34px] shrink-0 cursor-pointer place-items-center rounded-full bg-white/15 backdrop-blur-md"
              >
                <X className="h-4 w-4" />
              </button>
            </div>

            {/* Framed Photo + IG-style 35% / 65% Tap Zones */}
            <div className="relative mx-3 flex-1 overflow-hidden rounded-[20px] border border-white/14 bg-black">
              <MealMediaImg
                blob={current.photoBlob}
                fallbackSrc={current.photoSrc}
                storagePath={current.photoPath}
                alt={storyTitle}
                fit="contain"
                className="h-full w-full bg-black"
              />

              <button
                type="button"
                aria-label="มื้อก่อนหน้า"
                onClick={() => setStoryIdx((i) => Math.max(0, i - 1))}
                className="absolute inset-y-0 left-0 w-[35%] cursor-pointer"
              />
              <button
                type="button"
                aria-label="มื้อถัดไป"
                onClick={() => {
                  if (storyIdx + 1 < storyModal.items.length) {
                    setStoryIdx((i) => i + 1);
                  } else {
                    setStoryModal(null);
                  }
                }}
                className="absolute inset-y-0 right-0 w-[65%] cursor-pointer"
              />
            </div>

            {/* Bottom Liquid Glass Summary Card */}
            <div className="mx-4 mb-[max(16px,env(safe-area-inset-bottom))] rounded-[20px] border border-white/20 bg-[#161618]/75 px-3.5 pt-2 pb-3.5 backdrop-blur-xl">
              <div className="mx-auto mb-2 h-[3.5px] w-8 rounded-full bg-white/28" />
              <div className="flex items-center gap-3">
                {current.status === "done" && current.isFood && hasRatio && (
                  <PlateSvg ratio={current.ratio} size={46} target={prof.target} />
                )}

                <div className="min-w-0 flex-1 space-y-1">
                  <p className="truncate text-sm font-bold text-white">{storyTitle}</p>
                  {current.status === "done" && current.isFood && hasRatio ? (
                    <div className="flex flex-wrap items-center gap-2 text-[11px] font-semibold text-white/92">
                      <span className="inline-flex items-center gap-1">
                        <Leaf className="h-3 w-3 text-veg" />
                        <span className="num">ผัก {Math.round(current.ratio.veg)}%</span>
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <Wheat className="h-3 w-3 text-carb" />
                        <span className="num">แป้ง {Math.round(current.ratio.carb)}%</span>
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <Drumstick className="h-3 w-3 text-prot" />
                        <span className="num">โปรตีน {Math.round(current.ratio.protein)}%</span>
                      </span>
                    </div>
                  ) : (
                    <p className="text-[11px] text-white/75">
                      {current.status === "analyzing" ? "กำลังวิเคราะห์ภาพ..." : "แตะดูรายละเอียด"}
                    </p>
                  )}
                </div>

                <Link
                  href={mealHref(current.id)}
                  onClick={() => setStoryModal(null)}
                  className="shrink-0 rounded-full bg-white px-3 py-2 text-xs font-bold text-black transition-transform active:scale-94"
                >
                  รายละเอียด
                </Link>
              </div>
            </div>
          </div>
        );
      })()}
    </div>
  );
}
