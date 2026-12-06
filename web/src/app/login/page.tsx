"use client";

import React, { Suspense, useState } from "react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { ArrowLeft, CheckCircle2, LogIn, LogOut, Mail, ShieldCheck, UserPlus } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { KinWhyLogo } from "@/components/plate-svg";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

function LoginFormContent() {
  const router = useRouter();
  const searchParams = useSearchParams();
  const { user, supabaseConfigured, signOut } = useAuth();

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
      setError("ระบบล็อกอินยังไม่พร้อมใช้งาน สามารถใช้งานต่อแบบไม่ล็อกอินได้ทันที");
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
      setError("ยังไม่ได้ตั้งค่าการเข้าสู่ระบบด้วย Google");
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
    <div className="mx-auto flex min-h-dvh max-w-md flex-col justify-center px-4 py-8">
      <div className="mb-6 flex items-center justify-between">
        <Link
          href="/"
          className="glass-chip inline-flex items-center gap-2 rounded-full px-3.5 py-2 text-sm font-medium text-foreground transition-colors hover:bg-white"
        >
          <ArrowLeft className="h-4 w-4" />
          <span>กลับหน้าหลัก</span>
        </Link>
        <div className="glass-chip inline-flex items-center gap-2 rounded-full px-3.5 py-2">
          <KinWhyLogo size={22} />
          <span className="font-head text-sm font-bold text-foreground">KinWhy AI</span>
        </div>
      </div>

      <div className="glass-panel space-y-5 rounded-[30px] p-6">
        <div className="space-y-1">
          <h1 className="font-head text-2xl font-bold tracking-tight">
            {user ? "บัญชีของคุณ" : "เข้าสู่ระบบ KinWhy AI"}
          </h1>
          <p className="text-sm text-muted-foreground">
            {user
              ? "บันทึกงบดุลอาหารและเชื่อมต่อครอบครัวอัตโนมัติ"
              : "บันทึกผลสมดุลอาหารข้ามเครื่อง และแชร์ให้ครอบครัวหรือแพทย์"}
          </p>
        </div>

        {!supabaseConfigured && (
          <div className="rounded-2xl border border-border bg-white/60 p-3 text-xs leading-relaxed text-muted-foreground">
            ยังไม่ได้ตั้งค่าคีย์ Supabase บนเซิร์ฟเวอร์ — สามารถกดใช้งานต่อด้านล่างได้ทันที
          </div>
        )}

        {user ? (
          <div className="space-y-4">
            <div className="flex items-center gap-3 rounded-2xl border border-border bg-white/75 p-4">
              <CheckCircle2 className="h-6 w-6 shrink-0 text-good" />
              <div className="min-w-0">
                <div className="truncate text-sm font-semibold text-foreground">{user.email}</div>
                <div className="text-xs text-muted-foreground">ซิงก์ข้อมูลเรียบร้อย</div>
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
            <Button
              type="button"
              variant="outline"
              className="w-full bg-white"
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

            <div className="relative flex items-center">
              <div className="grow border-t border-border" />
              <span className="mx-3 text-xs text-muted-foreground">หรือใช้อีเมล</span>
              <div className="grow border-t border-border" />
            </div>

            <div className="grid grid-cols-2 gap-1 rounded-full bg-black/[0.04] p-1">
              <button
                type="button"
                onClick={() => {
                  setTab("signin");
                  setError(null);
                }}
                className={`flex cursor-pointer items-center justify-center gap-1.5 rounded-full py-2 text-xs font-semibold transition-all ${
                  tab === "signin" ? "bg-white text-foreground shadow-xs" : "text-muted-foreground"
                }`}
              >
                <LogIn className="h-3.5 w-3.5" />
                <span>เข้าสู่ระบบ</span>
              </button>
              <button
                type="button"
                onClick={() => {
                  setTab("signup");
                  setError(null);
                }}
                className={`flex cursor-pointer items-center justify-center gap-1.5 rounded-full py-2 text-xs font-semibold transition-all ${
                  tab === "signup" ? "bg-white text-foreground shadow-xs" : "text-muted-foreground"
                }`}
              >
                <UserPlus className="h-3.5 w-3.5" />
                <span>สมัครใหม่</span>
              </button>
            </div>

            <form onSubmit={handleEmailSubmit} className="space-y-3">
              {tab === "signup" && (
                <div className="space-y-1">
                  <Label htmlFor="full-name">ชื่อแสดงผล</Label>
                  <Input
                    id="full-name"
                    type="text"
                    placeholder="เช่น คุณสมชาย"
                    value={fullName}
                    onChange={(e) => setFullName(e.target.value)}
                    className="bg-white/85"
                  />
                </div>
              )}
              <div className="space-y-1">
                <Label htmlFor="email">อีเมล</Label>
                <Input
                  id="email"
                  type="email"
                  required
                  placeholder="name@example.com"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  className="bg-white/85"
                />
              </div>
              <div className="space-y-1">
                <Label htmlFor="password">รหัสผ่าน</Label>
                <Input
                  id="password"
                  type="password"
                  required
                  minLength={6}
                  placeholder="อย่างน้อย 6 ตัวอักษร"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  className="bg-white/85"
                />
              </div>

              {error && <p className="rounded-xl bg-destructive/10 px-3 py-2 text-xs font-medium text-destructive">{error}</p>}
              {notice && <p className="rounded-xl bg-accent px-3 py-2 text-xs font-medium text-primary">{notice}</p>}

              <Button type="submit" className="w-full" disabled={busy || !supabaseConfigured}>
                <Mail className="h-4 w-4" />
                <span>{busy ? "กำลังดำเนินการ…" : tab === "signin" ? "เข้าสู่ระบบ" : "สร้างบัญชี"}</span>
              </Button>
            </form>

            <Button type="button" variant="ghost" className="w-full text-muted-foreground" onClick={() => router.push("/")}>
              ใช้งานต่อโดยไม่ล็อกอิน
            </Button>
          </>
        )}

        <div className="flex items-start gap-2 pt-1 text-[11px] leading-relaxed text-muted-foreground">
          <ShieldCheck className="mt-0.5 h-3.5 w-3.5 shrink-0 text-good" />
          <span>รูปอาหารเก็บแบบส่วนตัวเฉพาะบัญชีของคุณ (ล็อกสิทธิ์ RLS) และลบได้ทุกเมื่อ</span>
        </div>
      </div>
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
