"use client";

import React, { Suspense, useState } from "react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { ArrowLeft, CheckCircle2, CloudOff, LogIn, LogOut, Mail, ShieldCheck, UserPlus } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { KinWhyLogo } from "@/components/plate-svg";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

function LoginFormContent() {
  const router = useRouter();
  const searchParams = useSearchParams();
  const { user, isGuest, supabaseConfigured, signOut } = useAuth();

  const [tab, setTab] = useState<"signin" | "signup">("signin");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [fullName, setFullName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(
    searchParams.get("error") ? "ยืนยันตัวตนไม่สำเร็จ กรุณาลองใหม่อีกครั้ง" : null,
  );
  const [notice, setNotice] = useState<string | null>(null);

  async function handleEmailSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setNotice(null);
    const supabase = getSupabaseBrowserClient();
    if (!supabase) {
      setError("ยังไม่ได้ตั้งค่า Supabase ใน .env.local (สามารถกดเข้าสู่ระบบแบบ Guest ได้ทันที)");
      return;
    }
    setBusy(true);
    try {
      if (tab === "signin") {
        const { error: err } = await supabase.auth.signInWithPassword({ email, password });
        if (err) throw err;
        router.push("/");
        router.refresh();
      } else {
        const redirectTo = `${window.location.origin}/auth/callback`;
        const { data, error: err } = await supabase.auth.signUp({
          email,
          password,
          options: {
            emailRedirectTo: redirectTo,
            data: { full_name: fullName.trim() || undefined },
          },
        });
        if (err) throw err;
        if (data.session) {
          router.push("/");
          router.refresh();
        } else {
          setNotice("ส่งลิงก์ยืนยันไปที่อีเมลแล้ว กรุณาตรวจสอบกล่องจดหมายของคุณ");
        }
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "เกิดข้อผิดพลาดในการเข้าสู่ระบบ");
    } finally {
      setBusy(false);
    }
  }

  async function handleGoogleLogin() {
    setError(null);
    const supabase = getSupabaseBrowserClient();
    if (!supabase) {
      setError("ยังไม่ได้ตั้งค่า Supabase ใน .env.local");
      return;
    }
    setBusy(true);
    try {
      const { error: err } = await supabase.auth.signInWithOAuth({
        provider: "google",
        options: { redirectTo: `${window.location.origin}/auth/callback` },
      });
      if (err) throw err;
    } catch (err) {
      setError(err instanceof Error ? err.message : "ไม่สามารถเปิด Google Login ได้");
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto flex min-h-[calc(100dvh-7rem)] max-w-md flex-col justify-center px-4 py-8">
      <div className="mb-6 flex items-center justify-between">
        <Link
          href="/"
          className="inline-flex items-center gap-2 rounded-full border border-border bg-card px-3.5 py-2 text-sm font-medium text-foreground transition-colors hover:bg-secondary"
        >
          <ArrowLeft className="h-4 w-4" />
          <span>กลับหน้าหลัก</span>
        </Link>
        <div className="inline-flex items-center gap-2">
          <KinWhyLogo size={24} />
          <span className="font-head font-bold text-foreground">KinWhy AI</span>
        </div>
      </div>

      <Card>
        <CardHeader>
          <div className="mb-1 flex items-center justify-between gap-2">
            <CardTitle className="text-xl">{user ? "บัญชีของคุณ" : "เข้าสู่ระบบ KinWhy AI"}</CardTitle>
            <Badge variant={user ? "default" : "secondary"}>
              {user ? "ซิงก์คลาวด์แล้ว" : "โหมดผู้เยี่ยมชม"}
            </Badge>
          </div>
          <CardDescription>
            {user
              ? "ข้อมูลสัดส่วนมื้ออาหารของคุณซิงก์เข้ากับบัญชี Supabase แล้ว"
              : "บันทึกงบดุลอาหารข้ามเครื่องและเชื่อมบัญชีผู้ดูแล (ลูกหลาน/แพทย์)"}
          </CardDescription>
        </CardHeader>

        <CardContent className="space-y-5">
          {!supabaseConfigured && (
            <div className="rounded-2xl border border-border bg-secondary p-3.5 text-xs leading-relaxed text-muted-foreground">
              <div className="mb-1 flex items-center gap-1.5 font-semibold text-foreground">
                <CloudOff className="h-4 w-4 text-ok" />
                <span>ยังไม่ได้ใส่ Publishable Key ใน .env.local</span>
              </div>
              เพิ่ม <code className="rounded bg-card px-1 py-0.5">NEXT_PUBLIC_SUPABASE_URL</code> และ{" "}
              <code className="rounded bg-card px-1 py-0.5">NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY</code> (ขึ้นต้น{" "}
              <code className="rounded bg-card px-1 py-0.5">sb_publishable_...</code>) พร้อมรัน{" "}
              <code className="rounded bg-card px-1 py-0.5">web/supabase/schema.sql</code> เพื่อเปิดใช้งานระบบสมาชิกจริง
              — หรือใช้งานแบบ Guest/Offline ด้านล่างได้ทันที
            </div>
          )}

          {user ? (
            <div className="space-y-4">
              <div className="flex items-center gap-3 rounded-2xl border border-border bg-secondary/70 p-4">
                <CheckCircle2 className="h-6 w-6 shrink-0 text-good" />
                <div className="min-w-0">
                  <div className="truncate text-sm font-semibold text-foreground">{user.email}</div>
                  <div className="text-xs text-muted-foreground">ID: {user.id.slice(0, 8)}…</div>
                </div>
              </div>
              <div className="flex gap-2">
                <Button asChild className="flex-1">
                  <Link href="/">ไปหน้างบดุลวันนี้</Link>
                </Button>
                <Button variant="outline" onClick={() => signOut()} className="gap-1.5">
                  <LogOut className="h-4 w-4" />
                  <span>ออกจากระบบ</span>
                </Button>
              </div>
            </div>
          ) : (
            <>
              <div className="grid grid-cols-2 gap-1 rounded-full border border-border bg-secondary p-1">
                <button
                  type="button"
                  onClick={() => {
                    setTab("signin");
                    setError(null);
                  }}
                  className={`flex cursor-pointer items-center justify-center gap-1.5 rounded-full py-2 text-sm font-semibold transition-colors ${
                    tab === "signin" ? "bg-card text-foreground shadow-xs" : "text-muted-foreground"
                  }`}
                >
                  <LogIn className="h-4 w-4" />
                  <span>เข้าสู่ระบบ</span>
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setTab("signup");
                    setError(null);
                  }}
                  className={`flex cursor-pointer items-center justify-center gap-1.5 rounded-full py-2 text-sm font-semibold transition-colors ${
                    tab === "signup" ? "bg-card text-foreground shadow-xs" : "text-muted-foreground"
                  }`}
                >
                  <UserPlus className="h-4 w-4" />
                  <span>สมัครใหม่</span>
                </button>
              </div>

              <form onSubmit={handleEmailSubmit} className="space-y-3.5">
                {tab === "signup" && (
                  <div className="space-y-1.5">
                    <Label htmlFor="full-name">ชื่อแสดงผล</Label>
                    <Input
                      id="full-name"
                      type="text"
                      placeholder="เช่น คุณตาสมชาย หรือ คุณนิดา"
                      value={fullName}
                      onChange={(e) => setFullName(e.target.value)}
                    />
                  </div>
                )}
                <div className="space-y-1.5">
                  <Label htmlFor="email">อีเมล</Label>
                  <Input
                    id="email"
                    type="email"
                    required
                    placeholder="name@example.com"
                    value={email}
                    onChange={(e) => setEmail(e.target.value)}
                  />
                </div>
                <div className="space-y-1.5">
                  <Label htmlFor="password">รหัสผ่าน</Label>
                  <Input
                    id="password"
                    type="password"
                    required
                    minLength={6}
                    placeholder="อย่างน้อย 6 ตัวอักษร"
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                  />
                </div>

                {error && <p className="rounded-xl bg-destructive/10 px-3 py-2 text-xs font-medium text-destructive">{error}</p>}
                {notice && <p className="rounded-xl bg-accent px-3 py-2 text-xs font-medium text-primary">{notice}</p>}

                <Button type="submit" className="w-full" disabled={busy || !supabaseConfigured}>
                  <Mail className="h-4 w-4" />
                  <span>{busy ? "กำลังดำเนินการ…" : tab === "signin" ? "เข้าสู่ระบบด้วยอีเมล" : "สร้างบัญชีด้วยอีเมล"}</span>
                </Button>
              </form>

              <div className="relative flex items-center py-1">
                <div className="grow border-t border-border" />
                <span className="mx-3 text-xs text-muted-foreground">หรือ</span>
                <div className="grow border-t border-border" />
              </div>

              <Button
                type="button"
                variant="outline"
                className="w-full"
                onClick={handleGoogleLogin}
                disabled={busy || !supabaseConfigured}
              >
                <svg className="h-4 w-4" viewBox="0 0 24 24" aria-hidden="true">
                  <path
                    fill="#4285F4"
                    d="M23.745 12.27c0-.7-.06-1.4-.19-2.07H12v4.51h6.6c-.29 1.52-1.14 2.82-2.4 3.68v3.05h3.88c2.27-2.09 3.665-5.17 3.665-9.17Z"
                  />
                  <path
                    fill="#34A853"
                    d="M12 24c3.3 0 6.08-1.09 8.1-2.96l-3.88-3.05c-1.1.74-2.51 1.18-4.22 1.18-3.24 0-5.99-2.19-6.97-5.13H1.03v3.14C3.05 21.19 7.21 24 12 24Z"
                  />
                  <path
                    fill="#FBBC05"
                    d="M5.03 14.04A7.18 7.18 0 0 1 4.65 12c0-.71.13-1.4.38-2.04V6.82H1.03A11.98 11.98 0 0 0 0 12c0 1.94.46 3.77 1.03 5.18l4-3.14Z"
                  />
                  <path
                    fill="#EA4335"
                    d="M12 4.83c1.8 0 3.41.62 4.68 1.83l3.51-3.51C18.07 1.19 15.3 0 12 0 7.21 0 3.05 2.81 1.03 6.82l4 3.14c.98-2.94 3.73-5.13 6.97-5.13Z"
                  />
                </svg>
                <span>เข้าสู่ระบบด้วย Google</span>
              </Button>

              <Button
                type="button"
                variant="secondary"
                className="w-full"
                onClick={() => router.push("/")}
              >
                <span>ทดลองใช้งานแบบไม่ล็อกอิน ({isGuest ? "Guest / Offline Mode" : "Guest"})</span>
              </Button>
            </>
          )}

          <div className="flex items-start gap-2 pt-1 text-[11px] leading-relaxed text-muted-foreground">
            <ShieldCheck className="mt-0.5 h-3.5 w-3.5 shrink-0 text-good" />
            <span>รูปอาหารประมวลผลเพื่อดูสัดส่วนบนจาน ไม่บังคับเก็บรูปลงเซิร์ฟเวอร์ เพื่อความเป็นส่วนตัวของผู้ใช้</span>
          </div>
        </CardContent>
      </Card>
    </div>
  );
}

export default function LoginPage() {
  return (
    <Suspense fallback={<div className="mx-auto max-w-md px-4 py-16 text-center text-sm text-muted-foreground">กำลังเตรียมหน้าเข้าสู่ระบบ…</div>}>
      <LoginFormContent />
    </Suspense>
  );
}
