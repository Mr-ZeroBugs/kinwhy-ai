"use client";

import React, { useEffect, useState } from "react";
import Link from "next/link";
import {
  Camera,
  Check,
  ChevronRight,
  Copy,
  Loader2,
  Plus,
  Radio,
  Share2,
  UserPlus,
  Users,
  Wifi,
  X,
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { PatientProfileModal } from "@/components/patient-profile-modal";
import { DEFAULT_PROFILE, dailyBalance } from "@/lib/plate";
import {
  acceptCaregiverInvite,
  createCaregiverInvite,
  listCaregiverLinks,
  revokeCaregiverLink,
  type CaregiverLink,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

function fmtHm(ts: number): string {
  const d = new Date(ts);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

function formatCodeSpaced(code: string): string {
  const clean = code.trim();
  return clean.length === 6 ? `${clean.slice(0, 3)} ${clean.slice(3)}` : clean;
}

function scoreColorVar(score: number): string {
  if (score >= 70) return "var(--good)";
  if (score >= 50) return "var(--ok)";
  return "var(--low)";
}

export default function CarePage() {
  const { user } = useAuth();
  const {
    bleSupported,
    bleState,
    bleDeviceName,
    bleReceivedBytes,
    connectBle,
    disconnectBle,
    triggerBleCapture,
    deviceState,
    connectLive,
    disconnectLive,
    notify,
  } = useMealCapture();
  const {
    followedPatients,
    myCaregivers,
    pendingInvite,
    profilesById,
    patientMealsById,
    patientLabels,
    setPatientLabel,
    patientNicknameTag,
    reload,
  } = useKinWhyData();

  const [showMenu, setShowMenu] = useState(false);
  const [showFollowModal, setShowFollowModal] = useState(false);
  const [showCameraModal, setShowCameraModal] = useState(false);
  const [inviteCodeInput, setInviteCodeInput] = useState("");
  const [nicknameInput, setNicknameInput] = useState("");
  const [submittingCode, setSubmittingCode] = useState(false);
  const [creatingInvite, setCreatingInvite] = useState(false);
  const [linkToRevoke, setLinkToRevoke] = useState<CaregiverLink | null>(null);
  const [selectedPatient, setSelectedPatient] = useState<{
    link: CaregiverLink;
    name: string;
  } | null>(null);

  useEffect(() => {
    if (typeof window === "undefined") return;
    const params = new URLSearchParams(window.location.search);
    if (params.get("follow") === "1") {
      setShowFollowModal(true);
      window.history.replaceState(null, "", "/care");
    } else if (params.get("camera") === "1") {
      setShowCameraModal(true);
      window.history.replaceState(null, "", "/care");
    }
  }, []);

  const handleCreateInvite = async () => {
    const supabase = getSupabaseBrowserClient();
    if (!user || !supabase) {
      notify("กรุณาเข้าสู่ระบบก่อนสร้างรหัสเชิญ");
      return;
    }
    setCreatingInvite(true);
    try {
      const created = await createCaregiverInvite(supabase, user.id);
      if (created) {
        notify(`สร้างรหัสเชิญ ${created.invite_code} แล้ว`);
        await reload();
      } else {
        notify("สร้างรหัสเชิญไม่สำเร็จ");
      }
    } finally {
      setCreatingInvite(false);
    }
  };

  const handleAcceptInvite = async (e: React.FormEvent) => {
    e.preventDefault();
    const cleanCode = inviteCodeInput.trim().toUpperCase();
    const supabase = getSupabaseBrowserClient();
    if (!cleanCode || !user || !supabase) {
      notify("กรุณาเข้าสู่ระบบก่อนติดตามผู้อื่น");
      return;
    }
    setSubmittingCode(true);
    try {
      const ok = await acceptCaregiverInvite(supabase, cleanCode);
      if (ok) {
        const cleanNick = nicknameInput.trim();
        if (cleanNick) {
          const fresh = await listCaregiverLinks(supabase, user.id).catch(() => []);
          const hit = fresh.find((l) => l.invite_code.toUpperCase() === cleanCode);
          if (hit) setPatientLabel(hit.patient_id, cleanNick);
        }
        notify("ติดตามสมาชิกเรียบร้อยแล้ว");
        setInviteCodeInput("");
        setNicknameInput("");
        setShowFollowModal(false);
        await reload();
      } else {
        notify("รหัสเชิญไม่ถูกต้อง หรือถูกใช้งานแล้ว");
      }
    } finally {
      setSubmittingCode(false);
    }
  };

  const confirmRevoke = async () => {
    if (!linkToRevoke) return;
    const target = linkToRevoke;
    setLinkToRevoke(null);
    const supabase = getSupabaseBrowserClient();
    if (!supabase) return;
    await revokeCaregiverLink(supabase, target.id);
    notify("ยกเลิกการเชื่อมต่อแล้ว");
    await reload();
  };

  const now = new Date();
  const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const bleIsLive = bleState === "connected" || bleState === "receiving";

  return (
    <div className="space-y-5 px-5 pt-4">
      {/* Header matching DeviceView.swift */}
      <header className="relative flex items-center justify-between">
        <h1 className="font-head text-[30px] font-bold leading-tight tracking-tight text-foreground">
          การดูแล
        </h1>

        <div className="relative">
          <button
            type="button"
            onClick={() => setShowMenu((v) => !v)}
            aria-label="เพิ่มผู้ติดตามหรือเชื่อมกล้อง"
            className="relative grid h-[34px] w-[34px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground transition-transform active:scale-95"
          >
            <Plus className="h-[17px] w-[17px]" />
            {(bleIsLive || deviceState === "live") && (
              <span className="absolute -right-0.5 -top-0.5 h-2.5 w-2.5 rounded-full bg-good ring-2 ring-background" />
            )}
          </button>

          {showMenu && (
            <>
              <div
                aria-hidden="true"
                onClick={() => setShowMenu(false)}
                className="fixed inset-0 z-10"
              />
              <div className="ceramic-card absolute right-0 top-10 z-20 w-56 overflow-hidden rounded-[16px] p-1">
                {user && (
                  <button
                    type="button"
                    onClick={() => {
                      setShowMenu(false);
                      setShowFollowModal(true);
                    }}
                    className="flex w-full cursor-pointer items-center gap-2.5 rounded-[12px] px-3 py-2.5 text-left text-xs font-medium text-foreground hover:bg-(--pill)"
                  >
                    <UserPlus className="h-4 w-4" />
                    ติดตามด้วยรหัส 6 หลัก
                  </button>
                )}
                <button
                  type="button"
                  onClick={() => {
                    setShowMenu(false);
                    setShowCameraModal(true);
                  }}
                  className="flex w-full cursor-pointer items-center gap-2.5 rounded-[12px] px-3 py-2.5 text-left text-xs font-medium text-foreground hover:bg-(--pill)"
                >
                  <Radio className="h-4 w-4" />
                  เชื่อมกล้องห้อยคอ (BLE)
                </button>
              </div>
            </>
          )}
        </div>
      </header>

      {/* Live Device Status Card (hidden in + menu when disconnected) */}
      {(bleState !== "disconnected" || deviceState !== "off") && (
        <div
          role="button"
          tabIndex={0}
          onClick={() => setShowCameraModal(true)}
          onKeyDown={(e) => {
            if (e.key === "Enter" || e.key === " ") {
              e.preventDefault();
              setShowCameraModal(true);
            }
          }}
          className={`ceramic-card flex w-full cursor-pointer items-center gap-3 rounded-[20px] p-3.5 text-left transition-colors ${
            bleIsLive || (bleState === "disconnected" && deviceState === "live")
              ? "border border-good/35 bg-good/8"
              : "border border-ok/35 bg-ok/8"
          }`}
        >
          <div
            className={`relative grid h-11 w-11 shrink-0 place-items-center rounded-full ${
              bleIsLive || (bleState === "disconnected" && deviceState === "live")
                ? "bg-good/15 text-good"
                : "bg-ok/15 text-ok"
            }`}
          >
            {bleIsLive ? (
              <Camera className="h-5 w-5" />
            ) : bleState === "disconnected" && deviceState !== "off" ? (
              <Wifi className="h-5 w-5" />
            ) : (
              <Radio className="h-5 w-5" />
            )}
            {(bleIsLive || (bleState === "disconnected" && deviceState === "live")) && (
              <span className="absolute -bottom-0.5 -right-0.5 grid h-4 w-4 place-items-center rounded-full bg-good text-white ring-2 ring-background">
                <Check className="h-2.5 w-2.5" strokeWidth={3} />
              </span>
            )}
          </div>

          <div className="min-w-0 flex-1 space-y-1">
            <div className="flex flex-wrap items-center gap-1.5">
              <p className="truncate text-sm font-bold text-foreground">
                {bleState === "disconnected"
                  ? "Wi-Fi Cloud"
                  : bleDeviceName || "กล้องห้อยคอ BLE"}
              </p>
              {(bleState === "connected" || (bleState === "disconnected" && deviceState === "live")) && (
                <span className="inline-flex items-center gap-1 rounded-full bg-good/15 px-2 py-0.5 text-[11px] font-bold text-good">
                  <span className="h-1.5 w-1.5 animate-pulse rounded-full bg-good" />
                  เชื่อมต่อแล้ว
                </span>
              )}
              {bleState === "receiving" && (
                <span className="num inline-flex items-center gap-1 rounded-full bg-brand/15 px-2 py-0.5 text-[11px] font-bold text-brand">
                  กำลังรับภาพ {Math.round(bleReceivedBytes / 1024)} KB
                </span>
              )}
              {(bleState === "scanning" || bleState === "connecting" || (bleState === "disconnected" && deviceState === "connecting")) && (
                <span className="inline-flex items-center gap-1 rounded-full bg-ok/15 px-2 py-0.5 text-[11px] font-bold text-ok">
                  {bleState === "scanning" ? "กำลังค้นหา..." : "กำลังเชื่อมต่อ..."}
                </span>
              )}
            </div>
          </div>

          {bleIsLive ? (
            <div className="flex shrink-0 items-center gap-1.5">
              <button
                type="button"
                disabled={bleState === "receiving"}
                onClick={(e) => {
                  e.stopPropagation();
                  void triggerBleCapture();
                }}
                className="h-9 cursor-pointer rounded-full bg-primary px-3.5 text-xs font-bold text-primary-foreground transition-transform active:scale-95 disabled:opacity-50"
              >
                ถ่ายภาพ
              </button>
              <ChevronRight className="h-4 w-4 text-muted-foreground/60" />
            </div>
          ) : (
            <ChevronRight className="h-4 w-4 shrink-0 text-muted-foreground/60" />
          )}
        </div>
      )}

      {/* Signed-out compact horizontal row */}
      {!user ? (
        <div className="flex items-center gap-3 py-1">
          <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-(--pill) text-muted-foreground">
            <Users className="h-4 w-4" />
          </span>
          <div className="min-w-0 flex-1">
            <p className="text-sm font-semibold text-foreground">ครอบครัว & ผู้ดูแล</p>
            <p className="text-xs text-muted-foreground">เข้าสู่ระบบเพื่อติดตามและแชร์</p>
          </div>
          <Link
            href="/login"
            className="shrink-0 rounded-full bg-primary px-3.5 py-2 text-xs font-bold text-primary-foreground transition-transform active:scale-95"
          >
            เข้าสู่ระบบ
          </Link>
        </div>
      ) : (
        /* Single-page flat layout separated by hairline dividers */
        <div className="space-y-5">
          {/* Block 1: Following List */}
          <section className="space-y-3">
            <h2 className="text-xs font-semibold text-muted-foreground">กำลังติดตาม</h2>

            {followedPatients.length === 0 ? (
              <button
                type="button"
                onClick={() => setShowFollowModal(true)}
                className="flex w-full cursor-pointer items-center gap-3 py-1 text-left"
              >
                <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-(--pill) text-foreground">
                  <Plus className="h-4 w-4" />
                </span>
                <div className="min-w-0 flex-1">
                  <p className="text-sm font-semibold text-foreground">ติดตามผู้สูงอายุ / คนไข้</p>
                  <p className="text-xs text-muted-foreground">กรอกรหัส 6 หลักจากอีกเครื่อง</p>
                </div>
                <ChevronRight className="h-4 w-4 text-muted-foreground/60" />
              </button>
            ) : (
              <div className="space-y-3">
                {followedPatients.map((link, idx) => {
                  const name = profilesById[link.patient_id]?.display_name || `สมาชิก ${idx + 1}`;
                  const tag = patientNicknameTag(link.patient_id);
                  const initial = name.trim().charAt(0).toUpperCase() || "K";
                  const pMeals = (patientMealsById[link.patient_id] ?? [])
                    .filter((m) => m.status === "done" && m.isFood)
                    .slice()
                    .sort((a, b) => b.createdAt - a.createdAt);
                  const todayMeals = pMeals.filter((m) => m.createdAt >= todayStart);
                  const todayScored = todayMeals.filter((m) => m.ratio.veg + m.ratio.carb + m.ratio.protein > 0);
                  const profId = profilesById[link.patient_id]?.plate_profile ?? DEFAULT_PROFILE;
                  const todayBal = dailyBalance(todayScored, profId);
                  const subtitle =
                    todayMeals.length > 0
                      ? `ล่าสุด ${fmtHm(todayMeals[0].createdAt)} น.`
                      : "วันนี้ยังไม่บันทึก";

                  return (
                    <button
                      key={link.id}
                      type="button"
                      onClick={() => setSelectedPatient({ link, name })}
                      className="flex w-full cursor-pointer items-center gap-3 py-1 text-left"
                    >
                      <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-primary text-sm font-bold text-primary-foreground">
                        {initial}
                      </span>

                      <div className="min-w-0 flex-1 space-y-0.5">
                        <div className="flex items-center gap-1.5">
                          <span className="truncate text-sm font-semibold text-foreground">{name}</span>
                          {tag && (
                            <span className="shrink-0 text-[11px] font-semibold text-brand">{tag}</span>
                          )}
                        </div>
                        <p className="num text-xs text-muted-foreground">{subtitle}</p>
                      </div>

                      {todayBal && (
                        <span
                          className="num rounded-full px-2.5 py-1 text-xs font-bold text-white"
                          style={{ background: scoreColorVar(todayBal.score) }}
                        >
                          {todayBal.score}%
                        </span>
                      )}

                      <ChevronRight className="h-4 w-4 text-muted-foreground/60" />
                    </button>
                  );
                })}
              </div>
            )}
          </section>

          <hr className="border-border" />

          {/* Block 2: Compact Invite Strip */}
          <section className="flex items-center justify-between gap-3">
            <div className="space-y-0.5">
              <p className="text-xs font-semibold text-muted-foreground">รหัสเชิญของคุณ</p>
              {pendingInvite ? (
                <p className="num font-head text-xl font-bold tracking-[0.15em] text-foreground">
                  {formatCodeSpaced(pendingInvite.invite_code)}
                </p>
              ) : (
                <p className="text-sm font-medium text-foreground">ให้ครอบครัวหรือแพทย์กรอก</p>
              )}
            </div>

            {pendingInvite ? (
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={async () => {
                    await navigator.clipboard.writeText(pendingInvite.invite_code).catch(() => {});
                    notify(`คัดลอกรหัส ${pendingInvite.invite_code} แล้ว`);
                  }}
                  aria-label="คัดลอกรหัสเชิญ"
                  className="grid h-[34px] w-[34px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground"
                >
                  <Copy className="h-3.5 w-3.5" />
                </button>
                <button
                  type="button"
                  onClick={async () => {
                    const text = `รหัสเชิญติดตามอาหาร KinWhy AI ของฉัน: ${pendingInvite.invite_code}`;
                    if (navigator.share) {
                      await navigator.share({ text }).catch(() => {});
                    } else {
                      await navigator.clipboard.writeText(text).catch(() => {});
                      notify("คัดลอกข้อความรหัสเชิญแล้ว");
                    }
                  }}
                  aria-label="แชร์รหัสเชิญ"
                  className="grid h-[34px] w-[34px] cursor-pointer place-items-center rounded-full bg-primary text-primary-foreground"
                >
                  <Share2 className="h-3.5 w-3.5" />
                </button>
                <button
                  type="button"
                  onClick={() => setLinkToRevoke(pendingInvite)}
                  aria-label="ยกเลิกรหัสนี้"
                  className="grid h-[34px] w-[34px] cursor-pointer place-items-center rounded-full bg-(--pill) text-muted-foreground"
                >
                  <X className="h-3.5 w-3.5" />
                </button>
              </div>
            ) : (
              <button
                type="button"
                disabled={creatingInvite}
                onClick={() => void handleCreateInvite()}
                className="shrink-0 cursor-pointer rounded-full bg-(--pill) px-3.5 py-2 text-xs font-bold text-foreground transition-transform active:scale-95"
              >
                {creatingInvite ? "กำลังสร้าง..." : "สร้างรหัส"}
              </button>
            )}
          </section>

          {/* Block 3: Active Outgoing Caregivers */}
          {myCaregivers.length > 0 && (
            <>
              <hr className="border-border" />

              <section className="space-y-3">
                <h2 className="text-xs font-semibold text-muted-foreground">
                  ผู้ที่ติดตามคุณ ({myCaregivers.length})
                </h2>

                <div className="space-y-3">
                  {myCaregivers.map((link, idx) => {
                    const cgName =
                      (link.caregiver_id && profilesById[link.caregiver_id]?.display_name) ||
                      `ผู้ดูแล ${idx + 1}`;
                    const initial = cgName.trim().charAt(0).toUpperCase() || "K";
                    return (
                      <div key={link.id} className="flex items-center gap-3">
                        <span className="grid h-[34px] w-[34px] shrink-0 place-items-center rounded-full bg-(--pill) text-xs font-bold text-foreground">
                          {initial}
                        </span>
                        <div className="min-w-0 flex-1">
                          <p className="truncate text-sm font-semibold text-foreground">{cgName}</p>
                          <p className="num text-[11px] text-muted-foreground">รหัส {link.invite_code}</p>
                        </div>
                        <button
                          type="button"
                          onClick={() => setLinkToRevoke(link)}
                          className="cursor-pointer text-xs font-semibold text-destructive"
                        >
                          ยกเลิก
                        </button>
                      </div>
                    );
                  })}
                </div>
              </section>
            </>
          )}
        </div>
      )}

      {/* Confirmation Dialog: Revoke Caregiver Link / Invite */}
      {linkToRevoke && (
        <div role="dialog" aria-modal="true" className="fixed inset-0 z-50 grid place-items-center bg-black/50 p-5">
          <div className="ceramic-card w-full max-w-sm space-y-4 rounded-[24px] p-5">
            <div className="space-y-1.5">
              <h2 className="font-head text-base font-bold text-foreground">
                {linkToRevoke.status === "active" ? "ยกเลิกสิทธิ์ผู้ดูแลคนนี้?" : "ยกเลิกรหัสเชิญนี้?"}
              </h2>
              <p className="text-xs leading-relaxed text-muted-foreground">
                {linkToRevoke.status === "active"
                  ? "ผู้ดูแลคนนี้จะไม่สามารถดูมื้ออาหารของคุณได้อีกต่อไป"
                  : "รหัสเชิญนี้จะไม่สามารถใช้งานได้อีก"}
              </p>
            </div>
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => void confirmRevoke()}
                className="h-11 flex-1 cursor-pointer rounded-full bg-destructive text-xs font-bold text-destructive-foreground"
              >
                ยืนยันการยกเลิก
              </button>
              <button
                type="button"
                onClick={() => setLinkToRevoke(null)}
                className="h-11 cursor-pointer rounded-full bg-(--pill) px-5 text-xs font-semibold text-foreground"
              >
                ปิด
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Sheet 1: FollowByCodeSheet (1:1 DeviceView.swift) */}
      {showFollowModal && (
        <div role="dialog" aria-modal="true" className="fixed inset-0 z-50 overflow-y-auto bg-background px-5 pt-4">
          <div className="mx-auto max-w-[480px] space-y-4">
            <header className="flex items-center justify-between">
              <span className="w-[30px]" />
              <h2 className="font-head text-base font-semibold text-foreground">ติดตามผู้ที่ดูแล</h2>
              <button
                type="button"
                onClick={() => setShowFollowModal(false)}
                aria-label="ปิด"
                className="grid h-[30px] w-[30px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </header>

            {!user ? (
              <div className="space-y-4 pt-2">
                <p className="text-sm text-muted-foreground">
                  กรุณาเข้าสู่ระบบก่อนใช้รหัส 6 หลักติดตามผู้ที่ดูแล
                </p>
                <Link
                  href="/login"
                  className="flex h-[50px] w-full items-center justify-center rounded-full bg-primary text-sm font-bold text-primary-foreground"
                >
                  เข้าสู่ระบบ
                </Link>
              </div>
            ) : (
              <form onSubmit={(e) => void handleAcceptInvite(e)} className="space-y-4 pt-2">
                <p className="text-xs text-muted-foreground">
                  กรอกรหัส 6 หลักที่สร้างจากเครื่องผู้สูงอายุเพื่อเริ่มติดตามมื้ออาหาร
                </p>

                <input
                  type="text"
                  value={inviteCodeInput}
                  onChange={(e) => setInviteCodeInput(e.target.value.toUpperCase())}
                  placeholder="รหัสเชิญ 6 หลัก"
                  maxLength={8}
                  autoFocus
                  className="h-[52px] w-full rounded-[12px] border border-border bg-background px-4 font-mono text-lg font-semibold tracking-wider text-foreground outline-none transition-colors focus:border-primary"
                />

                <input
                  type="text"
                  value={nicknameInput}
                  onChange={(e) => setNicknameInput(e.target.value)}
                  placeholder="ชื่อเล่นช่วยจำ (ไม่บังคับ เช่น คุณคิงคนไข้)"
                  className="h-[50px] w-full rounded-[12px] border border-border bg-background px-4 text-sm text-foreground outline-none transition-colors focus:border-primary"
                />

                <button
                  type="submit"
                  disabled={submittingCode || !inviteCodeInput.trim()}
                  className="flex h-[50px] w-full cursor-pointer items-center justify-center rounded-full bg-primary text-sm font-bold text-primary-foreground disabled:opacity-50"
                >
                  {submittingCode ? "กำลังตรวจสอบ..." : "ติดตาม"}
                </button>
              </form>
            )}
          </div>
        </div>
      )}

      {/* Sheet 2: PendantCameraSheet (Minimal Pairing & Status Sheet) */}
      {showCameraModal && (
        <div role="dialog" aria-modal="true" className="fixed inset-0 z-50 overflow-y-auto bg-background px-5 pt-4 pb-10">
          <div className="mx-auto max-w-[480px] space-y-4">
            <header className="flex items-center justify-between">
              <span className="w-[30px]" />
              <h2 className="font-head text-base font-semibold text-foreground">กล้องห้อยคอ</h2>
              <button
                type="button"
                onClick={() => setShowCameraModal(false)}
                aria-label="ปิด"
                className="grid h-[30px] w-[30px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </header>

            {/* Hero Status Card */}
            <div
              className={`ceramic-card flex flex-col items-center space-y-3 rounded-[24px] p-6 text-center ${
                bleIsLive ? "border border-good/30 bg-good/6" : ""
              }`}
            >
              <div className="relative grid h-[72px] w-[72px] place-items-center">
                {(bleState === "scanning" || bleState === "connecting") && (
                  <>
                    <span className="absolute inset-0 animate-ping rounded-full bg-ok/25" />
                    <span className="absolute inset-1.5 rounded-full bg-ok/15" />
                  </>
                )}
                {bleIsLive && (
                  <span className="absolute -inset-1.5 rounded-full bg-good/15" />
                )}
                <div
                  className={`relative grid h-[72px] w-[72px] place-items-center rounded-full ${
                    bleIsLive
                      ? "bg-good/15 text-good ring-4 ring-good/10"
                      : bleState === "scanning" || bleState === "connecting"
                        ? "bg-ok/15 text-ok"
                        : "bg-(--pill) text-foreground"
                  }`}
                >
                  {bleIsLive ? (
                    <Camera className="h-7 w-7" />
                  ) : (
                    <Radio className="h-7 w-7" />
                  )}
                </div>
                {bleIsLive && (
                  <span className="absolute -bottom-0.5 -right-0.5 grid h-6 w-6 place-items-center rounded-full bg-good text-white ring-2 ring-background">
                    <Check className="h-3.5 w-3.5" strokeWidth={3} />
                  </span>
                )}
              </div>

              <p className="text-base font-bold text-foreground">
                {bleDeviceName ?? "KinWhy Cam BLE"}
              </p>

              {/* Prominent Status Pill */}
              {bleState === "connected" ? (
                <span className="inline-flex items-center gap-1.5 rounded-full bg-good/15 px-3 py-1 text-xs font-bold text-good">
                  <span className="h-2 w-2 animate-pulse rounded-full bg-good" />
                  <Check className="h-3.5 w-3.5" strokeWidth={2.7} />
                  เชื่อมต่อแล้ว
                </span>
              ) : bleState === "receiving" ? (
                <span className="num inline-flex items-center gap-1.5 rounded-full bg-brand/15 px-3 py-1 text-xs font-bold text-brand">
                  <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  กำลังรับภาพ {Math.round(bleReceivedBytes / 1024)} KB
                </span>
              ) : bleState === "scanning" ? (
                <span className="inline-flex items-center gap-1.5 rounded-full bg-ok/15 px-3 py-1 text-xs font-bold text-ok">
                  <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  กำลังค้นหา...
                </span>
              ) : bleState === "connecting" ? (
                <span className="inline-flex items-center gap-1.5 rounded-full bg-ok/15 px-3 py-1 text-xs font-bold text-ok">
                  <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  กำลังเชื่อมต่อ...
                </span>
              ) : (
                <span className="inline-flex items-center gap-1.5 rounded-full bg-(--pill) px-3 py-1 text-xs font-semibold text-muted-foreground">
                  ยังไม่ได้เชื่อมต่อ
                </span>
              )}

              {bleState === "receiving" && (
                <div className="h-1.5 w-full overflow-hidden rounded-full bg-(--pill)">
                  <div className="h-full w-2/3 animate-pulse rounded-full bg-brand" />
                </div>
              )}
            </div>

            {/* Primary / Secondary Action Buttons */}
            {!bleSupported ? (
              <div className="ceramic-card rounded-[16px] p-3.5 text-xs leading-relaxed text-muted-foreground">
                เบราว์เซอร์นี้ไม่รองรับ Web Bluetooth — ใช้ Google Chrome บน Android/Desktop หรือแอป KinWhy AI บน iPhone
              </div>
            ) : bleIsLive ? (
              <div className="flex items-center gap-2.5">
                <button
                  type="button"
                  disabled={bleState === "receiving"}
                  onClick={() => void triggerBleCapture()}
                  className="flex h-12 flex-1 cursor-pointer items-center justify-center gap-2 rounded-full bg-primary text-sm font-bold text-primary-foreground transition-transform active:scale-97 disabled:opacity-50"
                >
                  <Camera className="h-4 w-4" />
                  {bleState === "receiving" ? "กำลังรับภาพ..." : "ถ่ายภาพ"}
                </button>
                <button
                  type="button"
                  onClick={() => void disconnectBle()}
                  className="h-12 cursor-pointer rounded-full bg-(--pill) px-[18px] text-sm font-semibold text-foreground transition-transform active:scale-97"
                >
                  ตัดเชื่อมต่อ
                </button>
              </div>
            ) : (
              <button
                type="button"
                disabled={bleState === "scanning" || bleState === "connecting"}
                onClick={() => void connectBle()}
                className="flex h-12 w-full cursor-pointer items-center justify-center gap-2 rounded-full bg-primary text-sm font-bold text-primary-foreground transition-transform active:scale-97 disabled:opacity-70"
              >
                {(bleState === "scanning" || bleState === "connecting") && (
                  <Loader2 className="h-4 w-4 animate-spin" />
                )}
                {bleState === "scanning"
                  ? "กำลังค้นหา..."
                  : bleState === "connecting"
                    ? "กำลังเชื่อมต่อ..."
                    : "ค้นหากล้องห้อยคอ"}
              </button>
            )}

            {/* Secondary Wi-Fi Cloud Stream Fallback */}
            <div className="ceramic-card flex items-center justify-between gap-2 rounded-[20px] p-3.5">
              <div className="flex min-w-0 items-center gap-2.5">
                <Wifi className={`h-4 w-4 shrink-0 ${deviceState === "live" ? "text-good" : "text-foreground"}`} />
                <div className="flex min-w-0 flex-wrap items-center gap-1.5">
                  <p className="text-sm font-semibold text-foreground">Wi-Fi Cloud</p>
                  {deviceState === "live" && (
                    <span className="inline-flex items-center gap-1 rounded-full bg-good/15 px-2 py-0.5 text-[10px] font-bold text-good">
                      <span className="h-1.5 w-1.5 animate-pulse rounded-full bg-good" />
                      เชื่อมต่อแล้ว
                    </span>
                  )}
                  {deviceState === "connecting" && (
                    <span className="inline-flex items-center gap-1 rounded-full bg-ok/15 px-2 py-0.5 text-[10px] font-bold text-ok">
                      กำลังเชื่อมต่อ...
                    </span>
                  )}
                </div>
              </div>
              <button
                type="button"
                onClick={() => (deviceState === "off" ? connectLive() : disconnectLive())}
                className="flex h-9 shrink-0 cursor-pointer items-center gap-1 rounded-full bg-(--pill) px-3.5 text-xs font-semibold text-foreground"
              >
                {deviceState !== "off" && <Check className="h-3.5 w-3.5 text-good" />}
                {deviceState === "off" ? "เปิด" : "ปิด"}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Full IG-Style PatientProfileModal (1:1 PatientProfileView) */}
      {selectedPatient && (
        <PatientProfileModal
          link={selectedPatient.link}
          displayName={selectedPatient.name}
          meals={patientMealsById[selectedPatient.link.patient_id] ?? []}
          profileId={profilesById[selectedPatient.link.patient_id]?.plate_profile ?? DEFAULT_PROFILE}
          nickname={patientLabels[selectedPatient.link.patient_id] ?? ""}
          nicknameTag={patientNicknameTag(selectedPatient.link.patient_id)}
          onSaveNickname={(next) => {
            setPatientLabel(selectedPatient.link.patient_id, next);
            notify(next.trim() ? `ตั้งชื่อเล่น #${next.trim()} แล้ว` : "ล้างชื่อเล่นแล้ว");
          }}
          onNotify={notify}
          onClose={() => setSelectedPatient(null)}
        />
      )}
    </div>
  );
}
