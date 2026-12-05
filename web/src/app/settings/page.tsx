"use client";

import React, { useEffect, useState } from "react";
import Link from "next/link";
import {
  Check,
  Cloud,
  Copy,
  Cpu,
  HeartHandshake,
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
  const { user } = useAuth();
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
    notify("บันทึกการตั้งค่า Cloud แล้ว");
  }

  function handleToggleMode() {
    const next = mode === "auto" ? "local" : "auto";
    setMode(next);
    setCloudConfig({ mode: next });
    if (next === "local") retryModel();
    notify(next === "local" ? "สลับเป็นโหมดในเครื่องเท่านั้น" : "สลับเป็นโหมด Cloud + สำรองในเครื่อง");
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
    <div className="mx-auto max-w-[680px] space-y-5 px-4 py-7">
      <header className="space-y-1">
        <h1 className="font-head text-2xl font-bold">ตั้งค่า KinWhy AI</h1>
        <p className="text-sm text-muted-foreground">โปรไฟล์จานสุขภาพ โมเดล AI และโหมดกล้องห้อยคอ</p>
      </header>

      {/* Profile Selector */}
      <Card>
        <CardHeader className="pb-3">
          <CardTitle>โปรไฟล์สัดส่วนจาน ({prof.code})</CardTitle>
          <CardDescription>{prof.label_th}</CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <ProfilePicker value={profileId} onChange={handleProfileChange} />
          <div className="flex items-center gap-4 rounded-2xl border border-border bg-secondary/60 p-3.5">
            <PlateSvg ratio={prof.target} size={64} target={prof.target} />
            <div className="text-xs leading-relaxed text-muted-foreground">
              ผัก <b className="text-foreground">{prof.target.veg}%</b> · ข้าว-แป้ง{" "}
              <b className="text-foreground">{prof.target.carb}%</b> · โปรตีน{" "}
              <b className="text-foreground">{prof.target.protein}%</b>
              <div>{prof.source_th}</div>
            </div>
          </div>
        </CardContent>
      </Card>

      {/* Cloud & Wearable SSE */}
      <Card>
        <CardHeader className="pb-3">
          <div className="flex items-center justify-between gap-2">
            <CardTitle className="flex items-center gap-2">
              <Cloud className="h-4 w-4 text-primary" />
              <span>เชื่อมต่อ Cloud และกล้องห้อยคอ</span>
            </CardTitle>
            <Badge variant={deviceState === "live" ? "default" : "outline"}>
              {deviceState === "live" ? "Live" : deviceState === "connecting" ? "กำลังเชื่อม…" : "ปิด"}
            </Badge>
          </div>
          <CardDescription>
            ใช้ Cloud (SegFormer v7-fp32 + Decision Layer) เมื่อออนไลน์ และสลับใช้โมเดลในเครื่อง 55 MB อัตโนมัติเมื่อออฟไลน์
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <form onSubmit={handleSaveCloud} className="space-y-3">
            <div className="space-y-1.5">
              <Label htmlFor="cloud-url">Cloud API URL</Label>
              <Input
                id="cloud-url"
                type="url"
                placeholder="https://kinwhy-api.up.railway.app"
                value={url}
                onChange={(e) => setUrl(e.target.value)}
              />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="cloud-code">Access Code (ถ้าเซิร์ฟเวอร์ตั้งไว้)</Label>
              <Input
                id="cloud-code"
                type="password"
                placeholder="ว่างไว้ถ้าไม่ได้ตั้ง"
                value={accessCode}
                onChange={(e) => setAccessCode(e.target.value)}
              />
            </div>
            <div className="flex flex-wrap gap-2">
              <Button type="submit">บันทึกการตั้งค่า Cloud</Button>
              <Button
                type="button"
                variant="secondary"
                onClick={() => (deviceState === "off" ? connectLive() : disconnectLive())}
                className="gap-1.5"
              >
                <Radio className="h-4 w-4" />
                <span>{deviceState === "off" ? "เปิดรับภาพกล้องห้อยคอ (Live)" : "ปิดรับภาพสด"}</span>
              </Button>
            </div>
          </form>

          <div className="divide-y divide-border rounded-2xl border border-border bg-secondary/50 text-sm">
            <button
              type="button"
              onClick={handleToggleMode}
              className="flex w-full cursor-pointer items-center justify-between px-4 py-3 text-left"
            >
              <span>โหมดประมวลผล</span>
              <span className="font-semibold text-primary">
                {mode === "auto" ? "Cloud + สำรองในเครื่อง" : "ในเครื่องเท่านั้น (Offline)"}
              </span>
            </button>
            <div className="flex items-center justify-between px-4 py-3">
              <span className="flex items-center gap-1.5">
                <Cpu className="h-4 w-4 text-muted-foreground" />
                <span>โมเดลในเครื่อง (v7_fp16)</span>
              </span>
              <span className="num text-xs font-medium text-muted-foreground">
                {status.state === "ready" ? (
                  `${status.version || "v7"} · ${status.threads} เธรด`
                ) : status.state === "loading" ? (
                  status.total ? `กำลังโหลด ${Math.round((status.loaded / status.total) * 100)}%` : "กำลังเตรียม…"
                ) : status.state === "error" ? (
                  <button type="button" onClick={retryModel} className="cursor-pointer font-semibold text-destructive">
                    โหลดพลาด · แตะลองใหม่
                  </button>
                ) : (
                  <button type="button" onClick={retryModel} className="cursor-pointer font-semibold text-primary">
                    โหลดล่วงหน้าไว้ใช้ Offline
                  </button>
                )}
              </span>
            </div>
          </div>
        </CardContent>
      </Card>

      {/* Caregiver Loop (Supabase) */}
      <Card>
        <CardHeader className="pb-3">
          <CardTitle className="flex items-center gap-2">
            <HeartHandshake className="h-4 w-4 text-primary" />
            <span>เชื่อมผู้ดูแล / แพทย์ (Caregiver Sync)</span>
          </CardTitle>
          <CardDescription>แชร์รหัส 6 หลักให้ลูกหลานหรือนักโภชนาการติดตามงบดุลอาหารแบบเรียลไทม์</CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {!user ? (
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-border bg-secondary/60 p-4">
              <span className="text-sm text-muted-foreground">เข้าสู่ระบบเพื่อสร้างรหัสเชิญหรือติดตามผู้สูงอายุ</span>
              <Button asChild size="sm">
                <Link href="/login">เข้าสู่ระบบ</Link>
              </Button>
            </div>
          ) : (
            <>
              <div className="flex flex-wrap gap-2">
                <Button type="button" variant="secondary" onClick={handleCreateInvite} className="gap-1.5">
                  <UserPlus className="h-4 w-4" />
                  <span>สร้างรหัสเชิญผู้ดูแล (6 หลัก)</span>
                </Button>
              </div>

              <form onSubmit={handleAcceptInvite} className="flex gap-2">
                <Input
                  placeholder="กรอกรหัสเชิญ 6 หลักของผู้สูงอายุ"
                  value={inviteInput}
                  onChange={(e) => setInviteInput(e.target.value.toUpperCase())}
                  maxLength={10}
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
                        className="flex items-center justify-between gap-2 rounded-2xl border border-border px-3.5 py-2.5 text-sm"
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
                            className="cursor-pointer rounded-full p-2 text-muted-foreground hover:bg-secondary hover:text-foreground"
                          >
                            {copiedCode === lk.invite_code ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
                          </button>
                          {isPatient && (
                            <button
                              type="button"
                              onClick={() => handleRevoke(lk.id)}
                              aria-label="ยกเลิก"
                              className="cursor-pointer rounded-full p-2 text-muted-foreground hover:bg-secondary hover:text-destructive"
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
                        className="flex items-center justify-between rounded-xl border border-border px-3 py-2 text-xs hover:bg-secondary/60"
                      >
                        <span className="num">
                          ผัก {Math.round(pm.ratio.veg)}% · แป้ง {Math.round(pm.ratio.carb)}% · โปรตีน {Math.round(pm.ratio.protein)}%
                        </span>
                        <span className="text-muted-foreground">ดูรายละเอียด ›</span>
                      </Link>
                    ))}
                  </div>
                </div>
              )}
            </>
          )}
        </CardContent>
      </Card>

      {/* Local Data Management */}
      <Card>
        <CardContent className="flex items-center justify-between p-4">
          <div>
            <div className="text-sm font-semibold">ข้อมูลที่บันทึกในเครื่องนี้</div>
            <div className="num text-xs text-muted-foreground">{localCount} มื้อ (IndexedDB)</div>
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
