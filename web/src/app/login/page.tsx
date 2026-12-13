"use client";

import React, { useEffect, useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { Browser } from "@capacitor/browser";
import { Capacitor, type PluginListenerHandle } from "@capacitor/core";
import {
  AlertCircle,
  AlertTriangle,
  CheckCircle2,
  ChevronRight,
  Eye,
  EyeOff,
  Loader2,
  Lock,
  LogOut,
  Mail,
  Pencil,
  Plus,
  User as UserIcon,
  X,
} from "lucide-react";
import { useAuth, type SavedAccount } from "@/components/auth-provider";
import { useLanguage } from "@/components/language-provider";
import { useMealCapture } from "@/components/meal-capture-context";
import { getProfile } from "@/lib/plate";
import { fetchProfilesByIds, getPref, setPref, updateMyProfile } from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

function GoogleGMark() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" aria-hidden="true" className="shrink-0">
      <path
        fill="#4285F4"
        d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92a5.06 5.06 0 0 1-2.2 3.32v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.1z"
      />
      <path
        fill="#34A853"
        d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
      />
      <path
        fill="#FBBC05"
        d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
      />
      <path
        fill="#EA4335"
        d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
      />
    </svg>
  );
}

export default function LoginPage() {
  const router = useRouter();
  const {
    user,
    supabaseConfigured,
    savedAccounts,
    switchToAccount,
    signOutAndFallback,
    updateSavedAccountName,
  } = useAuth();
  const { notify } = useMealCapture();
  const { locale, setLocale, t } = useLanguage();
  const tRef = useRef(t);
  useEffect(() => {
    tRef.current = t;
  }, [t]);
  const { profileId, followedPatients, profilesById, reload } = useKinWhyData();

  const [isSignUp, setIsSignUp] = useState(false);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [isLoading, setIsLoading] = useState(false);
  const [isGoogleLoading, setIsGoogleLoading] = useState(false);
  const [nativePostAuthPending, setNativePostAuthPending] = useState(false);
  const [showAddAccountForm, setShowAddAccountForm] = useState(false);
  const [switchingUserId, setSwitchingUserId] = useState<string | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [infoMsg, setInfoMsg] = useState<string | null>(null);

  const [showEditNameModal, setShowEditNameModal] = useState(false);
  const [nameDraft, setNameDraft] = useState("");
  const [isSavingName, setIsSavingName] = useState(false);

  const [showNameOnboarding, setShowNameOnboarding] = useState(false);
  const [onboardingName, setOnboardingName] = useState("");
  const [isSavingOnboarding, setIsSavingOnboarding] = useState(false);

  const onboardingInputRef = useRef<HTMLInputElement | null>(null);
  const handledPostAuthRef = useRef(false);

  const dismissPage = () => {
    if (typeof window !== "undefined" && window.history.length > 1) {
      router.back();
    } else {
      router.push("/");
    }
  };

  // Sync active profile display_name into savedAccounts cache
  useEffect(() => {
    if (!user) return;
    const profileName = profilesById[user.id]?.display_name?.trim();
    if (profileName) {
      updateSavedAccountName(user.id, profileName);
    }
  }, [profilesById, updateSavedAccountName, user]);

  // Listen for deterministic native OAuth completion from CapacitorBridge
  useEffect(() => {
    if (typeof window === "undefined") return;
    const onOAuthResult = (ev: Event) => {
      const detail = (ev as CustomEvent<{ ok?: boolean }>).detail;
      setIsGoogleLoading(false);
      if (detail?.ok) {
        setNativePostAuthPending(true);
      } else {
        setErrorMsg(tRef.current("เข้าสู่ระบบด้วย Google ไม่สำเร็จ กรุณาลองใหม่อีกครั้ง", "Google sign-in failed. Please try again."));
      }
    };
    window.addEventListener("kinwhy:oauth-result", onOAuthResult);
    return () => window.removeEventListener("kinwhy:oauth-result", onOAuthResult);
  }, []);

  // Handle query params (`error=auth_callback_failed`, `postAuth=1` from Google OAuth)
  useEffect(() => {
    if (typeof window === "undefined") return;
    const search = new URLSearchParams(window.location.search);
    const err = search.get("error");
    if (err === "auth_callback_failed") {
      setErrorMsg(tRef.current("เข้าสู่ระบบด้วย Google ไม่สำเร็จ กรุณาลองใหม่อีกครั้ง", "Google sign-in failed. Please try again."));
    }

    const postAuth = nativePostAuthPending || search.get("postAuth") === "1";
    if (postAuth && user && !handledPostAuthRef.current) {
      handledPostAuthRef.current = true;
      const checkOnboarding = async () => {
        const supabase = getSupabaseBrowserClient();
        if (!supabase) {
          router.replace("/");
          return;
        }
        const profs = await fetchProfilesByIds(supabase, [user.id]).catch(() => ({} as Record<string, { display_name?: string }>));
        const hasName = Boolean(profs[user.id]?.display_name?.trim());
        const alreadyOnboarded = getPref<boolean>(`onboardedName:${user.id}`, false);
        if (!hasName && !alreadyOnboarded) {
          setOnboardingName("");
          setShowNameOnboarding(true);
        } else {
          await reload();
          notify(tRef.current("เข้าสู่ระบบด้วย Google แล้ว", "Signed in with Google"));
          router.replace("/");
        }
      };
      void checkOnboarding();
    }
  }, [nativePostAuthPending, notify, reload, router, user]);

  // Auto-focus onboarding name field when shown
  useEffect(() => {
    if (!showNameOnboarding) return;
    const timer = window.setTimeout(() => {
      onboardingInputRef.current?.focus();
    }, 250);
    return () => window.clearTimeout(timer);
  }, [showNameOnboarding]);

  const accounts: SavedAccount[] = useMemo(() => {
    if (!user) return savedAccounts;
    if (savedAccounts.length > 0) return savedAccounts;
    const meta = user.user_metadata as Record<string, unknown> | undefined;
    const fallbackName =
      profilesById[user.id]?.display_name?.trim() ||
      (typeof meta?.full_name === "string" && meta.full_name.trim()) ||
      user.email?.split("@")[0] ||
      "KinWhy";
    return [
      {
        userId: user.id,
        email: user.email || "",
        displayName: fallbackName,
        accessToken: "",
        refreshToken: "",
      },
    ];
  }, [profilesById, savedAccounts, user]);

  const checkNeedsOnboarding = async (userId: string): Promise<boolean> => {
    if (getPref<boolean>(`onboardedName:${userId}`, false)) return false;
    const supabase = getSupabaseBrowserClient();
    if (!supabase) return false;
    const profs = await fetchProfilesByIds(supabase, [userId]).catch(() => ({} as Record<string, { display_name?: string }>));
    return !profs[userId]?.display_name?.trim();
  };

  const saveOnboardingName = async (rawName: string) => {
    if (!user || isSavingOnboarding) return;
    const trimmed = rawName.trim();
    setIsSavingOnboarding(true);
    try {
      const supabase = getSupabaseBrowserClient();
      if (trimmed && supabase) {
        const ok = await updateMyProfile(supabase, user.id, { display_name: trimmed });
        if (ok) {
          updateSavedAccountName(user.id, trimmed);
          notify(t("ตั้งชื่อเรียบร้อยแล้ว", "Name saved"));
        }
      }
      setPref(`onboardedName:${user.id}`, true);
      await reload();
      setShowNameOnboarding(false);
      router.replace("/");
    } finally {
      setIsSavingOnboarding(false);
    }
  };

  const performAccountSwitch = async (account: SavedAccount) => {
    setSwitchingUserId(account.userId);
    setErrorMsg(null);
    setInfoMsg(null);
    const ok = await switchToAccount(account);
    setSwitchingUserId(null);
    if (ok) {
      await reload();
      notify(t("สลับบัญชีแล้ว", "Switched account"));
      dismissPage();
    } else {
      setEmail(account.email);
      setPassword("");
      setIsSignUp(false);
      setInfoMsg(t("เซสชันหมดอายุ กรุณาเข้าสู่ระบบอีกครั้ง", "Session expired. Please sign in again."));
      setShowAddAccountForm(true);
    }
  };

  const handleSignOutAccount = async () => {
    const result = await signOutAndFallback();
    await reload();
    if (result === "switched") {
      notify(t("สลับไปบัญชีอื่นแล้ว", "Switched to another account"));
    } else {
      notify(t("ออกจากระบบแล้ว", "Signed out"));
    }
    dismissPage();
  };

  const handleSaveEditedName = async () => {
    const trimmed = nameDraft.trim();
    const supabase = getSupabaseBrowserClient();
    if (!trimmed || !user || !supabase || isSavingName) return;
    setIsSavingName(true);
    try {
      const ok = await updateMyProfile(supabase, user.id, { display_name: trimmed });
      if (ok) {
        updateSavedAccountName(user.id, trimmed);
        setPref(`onboardedName:${user.id}`, true);
        await reload();
        notify(t("อัปเดตชื่อแสดงผลแล้ว", "Display name updated"));
        setShowEditNameModal(false);
      } else {
        notify(t("บันทึกชื่อไม่สำเร็จ", "Could not save name"));
      }
    } finally {
      setIsSavingName(false);
    }
  };

  const submitEmail = async (e: React.FormEvent) => {
    e.preventDefault();
    if (isLoading || isGoogleLoading || !email.trim() || !password) return;
    const supabase = getSupabaseBrowserClient();
    if (!supabase) {
      setErrorMsg(t("ยังไม่ได้ตั้งค่า Supabase ในสภาพแวดล้อมของเว็บ", "Supabase is not configured in web environment"));
      return;
    }

    setIsLoading(true);
    setErrorMsg(null);
    setInfoMsg(null);
    try {
      if (isSignUp) {
        const { data, error } = await supabase.auth.signUp({
          email: email.trim(),
          password,
        });
        if (error) throw error;
        if (data.session && data.user) {
          setShowAddAccountForm(false);
          const needsOnboarding = await checkNeedsOnboarding(data.user.id);
          await reload();
          if (needsOnboarding) {
            setOnboardingName("");
            setShowNameOnboarding(true);
          } else {
            notify(t("สมัครและเข้าสู่ระบบแล้ว", "Account created and signed in"));
            dismissPage();
          }
        } else {
          setInfoMsg(t("ส่งอีเมลยืนยันไปแล้ว กรุณาเช็กกล่องข้อความแล้วกลับมาเข้าสู่ระบบ", "Confirmation email sent. Please check your inbox and sign in."));
        }
      } else {
        const { data, error } = await supabase.auth.signInWithPassword({
          email: email.trim(),
          password,
        });
        if (error) throw error;
        setShowAddAccountForm(false);
        const signedInUser = data.user;
        const needsOnboarding = signedInUser ? await checkNeedsOnboarding(signedInUser.id) : false;
        await reload();
        if (needsOnboarding) {
          setOnboardingName("");
          setShowNameOnboarding(true);
        } else {
          notify(t("เข้าสู่ระบบแล้ว", "Signed in"));
          dismissPage();
        }
      }
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : t("อีเมลหรือรหัสผ่านไม่ถูกต้อง", "Invalid email or password"));
    } finally {
      setIsLoading(false);
    }
  };

  const signInGoogle = async () => {
    if (isGoogleLoading || isLoading) return;
    const supabase = getSupabaseBrowserClient();
    if (!supabase) {
      setErrorMsg(t("ยังไม่ได้ตั้งค่า Supabase ในสภาพแวดล้อมของเว็บ", "Supabase is not configured in web environment"));
      return;
    }
    setIsGoogleLoading(true);
    setErrorMsg(null);
    setInfoMsg(null);
    let finishedHandle: PluginListenerHandle | null = null;
    try {
      if (Capacitor.isNativePlatform()) {
        const { data, error } = await supabase.auth.signInWithOAuth({
          provider: "google",
          options: {
            redirectTo: "kinwhy://auth-callback",
            skipBrowserRedirect: true,
          },
        });
        if (error) throw error;
        if (!data?.url) throw new Error(t("ไม่พบลิงก์เข้าสู่ระบบ Google", "Google sign-in URL missing"));

        finishedHandle = await Browser.addListener("browserFinished", () => {
          setIsGoogleLoading(false);
          if (finishedHandle) {
            void finishedHandle.remove();
            finishedHandle = null;
          }
        });
        await Browser.open({ url: data.url });
        return;
      }

      const origin = window.location.origin;
      const nextParam = encodeURIComponent("/login?postAuth=1");
      const { error } = await supabase.auth.signInWithOAuth({
        provider: "google",
        options: { redirectTo: `${origin}/auth/callback?next=${nextParam}` },
      });
      if (error) throw error;
    } catch (err) {
      if (finishedHandle) {
        void finishedHandle.remove();
        finishedHandle = null;
      }
      setErrorMsg(err instanceof Error ? err.message : t("เข้าสู่ระบบด้วย Google ไม่สำเร็จ", "Google sign-in failed"));
      setIsGoogleLoading(false);
    }
  };

  const showSwitcher = Boolean(user && !showAddAccountForm && !showNameOnboarding);

  return (
    <div className="min-h-dvh pb-8">
      {/* Top Bar (Hidden in Name Onboarding just like AuthSheetView.swift) */}
      {!showNameOnboarding && (
        <header className="flex h-12 items-center justify-between px-5 pt-2">
          <div className="min-w-[68px]">
            {showAddAccountForm && user && (
              <button
                type="button"
                onClick={() => {
                  setShowAddAccountForm(false);
                  setErrorMsg(null);
                  setInfoMsg(null);
                }}
                className="cursor-pointer text-[15px] font-medium text-primary"
              >
                {t("ย้อนกลับ", "Back")}
              </button>
            )}
          </div>

          <h1 className="font-head text-[17px] font-semibold text-foreground">
            {showSwitcher ? t("สลับบัญชี", "Switch Account") : ""}
          </h1>

          <div className="flex min-w-[68px] items-center justify-end gap-2">
            <button
              type="button"
              onClick={() => setLocale(locale === "th" ? "en" : "th")}
              aria-label={t("เปลี่ยนภาษาเป็นอังกฤษ", "Switch language to Thai")}
              className="h-[30px] cursor-pointer rounded-full bg-(--pill) px-2.5 text-[11px] font-bold text-foreground transition-transform active:scale-92"
            >
              {locale === "th" ? "EN" : "ไทย"}
            </button>
            <button
              type="button"
              onClick={dismissPage}
              aria-label={t("ปิด", "Close")}
              className="grid h-[30px] w-[30px] cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground transition-transform active:scale-92"
            >
              <X className="h-3.5 w-3.5" strokeWidth={2.5} />
            </button>
          </div>
        </header>
      )}

      <div className="px-[22px] pt-2">
        {/* State 1: First-Time Name Onboarding */}
        {showNameOnboarding && user ? (
          <div className="space-y-5 pt-4">
            <div className="flex flex-col items-center space-y-3 text-center">
              <div className="grid h-[68px] w-[68px] place-items-center rounded-[20px] bg-(--pill) text-foreground">
                <UserIcon className="h-7 w-7" strokeWidth={1.9} />
              </div>
              <h1 className="font-head text-2xl font-bold text-foreground">{t("ตั้งชื่อของคุณ", "Set your name")}</h1>
              <p className="text-xs leading-relaxed text-muted-foreground">
                {t("ใช้เป็นชื่อบัญชีและชื่อแสดงผลให้ครอบครัวเห็น", "Shown on your profile and to family/caregivers")}
                <br />
                {t("(เปลี่ยนชื่อแสดงผลได้ภายหลังในตั้งค่า)", "(You can change it later in Settings)")}
              </p>
            </div>

            <div className="ceramic-card space-y-3.5 rounded-[24px] p-[18px]">
              <input
                ref={onboardingInputRef}
                type="text"
                value={onboardingName}
                onChange={(e) => setOnboardingName(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && onboardingName.trim()) {
                    e.preventDefault();
                    void saveOnboardingName(onboardingName);
                  }
                }}
                placeholder={t("เช่น คุณสมชาย, แม่แดง", "e.g., Alex, Mom")}
                className="h-[50px] w-full rounded-[12px] border border-border bg-(--pill) px-3.5 text-sm text-foreground outline-none transition-colors placeholder:text-muted-foreground focus:border-primary"
              />

              <button
                type="button"
                disabled={isSavingOnboarding || !onboardingName.trim()}
                onClick={() => void saveOnboardingName(onboardingName)}
                className="flex h-[50px] w-full cursor-pointer items-center justify-center rounded-full bg-primary text-sm font-bold text-primary-foreground transition-transform active:scale-97 disabled:opacity-50"
              >
                {isSavingOnboarding ? (
                  <Loader2 className="h-4 w-4 animate-spin" />
                ) : (
                  t("เริ่มต้นใช้งาน", "Get started")
                )}
              </button>

              <button
                type="button"
                disabled={isSavingOnboarding}
                onClick={() => void saveOnboardingName("")}
                className="w-full cursor-pointer pt-0.5 text-center text-xs font-semibold text-muted-foreground disabled:opacity-50"
              >
                {t("ข้ามไปก่อน", "Skip for now")}
              </button>
            </div>
          </div>
        ) : showSwitcher && user ? (
          /* State 2: Instagram-Style 1-Tap Account Switcher */
          <div className="space-y-4 pt-1">
            {/* Saved Accounts List */}
            <div className="ceramic-card overflow-hidden rounded-[24px] p-1.5">
              {accounts.map((acc) => {
                const isActive = acc.userId === user.id;
                const isSwitchingThis = switchingUserId === acc.userId;
                const resolvedName =
                  (isActive ? profilesById[user.id]?.display_name?.trim() : "") ||
                  acc.displayName ||
                  acc.email.split("@")[0] ||
                  "KinWhy";
                const initial = resolvedName.trim().charAt(0).toUpperCase() || "K";

                return (
                  <React.Fragment key={acc.userId}>
                    <button
                      type="button"
                      disabled={switchingUserId !== null}
                      onClick={() => {
                        if (!isActive) {
                          void performAccountSwitch(acc);
                        }
                      }}
                      className="flex w-full cursor-pointer items-center gap-3 rounded-[18px] px-3.5 py-3 text-left transition-colors hover:bg-(--pill)/60 disabled:opacity-70"
                    >
                      <span
                        className={`grid h-11 w-11 shrink-0 place-items-center rounded-full border text-base font-bold ${
                          isActive
                            ? "border-primary/30 bg-primary text-primary-foreground"
                            : "border-border bg-(--pill) text-foreground"
                        }`}
                      >
                        {initial}
                      </span>

                      <span className="min-w-0 flex-1">
                        <span
                          className={`block truncate text-sm text-foreground ${
                            isActive ? "font-bold" : "font-semibold"
                          }`}
                        >
                          {resolvedName}
                        </span>
                        <span className="block truncate text-xs text-muted-foreground">
                          {acc.email}
                        </span>
                      </span>

                      {isSwitchingThis ? (
                        <Loader2 className="h-5 w-5 shrink-0 animate-spin text-muted-foreground" />
                      ) : isActive ? (
                        <CheckCircle2 className="h-[22px] w-[22px] shrink-0 text-primary" />
                      ) : null}
                    </button>
                    <div className="ml-[70px] h-px bg-border/60" />
                  </React.Fragment>
                );
              })}

              {/* + Add Account Row */}
              <button
                type="button"
                disabled={switchingUserId !== null}
                onClick={() => {
                  setEmail("");
                  setPassword("");
                  setIsSignUp(false);
                  setErrorMsg(null);
                  setInfoMsg(null);
                  setShowAddAccountForm(true);
                }}
                className="flex w-full cursor-pointer items-center gap-3 rounded-[18px] px-3.5 py-3 text-left transition-colors hover:bg-(--pill)/60 disabled:opacity-70"
              >
                <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full border border-border bg-(--pill) text-foreground">
                  <Plus className="h-4 w-4" strokeWidth={2.4} />
                </span>
                <span className="text-sm font-semibold text-foreground">{t("เพิ่มบัญชี KinWhy", "Add KinWhy account")}</span>
              </button>
            </div>

            {/* Active Account Info & Actions */}
            <div className="ceramic-card overflow-hidden rounded-[20px] p-1">
              <button
                type="button"
                disabled={switchingUserId !== null}
                onClick={() => {
                  const currentName =
                    profilesById[user.id]?.display_name?.trim() ||
                    accounts.find((a) => a.userId === user.id)?.displayName ||
                    "";
                  setNameDraft(currentName);
                  setShowEditNameModal(true);
                }}
                className="flex w-full cursor-pointer items-center gap-3 rounded-[16px] px-3.5 py-3 text-left transition-colors hover:bg-(--pill)/60"
              >
                <span className="grid h-8 w-8 shrink-0 place-items-center rounded-[12px] bg-(--pill) text-foreground">
                  <Pencil className="h-4 w-4" />
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block text-sm font-semibold text-foreground">
                    {t("เปลี่ยนชื่อแสดงผล", "Edit display name")}
                  </span>
                  <span className="block text-xs text-muted-foreground">
                    {t(
                      `โปรไฟล์ ${getProfile(profileId).code} · ดูแล ${followedPatients.length} คน`,
                      `Profile ${getProfile(profileId).code} · Caring for ${followedPatients.length}`,
                    )}
                  </span>
                </span>
                <ChevronRight className="h-4 w-4 shrink-0 text-muted-foreground/60" />
              </button>

              <div className="ml-[58px] h-px bg-border/60" />

              <button
                type="button"
                disabled={switchingUserId !== null}
                onClick={() => void handleSignOutAccount()}
                className="flex w-full cursor-pointer items-center gap-3 rounded-[16px] px-3.5 py-3 text-left transition-colors hover:bg-destructive/5"
              >
                <span className="grid h-8 w-8 shrink-0 place-items-center rounded-[12px] bg-destructive/10 text-destructive">
                  <LogOut className="h-4 w-4" />
                </span>
                <span className="text-sm font-semibold text-destructive">{t("ออกจากระบบบัญชีนี้", "Sign out this account")}</span>
              </button>
            </div>
          </div>
        ) : (
          /* State 3: Editorial Liquid Glass Login / Sign-Up View */
          <div className="space-y-6">
            <div className="space-y-1.5 pt-7">
              <h1 className="font-head text-[30px] font-bold leading-tight tracking-tight text-foreground">
                {isSignUp ? t("สร้างบัญชี KinWhy", "Create KinWhy account") : t("ยินดีต้อนรับกลับ", "Welcome back")}
              </h1>
              <p className="text-sm text-muted-foreground">
                {isSignUp
                  ? t("เริ่มต้นดูแลโภชนาการของคุณและครอบครัว", "Start tracking balanced meals for you and your family")
                  : t("ดูแลมื้ออาหารของคุณและคนที่คุณรัก", "Care for your meals and your loved ones")}
              </p>
            </div>

            {!supabaseConfigured && (
              <div
                className="flex items-start gap-2 rounded-[12px] px-3.5 py-2.5 text-xs"
                style={{
                  backgroundColor: "color-mix(in oklch, var(--ok) 12%, transparent)",
                  color: "var(--ok)",
                }}
              >
                <AlertTriangle className="mt-0.5 h-3.5 w-3.5 shrink-0" />
                <span>{t("ยังไม่ได้ตั้งค่า Supabase ในสภาพแวดล้อมของเว็บ", "Supabase is not configured in web environment")}</span>
              </div>
            )}

            <form onSubmit={(e) => void submitEmail(e)} className="space-y-3.5">
              {/* Email Pill */}
              <label className="group flex h-[54px] items-center gap-3 rounded-full border border-border bg-(--pill) px-[18px] backdrop-blur-md transition-colors focus-within:border-primary focus-within:ring-1 focus-within:ring-primary">
                <Mail className="h-4 w-4 shrink-0 text-muted-foreground transition-colors group-focus-within:text-primary" />
                <input
                  type="email"
                  required
                  autoComplete="email"
                  autoCapitalize="none"
                  autoCorrect="off"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  placeholder={t("อีเมลของคุณ", "Your email")}
                  className="w-full bg-transparent text-sm text-foreground outline-none placeholder:text-muted-foreground"
                />
              </label>

              {/* Password Pill */}
              <div className="group flex h-[54px] items-center gap-3 rounded-full border border-border bg-(--pill) px-[18px] backdrop-blur-md transition-colors focus-within:border-primary focus-within:ring-1 focus-within:ring-primary">
                <Lock className="h-4 w-4 shrink-0 text-muted-foreground transition-colors group-focus-within:text-primary" />
                <input
                  type={showPassword ? "text" : "password"}
                  required
                  autoComplete={isSignUp ? "new-password" : "current-password"}
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder={t("รหัสผ่าน", "Password")}
                  className="w-full bg-transparent text-sm text-foreground outline-none placeholder:text-muted-foreground"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword((v) => !v)}
                  aria-label={showPassword ? t("ซ่อนรหัสผ่าน", "Hide password") : t("แสดงรหัสผ่าน", "Show password")}
                  className="grid h-7 w-7 shrink-0 cursor-pointer place-items-center text-muted-foreground"
                >
                  {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                </button>
              </div>

              {errorMsg && (
                <div className="flex items-start gap-2 rounded-[12px] bg-destructive/10 px-3.5 py-2.5 text-xs text-destructive">
                  <AlertCircle className="mt-0.5 h-3.5 w-3.5 shrink-0" />
                  <span>{errorMsg}</span>
                </div>
              )}

              {infoMsg && (
                <div
                  className="flex items-start gap-2 rounded-[12px] px-3.5 py-2.5 text-xs"
                  style={{
                    backgroundColor: "color-mix(in oklch, var(--good) 12%, transparent)",
                    color: "var(--good)",
                  }}
                >
                  <CheckCircle2 className="mt-0.5 h-3.5 w-3.5 shrink-0" />
                  <span>{infoMsg}</span>
                </div>
              )}

              <button
                type="submit"
                disabled={isLoading || isGoogleLoading || !email.trim() || !password}
                className="flex h-[54px] w-full cursor-pointer items-center justify-center rounded-full bg-primary text-sm font-bold text-primary-foreground transition-transform active:scale-97 disabled:opacity-45"
              >
                {isLoading ? (
                  <Loader2 className="h-4 w-4 animate-spin" />
                ) : isSignUp ? (
                  t("สร้างบัญชีใหม่", "Create account")
                ) : (
                  t("เข้าสู่ระบบ", "Sign in")
                )}
              </button>
            </form>

            {/* Divider */}
            <div className="flex items-center gap-3">
              <div className="h-px flex-1 bg-border" />
              <span className="text-xs font-medium text-muted-foreground">{t("หรือ", "or")}</span>
              <div className="h-px flex-1 bg-border" />
            </div>

            {/* Google OAuth Capsule */}
            <button
              type="button"
              disabled={isGoogleLoading || isLoading}
              onClick={() => void signInGoogle()}
              aria-label={t("เข้าสู่ระบบด้วย Google", "Continue with Google")}
              className="flex h-[54px] w-full cursor-pointer items-center justify-center gap-2.5 rounded-full border border-border bg-(--pill) text-sm font-semibold text-foreground backdrop-blur-md transition-transform active:scale-97 disabled:opacity-45"
            >
              {isGoogleLoading ? (
                <Loader2 className="h-4 w-4 animate-spin" />
              ) : (
                <>
                  <GoogleGMark />
                  <span>{t("ดำเนินการต่อด้วย Google", "Continue with Google")}</span>
                </>
              )}
            </button>

            {/* Toggle Sign-Up / Sign-In */}
            <div className="flex items-center justify-center gap-1.5 pt-1 text-xs">
              <span className="text-muted-foreground">
                {isSignUp ? t("มีบัญชีอยู่แล้ว?", "Already have an account?") : t("ยังไม่มีบัญชี?", "Don't have an account?")}
              </span>
              <button
                type="button"
                onClick={() => {
                  setIsSignUp((v) => !v);
                  setErrorMsg(null);
                  setInfoMsg(null);
                }}
                className="cursor-pointer font-bold text-foreground"
              >
                {isSignUp ? t("เข้าสู่ระบบ", "Sign in") : t("สมัครสมาชิก", "Sign up")}
              </button>
            </div>
          </div>
        )}
      </div>

      {/* Edit Display Name Modal */}
      {showEditNameModal && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-5 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-labelledby="edit-name-title"
        >
          <div className="w-full max-w-xs space-y-4 rounded-[24px] border border-border bg-card p-5 shadow-2xl">
            <div className="space-y-1 text-center">
              <h2 id="edit-name-title" className="font-head text-base font-semibold text-foreground">
                {t("เปลี่ยนชื่อแสดงผล", "Edit display name")}
              </h2>
              <p className="text-xs leading-relaxed text-muted-foreground">
                {t(
                  "ชื่อนี้จะแสดงบนโปรไฟล์ของคุณและให้ครอบครัว/ผู้ดูแลเห็น",
                  "Shown on your profile and visible to your family/caregivers.",
                )}
              </p>
            </div>

            <input
              type="text"
              value={nameDraft}
              onChange={(e) => setNameDraft(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter" && nameDraft.trim()) {
                  e.preventDefault();
                  void handleSaveEditedName();
                }
              }}
              placeholder={t("เช่น คุณสมชาย, แม่แดง", "e.g., Alex, Mom")}
              className="h-11 w-full rounded-[12px] border border-border bg-(--pill) px-3.5 text-sm text-foreground outline-none focus:border-primary"
            />

            <div className="grid grid-cols-2 gap-2.5">
              <button
                type="button"
                disabled={isSavingName}
                onClick={() => setShowEditNameModal(false)}
                className="h-10 cursor-pointer rounded-full bg-(--pill) text-sm font-semibold text-foreground"
              >
                {t("ยกเลิก", "Cancel")}
              </button>
              <button
                type="button"
                disabled={isSavingName || !nameDraft.trim()}
                onClick={() => void handleSaveEditedName()}
                className="h-10 cursor-pointer rounded-full bg-primary text-sm font-semibold text-primary-foreground disabled:opacity-50"
              >
                {isSavingName ? t("กำลังบันทึก...", "Saving...") : t("บันทึก", "Save")}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
