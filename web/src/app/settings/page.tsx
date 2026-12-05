"use client";

import React, { useEffect, useState } from "react";
import Link from "next/link";
import {
  Check,
  ChevronDown,
  Cloud,
  Copy,
  Cpu,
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

export default function SettingsPage() {
  const { user, signOut } = useAuth();
  const { status, retryModel, deviceState, connectLive, disconnectLive, notify } = useMealCapture();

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
    notify(next === "local" ? "สลับเป็นโหมดในเครื่องเท่านั้น" : "สลับเป็นโหมดอัตโนมัติ");
  }

  async function handleClearLocal() {
    if (!window.confirm("ลบประวัติมื้ออาหารทั้งหมดในเครื่องนี้? กู้คืนไม่ได้")) return;
    await clearLocalMeals();
    setLocalCount(0);
    notify("ลบประวัติในเครื่องแล้ว");
  }

  async function handleCreateInvite() {
    const supabase = getSupabaseBrowserClient();
    if (!user || !supabase) return;
    const created = await createCaregiverInvite(supabase, user.id);
    if (created) {
      setLinks((prev) => [created, ...prev]);
      notify(`สร้างรหัสเชิญ ${created.invite_code} แล้ว`);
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
      notify("เชื่อมต่อบัญชีผู้ดูแลสำเร็จ");
    } else {
      notify("รหัสเชิญไม่ถูกต้องหรือถูกใช้ไปแล้ว");
    }
  }

  async function handleCopyCode(code: string) {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(code);
    }
    setCopiedCode(code);
    notify("คัดลอกรหัสเชิญแล้ว");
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
    <div className="mx-auto max-w-[660px] space-y-5 px-4 py-7">
      <header className="space-y-1">
        <h1 className="font-head text-2xl font-bold">ตั้งค่า</h1>
        <p className="text-sm text-muted-foreground">โปรไฟล์จานสุขภาพ บัญชีผู้ใช้ และครอบครัว</p>
      </header>

      {/* Account Card */}
      <Card>
        <CardContent className="flex items-center justify-between gap-3 p-5">
          {user ? (
            <>
              <div className="flex min-w-0 items-center gap-3">
                <span className="grid h-10 w-10 shrink-0 place-items-center rounded-full bg-primary font-head text-sm font-bold text-white">
                  {(user.email || "U")[0].toUpperCase()}
                </span>
                <div className="min-w-0">
                  <div className="truncate text-sm font-semibold text-foreground">{user.email}</div>
                  <div className="text-xs text-muted-foreground">ซิงก์ข้อมูลข้ามอุปกรณ์เปิดอยู่</div>
                </div>
              </div>
              <Button variant="outline" size="sm" onClick={() => signOut()} className="shrink-0 gap-1.5">
                <LogOut className="h-3.5 w-3.5" />
                <span>ออก</span>
              </Button>
            </>
          ) : (
            <>
              <div>
                <div className="font-head text-sm font-bold">เข้าสู่ระบบเพื่อซิงก์ข้อมูล</div>
                <div className="text-xs text-muted-foreground">เก็บประวัติข้ามเครื่องและเชื่อมบัญชีครอบครัว</div>
              </div>
              <Button asChild size="sm" className="shrink-0 gap-1.5">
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
        <CardHeader className="pb-3">
          <CardTitle>โปรไฟล์จานสุขภาพ ({prof.code})</CardTitle>
          <CardDescription>{prof.label_th}</CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <ProfilePicker value={profileId} onChange={handleProfileChange} />
          <div className="flex items-center gap-4 rounded-2xl border border-border bg-white/60 p-3.5">
            <PlateSvg ratio={prof.target} size={62} target={prof.target} />
            <div className="text-xs leading-relaxed text-muted-foreground">
              ผัก <b className="text-foreground">{prof.target.veg}%</b> · ข้าว-แป้ง{" "}
              <b className="text-foreground">{prof.target.carb}%</b> · โปรตีน{" "}
              <b className="text-foreground">{prof.target.protein}%</b>
              <div>{prof.source_th}</div>
            </div>
          </div>
        </CardContent>
      </Card>

      {/* Caregiver Family Sync */}
      <Card>
        <CardHeader className="pb-3">
          <CardTitle className="flex items-center gap-2">
            <HeartHandshake className="h-4 w-4 text-primary" />
            <span>เชื่อมครอบครัว / ผู้ดูแล</span>
          </CardTitle>
          <CardDescription>แชร์รหัส 6 หลักให้ลูกหลานหรือแพทย์ติดตามสมดุลอาหาร</CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {!user ? (
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-border bg-white/60 p-4">
              <span className="text-xs text-muted-foreground">เข้าสู่ระบบก่อนสร้างรหัสเชิญหรือดูข้อมูลผู้สูงอายุ</span>
              <Button asChild size="sm">
                <Link href="/login">เข้าสู่ระบบ</Link>
              </Button>
            </div>
          ) : (
            <>
              <Button type="button" variant="secondary" onClick={handleCreateInvite} className="gap-1.5">
                <UserPlus className="h-4 w-4" />
                <span>สร้างรหัสเชิญ (6 หลัก)</span>
              </Button>

              <form onSubmit={handleAcceptInvite} className="flex gap-2">
                <Input
                  placeholder="กรอกรหัสเชิญ 6 หลัก"
                  value={inviteInput}
                  onChange={(e) => setInviteInput(e.target.value.toUpperCase())}
                  maxLength={10}
                  className="bg-white/85"
                />
                <Button type="submit" variant="outline">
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
                        className="flex items-center justify-between gap-2 rounded-2xl border border-border bg-white/60 px-3.5 py-2.5 text-sm"
                      >
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <b className="num tracking-wider">{lk.invite_code}</b>
                            <Badge variant={lk.status === "active" ? "default" : "secondary"}>
                              {lk.status === "active" ? "เชื่อมต่อแล้ว" : "รอตอบรับ"}
                            </Badge>
                          </div>
                          <div className="text-xs text-muted-foreground">
                            {isPatient ? "คุณเป็นผู้แชร์ข้อมูล" : "คุณเป็นผู้ดูแล"}
                          </div>
                        </div>
                        <div className="flex items-center gap-1">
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
                <div className="space-y-2 border-t border-border pt-3">
                  <div className="text-xs font-semibold text-muted-foreground">มื้อล่าสุดของผู้ที่ดูแลอยู่</div>
                  <div className="space-y-1.5">
                    {patientMeals.slice(0, 5).map((pm) => (
                      <Link
                        key={pm.id}
                        href={`/meal/${encodeURIComponent(pm.id)}`}
                        className="flex items-center justify-between rounded-xl border border-border bg-white/60 px-3 py-2 text-xs hover:bg-white"
                      >
                        <span className="num">
                          ผัก {Math.round(pm.ratio.veg)}% · แป้ง {Math.round(pm.ratio.carb)}% · โปรตีน {Math.round(pm.ratio.protein)}%
                        </span>
                        <span className="text-muted-foreground">ดูเพิ่มเติม ›</span>
                      </Link>
                    ))}
                  </div>
                </div>
              )}
            </>
          )}
        </CardContent>
      </Card>

      {/* Advanced: Cloud & Wearable Hardware (Collapsible for clean consumer UI) */}
      <details className="ceramic-card group rounded-[24px] p-5">
        <summary className="flex cursor-pointer list-none items-center justify-between gap-2">
          <div className="flex items-center gap-2 font-head text-sm font-bold text-foreground">
            <Cloud className="h-4 w-4 text-primary" />
            <span>ตั้งค่าขั้นสูง · กล้องห้อยคอ & ระบบวิเคราะห์</span>
          </div>
          <div className="flex items-center gap-2">
            {deviceState === "live" && <Badge>Live</Badge>}
            <ChevronDown className="h-4 w-4 text-muted-foreground transition-transform group-open:rotate-180" />
          </div>
        </summary>

        <div className="mt-4 space-y-4">
          <form onSubmit={handleSaveCloud} className="space-y-3">
            <div className="space-y-1.5">
              <Label htmlFor="cloud-url">Cloud API URL</Label>
              <Input
                id="cloud-url"
                type="url"
                placeholder="https://kinwhy-api.up.railway.app"
                value={url}
                onChange={(e) => setUrl(e.target.value)}
                className="bg-white/85"
              />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="cloud-code">Access Code</Label>
              <Input
                id="cloud-code"
                type="password"
                placeholder="ว่างไว้ถ้าไม่ได้ตั้ง"
                value={accessCode}
                onChange={(e) => setAccessCode(e.target.value)}
                className="bg-white/85"
              />
            </div>
            <div className="flex flex-wrap gap-2">
              <Button type="submit" size="sm">
                บันทึกการตั้งค่า
              </Button>
              <Button
                type="button"
                size="sm"
                variant="secondary"
                onClick={() => (deviceState === "off" ? connectLive() : disconnectLive())}
                className="gap-1.5"
              >
                <Radio className="h-3.5 w-3.5" />
                <span>{deviceState === "off" ? "เปิดรับภาพกล้องห้อยคอ (Live)" : "ปิดรับภาพสด"}</span>
              </Button>
            </div>
          </form>

          <div className="divide-y divide-border rounded-2xl border border-border bg-white/60 text-xs">
            <button
              type="button"
              onClick={handleToggleMode}
              className="flex w-full cursor-pointer items-center justify-between px-4 py-3 text-left"
            >
              <span>โหมดประมวลผล</span>
              <span className="font-semibold text-primary">
                {mode === "auto" ? "อัตโนมัติ (Cloud + ในเครื่อง)" : "ในเครื่องเท่านั้น (Offline)"}
              </span>
            </button>
            <div className="flex items-center justify-between px-4 py-3">
              <span className="flex items-center gap-1.5">
                <Cpu className="h-3.5 w-3.5 text-muted-foreground" />
                <span>ระบบวิเคราะห์ในเครื่อง</span>
              </span>
              <span className="num font-medium text-muted-foreground">
                {status.state === "ready" ? (
                  `พร้อมใช้ · ${status.threads} เธรด`
                ) : status.state === "loading" ? (
                  status.total ? `กำลังโหลด ${Math.round((status.loaded / status.total) * 100)}%` : "กำลังเตรียม…"
                ) : (
                  <button type="button" onClick={retryModel} className="cursor-pointer font-semibold text-primary">
                    {status.state === "error" ? "โหลดใหม่" : "เตรียมใช้งานออฟไลน์"}
                  </button>
                )}
              </span>
            </div>
          </div>
        </div>
      </details>

      {/* Local Data Management */}
      <Card>
        <CardContent className="flex items-center justify-between p-4">
          <div>
            <div className="text-sm font-semibold">ข้อมูลในเครื่องนี้</div>
            <div className="num text-xs text-muted-foreground">{localCount} มื้อ</div>
          </div>
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={localCount === 0}
            onClick={handleClearLocal}
            className="text-destructive"
          >
            ลบประวัติทั้งหมด
          </Button>
        </CardContent>
      </Card>
    </div>
  );
}
