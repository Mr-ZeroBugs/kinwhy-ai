"use client";

import React, { useEffect, useState } from "react";
import Link from "next/link";
import {
  Check,
  ChevronDown,
  Cloud,
  Copy,
  Cpu,
  FlaskConical,
  HeartHandshake,
  LogIn,
  LogOut,
  Radio,
  Trash2,
  UserPlus,
} from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { PlateSvg } from "@/components/plate-svg";
import { ProfilePicker } from "@/components/profile-picker";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { DEFAULT_PROFILE, getProfile, type ProfileId } from "@/lib/plate";
import { cloudConfig, setCloudConfig } from "@/lib/segment";
import {
  acceptCaregiverInvite,
  clearLocalMeals,
  createCaregiverInvite,
  getPref,
  listCaregiverLinks,
  listCloudMeals,
  listLocalMeals,
  onLocalMealsChange,
  revokeCaregiverLink,
  setPref,
  type CaregiverLink,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const TEST_SAMPLES = [
  { key: "khaopad_goong_real", name: "ข้าวผัดกุ้ง" },
  { key: "kaomangai_real", name: "ข้าวมันไก่" },
  { key: "padthai_real", name: "ผัดไทย" },
  { key: "kaprao_real", name: "กะเพราหมูสับ" },
];

export default function SettingsPage() {
  const { user, signOut } = useAuth();
  const { status, retryModel, deviceState, connectLive, disconnectLive, captureBlob, notify } = useMealCapture();

  const [profileId, setProfileId] = useState<ProfileId>(DEFAULT_PROFILE);
  const [url, setUrl] = useState("");
  const [accessCode, setAccessCode] = useState("");
  const [mode, setMode] = useState<"auto" | "local">("auto");
  const [localCount, setLocalCount] = useState(0);

  const [links, setLinks] = useState<CaregiverLink[]>([]);
  const [patientMeals, setPatientMeals] = useState<StoredMeal[]>([]);
  const [inviteInput, setInviteInput] = useState("");
  const [copiedCode, setCopiedCode] = useState<string | null>(null);

  useEffect(() => {
    setProfileId(getPref<ProfileId>("plateProfile", DEFAULT_PROFILE));
    const cfg = cloudConfig();
    setUrl(cfg.url);
    setAccessCode(cfg.accessCode);
    setMode(cfg.mode);

    const refreshCount = () => {
      listLocalMeals().then((ms) => setLocalCount(ms.length)).catch(() => {});
    };
    refreshCount();
    const unsub = onLocalMealsChange(refreshCount);
    return () => {
      unsub();
    };
  }, []);

  useEffect(() => {
    const supabase = getSupabaseBrowserClient();
    if (!user || !supabase) {
      setLinks([]);
      setPatientMeals([]);
      return;
    }
    listCaregiverLinks(supabase, user.id)
      .then(async (rows) => {
        setLinks(rows);
        const activeAsCaregiver = rows.filter((l) => l.caregiver_id === user.id && l.status === "active");
        if (!activeAsCaregiver.length) {
          setPatientMeals([]);
          return;
        }
        const lists = await Promise.all(activeAsCaregiver.map((l) => listCloudMeals(supabase, l.patient_id)));
        setPatientMeals(lists.flat().sort((a, b) => b.createdAt - a.createdAt).slice(0, 10));
      })
      .catch(() => {});
  }, [user]);

  const prof = getProfile(profileId);

  function handleProfileChange(next: ProfileId) {
    setProfileId(next);
    setPref("plateProfile", next);
    notify(`เปลี่ยนโปรไฟล์เป็น ${getProfile(next).code}`);
  }

  function handleSaveCloud(e: React.FormEvent) {
    e.preventDefault();
    setCloudConfig({ url, accessCode });
    if (deviceState !== "off") connectLive();
    notify("บันทึกการตั้งค่าแล้ว");
  }

  function handleToggleMode() {
    const next = mode === "auto" ? "local" : "auto";
    setMode(next);
    setCloudConfig({ mode: next });
    if (next === "local") retryModel();
    notify(next === "local" ? "ใช้โหมดในเครื่องเท่านั้น" : "ใช้โหมดอัตโนมัติ");
  }

  async function handleClearLocal() {
    if (!window.confirm("ลบประวัติทั้งหมดในเครื่องนี้?")) return;
    await clearLocalMeals();
    setLocalCount(0);
    notify("ลบประวัติแล้ว");
  }

  async function handleRunSample(key: string) {
    const res = await fetch(`/samples/${key}.jpg`);
    const blob = await res.blob();
    await captureBlob(blob);
  }

  async function handleCreateInvite() {
    const supabase = getSupabaseBrowserClient();
    if (!user || !supabase) return;
    const created = await createCaregiverInvite(supabase, user.id);
    if (created) {
      setLinks((prev) => [created, ...prev]);
      notify(`สร้างรหัส ${created.invite_code} แล้ว`);
    }
  }

  async function handleAcceptInvite(e: React.FormEvent) {
    e.preventDefault();
    const supabase = getSupabaseBrowserClient();
    if (!user || !supabase) return;
    const ok = await acceptCaregiverInvite(supabase, inviteInput);
    if (ok) {
      setInviteInput("");
      const updated = await listCaregiverLinks(supabase, user.id);
      setLinks(updated);
      notify("เชื่อมต่อผู้ดูแลสำเร็จ");
    } else {
      notify("รหัสเชิญไม่ถูกต้องหรือถูกใช้แล้ว");
    }
  }

  async function handleCopyCode(code: string) {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(code);
    }
    setCopiedCode(code);
    notify("คัดลอกรหัสแล้ว");
    setTimeout(() => setCopiedCode(null), 1800);
  }

  async function handleRevoke(linkId: string) {
    const supabase = getSupabaseBrowserClient();
    if (!supabase) return;
    await revokeCaregiverLink(supabase, linkId);
    setLinks((prev) => prev.filter((l) => l.id !== linkId));
    notify("ยกเลิกการเชื่อมต่อแล้ว");
  }

  return (
    <div className="mx-auto w-full max-w-[480px] space-y-4 px-4 py-6">
      <header className="space-y-0.5">
        <h1 className="font-head text-2xl font-bold">ตั้งค่า</h1>
        <p className="text-xs text-muted-foreground">โปรไฟล์จาน บัญชี และครอบครัว</p>
      </header>

      {/* Account Card */}
      <Card>
        <CardContent className="flex items-center justify-between gap-3 p-4">
          {user ? (
            <>
              <div className="flex min-w-0 items-center gap-3">
                <span className="grid h-10 w-10 shrink-0 place-items-center rounded-full bg-primary font-head text-sm font-bold text-white">
                  {(user.email || "U")[0].toUpperCase()}
                </span>
                <div className="min-w-0">
                  <div className="truncate text-sm font-semibold text-foreground">{user.email}</div>
                  <div className="text-xs text-muted-foreground">ซิงก์ข้อมูลเปิดอยู่</div>
                </div>
              </div>
              <Button variant="outline" size="sm" onClick={() => signOut()} className="h-9 shrink-0 gap-1 px-3">
                <LogOut className="h-3.5 w-3.5" />
                <span>ออก</span>
              </Button>
            </>
          ) : (
            <>
              <div className="min-w-0">
                <div className="font-head text-sm font-bold">บัญชีผู้ใช้</div>
                <div className="truncate text-xs text-muted-foreground">ล็อกอินเพื่อซิงก์ข้ามเครื่อง</div>
              </div>
              <Button asChild size="sm" className="h-9 shrink-0 gap-1.5 px-3.5">
                <Link href="/login">
                  <LogIn className="h-3.5 w-3.5" />
                  <span>เข้าสู่ระบบ</span>
                </Link>
              </Button>
            </>
          )}
        </CardContent>
      </Card>

      {/* Profile Selector */}
      <Card>
        <CardHeader className="p-4 pb-2.5">
          <CardTitle className="text-base">โปรไฟล์จาน ({prof.code})</CardTitle>
          <CardDescription>{prof.label_th}</CardDescription>
        </CardHeader>
        <CardContent className="space-y-3 p-4 pt-0">
          <ProfilePicker value={profileId} onChange={handleProfileChange} />
          <div className="flex items-center gap-3.5 rounded-2xl border border-border bg-white/60 p-3">
            <PlateSvg ratio={prof.target} size={52} target={prof.target} />
            <div className="min-w-0 flex-1 space-y-0.5 text-xs text-muted-foreground">
              <div className="flex flex-wrap gap-x-2.5 gap-y-0.5">
                <span>ผัก <b className="text-foreground">{prof.target.veg}%</b></span>
                <span>แป้ง <b className="text-foreground">{prof.target.carb}%</b></span>
                <span>โปรตีน <b className="text-foreground">{prof.target.protein}%</b></span>
              </div>
              <div className="truncate text-[11px]">{prof.source_th}</div>
            </div>
          </div>
        </CardContent>
      </Card>

      {/* Caregiver Family Sync */}
      <Card>
        <CardHeader className="p-4 pb-2.5">
          <CardTitle className="flex items-center gap-2 text-base">
            <HeartHandshake className="h-4 w-4 shrink-0 text-primary" />
            <span>เชื่อมครอบครัว / ผู้ดูแล</span>
          </CardTitle>
          <CardDescription>แชร์รหัส 6 หลักให้ลูกหลานหรือแพทย์</CardDescription>
        </CardHeader>
        <CardContent className="space-y-3 p-4 pt-0">
          {!user ? (
            <div className="flex items-center justify-between gap-2 rounded-2xl border border-border bg-white/60 p-3.5">
              <span className="text-xs text-muted-foreground">ล็อกอินก่อนใช้งานโหมดครอบครัว</span>
              <Button asChild size="sm" className="h-8 shrink-0 px-3">
                <Link href="/login">เข้าสู่ระบบ</Link>
              </Button>
            </div>
          ) : (
            <>
              <Button type="button" variant="secondary" size="sm" onClick={handleCreateInvite} className="w-full gap-1.5">
                <UserPlus className="h-4 w-4" />
                <span>สร้างรหัสเชิญ 6 หลัก</span>
              </Button>

              <form onSubmit={handleAcceptInvite} className="flex gap-2">
                <Input
                  placeholder="กรอกรหัส 6 หลัก"
                  value={inviteInput}
                  onChange={(e) => setInviteInput(e.target.value.toUpperCase())}
                  maxLength={10}
                  className="h-10 min-w-0 bg-white/85 text-sm"
                />
                <Button type="submit" variant="outline" size="sm" className="h-10 shrink-0 px-4">
                  เข้าร่วม
                </Button>
              </form>

              {links.length > 0 && (
                <div className="space-y-2">
                  {links.map((lk) => {
                    const isPatient = lk.patient_id === user.id;
                    return (
                      <div
                        key={lk.id}
                        className="flex items-center justify-between gap-2 rounded-2xl border border-border bg-white/60 px-3 py-2 text-xs"
                      >
                        <div className="min-w-0">
                          <div className="flex items-center gap-1.5">
                            <b className="num text-sm tracking-wider">{lk.invite_code}</b>
                            <Badge variant={lk.status === "active" ? "default" : "secondary"} className="text-[10px]">
                              {lk.status === "active" ? "เชื่อมแล้ว" : "รอตอบรับ"}
                            </Badge>
                          </div>
                          <div className="text-[11px] text-muted-foreground">
                            {isPatient ? "คุณแชร์ข้อมูล" : "คุณเป็นผู้ดูแล"}
                          </div>
                        </div>
                        <div className="flex shrink-0 items-center gap-1">
                          <button
                            type="button"
                            onClick={() => handleCopyCode(lk.invite_code)}
                            aria-label="คัดลอกรหัส"
                            className="cursor-pointer rounded-full p-2 text-muted-foreground hover:bg-white hover:text-foreground"
                          >
                            {copiedCode === lk.invite_code ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
                          </button>
                          {isPatient && (
                            <button
                              type="button"
                              onClick={() => handleRevoke(lk.id)}
                              aria-label="ยกเลิก"
                              className="cursor-pointer rounded-full p-2 text-muted-foreground hover:bg-white hover:text-destructive"
                            >
                              <Trash2 className="h-4 w-4" />
                            </button>
                          )}
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}

              {patientMeals.length > 0 && (
                <div className="space-y-1.5 border-t border-border pt-2.5">
                  <div className="text-xs font-semibold text-muted-foreground">มื้อล่าสุดของผู้ที่ดูแล</div>
                  {patientMeals.slice(0, 5).map((pm) => (
                    <Link
                      key={pm.id}
                      href={`/meal/${encodeURIComponent(pm.id)}`}
                      className="flex items-center justify-between rounded-xl border border-border bg-white/60 px-3 py-2 text-xs hover:bg-white"
                    >
                      <span className="num truncate">
                        ผัก {Math.round(pm.ratio.veg)}% · แป้ง {Math.round(pm.ratio.carb)}% · โปรตีน {Math.round(pm.ratio.protein)}%
                      </span>
                      <span className="shrink-0 text-muted-foreground">ดู ›</span>
                    </Link>
                  ))}
                </div>
              )}
            </>
          )}
        </CardContent>
      </Card>

      {/* Advanced: Cloud & Wearable Hardware */}
      <details className="ceramic-card group rounded-[24px] p-4">
        <summary className="flex cursor-pointer list-none items-center justify-between gap-2">
          <div className="flex min-w-0 items-center gap-2 font-head text-sm font-bold text-foreground">
            <Cloud className="h-4 w-4 shrink-0 text-primary" />
            <span className="truncate">กล้องห้อยคอ & ระบบขั้นสูง</span>
          </div>
          <div className="flex shrink-0 items-center gap-2">
            {deviceState === "live" && <Badge>Live</Badge>}
            <ChevronDown className="h-4 w-4 text-muted-foreground transition-transform group-open:rotate-180" />
          </div>
        </summary>

        <div className="mt-4 space-y-3.5">
          <form onSubmit={handleSaveCloud} className="space-y-2.5">
            <div className="space-y-1">
              <Label htmlFor="cloud-url" className="text-xs">Cloud API URL</Label>
              <Input
                id="cloud-url"
                type="url"
                placeholder="https://kinwhy-api.up.railway.app"
                value={url}
                onChange={(e) => setUrl(e.target.value)}
                className="h-10 bg-white/85 text-sm"
              />
            </div>
            <div className="space-y-1">
              <Label htmlFor="cloud-code" className="text-xs">Access Code</Label>
              <Input
                id="cloud-code"
                type="password"
                placeholder="ว่างไว้ถ้าไม่ได้ตั้ง"
                value={accessCode}
                onChange={(e) => setAccessCode(e.target.value)}
                className="h-10 bg-white/85 text-sm"
              />
            </div>
            <div className="flex flex-wrap gap-2">
              <Button type="submit" size="sm" className="h-9">
                บันทึก
              </Button>
              <Button
                type="button"
                size="sm"
                variant="secondary"
                onClick={() => (deviceState === "off" ? connectLive() : disconnectLive())}
                className="h-9 gap-1.5"
              >
                <Radio className="h-3.5 w-3.5" />
                <span>{deviceState === "off" ? "เปิดรับภาพสด" : "ปิดรับภาพสด"}</span>
              </Button>
            </div>
          </form>

          <div className="divide-y divide-border rounded-2xl border border-border bg-white/60 text-xs">
            <button
              type="button"
              onClick={handleToggleMode}
              className="flex w-full cursor-pointer items-center justify-between gap-2 px-3.5 py-2.5 text-left"
            >
              <span>โหมดประมวลผล</span>
              <span className="shrink-0 font-semibold text-primary">
                {mode === "auto" ? "อัตโนมัติ" : "ในเครื่องเท่านั้น"}
              </span>
            </button>
            <div className="flex items-center justify-between gap-2 px-3.5 py-2.5">
              <span className="flex items-center gap-1.5">
                <Cpu className="h-3.5 w-3.5 shrink-0 text-muted-foreground" />
                <span>โมเดลออฟไลน์</span>
              </span>
              <span className="num shrink-0 font-medium text-muted-foreground">
                {status.state === "ready" ? (
                  `พร้อมใช้ · ${status.threads} เธรด`
                ) : status.state === "loading" ? (
                  `${status.total ? Math.round((status.loaded / status.total) * 100) : 0}%`
                ) : (
                  <button type="button" onClick={retryModel} className="cursor-pointer font-semibold text-primary">
                    {status.state === "error" ? "ลองใหม่" : "เตรียมใช้งาน"}
                  </button>
                )}
              </span>
            </div>
          </div>
        </div>
      </details>

      {/* Quiet Test Mode (Sample Photos tucked away from Today Overview) */}
      <details className="ceramic-card group rounded-[24px] p-4">
        <summary className="flex cursor-pointer list-none items-center justify-between gap-2">
          <div className="flex min-w-0 items-center gap-2 font-head text-sm font-bold text-foreground">
            <FlaskConical className="h-4 w-4 shrink-0 text-muted-foreground" />
            <span className="truncate">โหมดทดลอง · ใช้ภาพตัวอย่าง</span>
          </div>
          <ChevronDown className="h-4 w-4 shrink-0 text-muted-foreground transition-transform group-open:rotate-180" />
        </summary>
        <div className="mt-3 grid grid-cols-2 gap-2">
          {TEST_SAMPLES.map((s) => (
            <button
              key={s.key}
              type="button"
              onClick={() => handleRunSample(s.key)}
              className="flex cursor-pointer items-center gap-2 rounded-2xl border border-border bg-white/70 p-2 text-left text-xs font-medium hover:bg-white"
            >
              <img src={`/samples/${s.key}.jpg`} alt={s.name} className="h-9 w-9 shrink-0 rounded-xl object-cover" />
              <span className="truncate">{s.name}</span>
            </button>
          ))}
        </div>
      </details>

      {/* Local Data Management */}
      <Card>
        <CardContent className="flex items-center justify-between gap-2 p-4">
          <div className="min-w-0">
            <div className="text-sm font-semibold">ข้อมูลในเครื่อง</div>
            <div className="num text-xs text-muted-foreground">{localCount} มื้อ</div>
          </div>
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={localCount === 0}
            onClick={handleClearLocal}
            className="h-9 shrink-0 text-destructive"
          >
            ลบทั้งหมด
          </Button>
        </CardContent>
      </Card>
    </div>
  );
}
