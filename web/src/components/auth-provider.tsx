"use client";

import React, { createContext, useCallback, useContext, useEffect, useState } from "react";
import type { Session, User } from "@supabase/supabase-js";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

export interface SavedAccount {
  userId: string;
  email: string;
  displayName: string;
  accessToken: string;
  refreshToken: string;
}

const SAVED_ACCOUNTS_KEY = "kinwhy:savedAccounts";

function readSavedAccounts(): SavedAccount[] {
  if (typeof window === "undefined") return [];
  try {
    const raw = window.localStorage.getItem(SAVED_ACCOUNTS_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter(
      (item): item is SavedAccount =>
        Boolean(item) &&
        typeof item.userId === "string" &&
        typeof item.email === "string" &&
        typeof item.accessToken === "string" &&
        typeof item.refreshToken === "string",
    );
  } catch {
    return [];
  }
}

function writeSavedAccounts(accounts: SavedAccount[]) {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(SAVED_ACCOUNTS_KEY, JSON.stringify(accounts));
  } catch {
    // Ignore storage quota / privacy mode errors
  }
}

function defaultDisplayNameFromUser(user: User): string {
  const meta = user.user_metadata as Record<string, unknown> | undefined;
  const full =
    (typeof meta?.full_name === "string" && meta.full_name.trim()) ||
    (typeof meta?.name === "string" && meta.name.trim()) ||
    "";
  if (full) return full;
  return user.email?.split("@")[0] || "KinWhy";
}

interface AuthContextValue {
  user: User | null;
  loading: boolean;
  isGuest: boolean;
  supabaseConfigured: boolean;
  savedAccounts: SavedAccount[];
  signOut: () => Promise<void>;
  switchToAccount: (account: SavedAccount) => Promise<boolean>;
  signOutAndFallback: () => Promise<"switched" | "signed_out">;
  updateSavedAccountName: (userId: string, name: string) => void;
}

const AuthContext = createContext<AuthContextValue>({
  user: null,
  loading: false,
  isGuest: true,
  supabaseConfigured: false,
  savedAccounts: [],
  signOut: async () => {},
  switchToAccount: async () => false,
  signOutAndFallback: async () => "signed_out",
  updateSavedAccountName: () => {},
});

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const configured = isSupabaseConfigured();
  const [user, setUser] = useState<User | null>(null);
  const [loading, setLoading] = useState<boolean>(configured);
  const [savedAccounts, setSavedAccounts] = useState<SavedAccount[]>([]);

  const upsertSavedSession = useCallback((session: Session) => {
    const sUser = session.user;
    if (!sUser) return;
    setSavedAccounts((prev) => {
      const existing = prev.find((a) => a.userId === sUser.id);
      const displayName = existing?.displayName?.trim()
        ? existing.displayName
        : defaultDisplayNameFromUser(sUser);
      const entry: SavedAccount = {
        userId: sUser.id,
        email: sUser.email || existing?.email || "",
        displayName,
        accessToken: session.access_token,
        refreshToken: session.refresh_token,
      };
      const next = [entry, ...prev.filter((a) => a.userId !== sUser.id)];
      writeSavedAccounts(next);
      return next;
    });
  }, []);

  const removeSavedAccount = useCallback((userId: string): SavedAccount[] => {
    let remaining: SavedAccount[] = [];
    setSavedAccounts((prev) => {
      remaining = prev.filter((a) => a.userId !== userId);
      writeSavedAccounts(remaining);
      return remaining;
    });
    return remaining;
  }, []);

  const updateSavedAccountName = useCallback((userId: string, name: string) => {
    const trimmed = name.trim();
    if (!trimmed) return;
    setSavedAccounts((prev) => {
      const next = prev.map((a) => (a.userId === userId ? { ...a, displayName: trimmed } : a));
      writeSavedAccounts(next);
      return next;
    });
  }, []);

  useEffect(() => {
    setSavedAccounts(readSavedAccounts());
    const supabase = getSupabaseBrowserClient();
    if (!supabase) {
      setLoading(false);
      return;
    }

    let active = true;
    Promise.all([supabase.auth.getSession(), supabase.auth.getUser()])
      .then(([sessionRes, userRes]) => {
        if (!active) return;
        const session = sessionRes.data.session;
        const resolvedUser = userRes.data.user ?? session?.user ?? null;
        setUser(resolvedUser);
        if (session && resolvedUser) {
          upsertSavedSession(session);
        }
        setLoading(false);
      })
      .catch(() => {
        if (active) setLoading(false);
      });

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      setUser(session?.user ?? null);
      if (session?.user) {
        upsertSavedSession(session);
      }
      setLoading(false);
    });

    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, [upsertSavedSession]);

  const switchToAccount = useCallback(
    async (account: SavedAccount): Promise<boolean> => {
      const supabase = getSupabaseBrowserClient();
      if (!supabase) return false;
      try {
        const { data, error } = await supabase.auth.setSession({
          access_token: account.accessToken,
          refresh_token: account.refreshToken,
        });
        if (error || !data.session || !data.user) {
          removeSavedAccount(account.userId);
          return false;
        }
        setUser(data.user);
        upsertSavedSession(data.session);
        return true;
      } catch {
        removeSavedAccount(account.userId);
        return false;
      }
    },
    [removeSavedAccount, upsertSavedSession],
  );

  const signOut = useCallback(async () => {
    const activeId = user?.id;
    const supabase = getSupabaseBrowserClient();
    if (activeId) {
      removeSavedAccount(activeId);
    }
    if (supabase) {
      await supabase.auth.signOut({ scope: "local" });
    }
    setUser(null);
  }, [removeSavedAccount, user?.id]);

  const signOutAndFallback = useCallback(async (): Promise<"switched" | "signed_out"> => {
    const activeId = user?.id;
    const currentSaved = readSavedAccounts();
    const remaining = activeId
      ? currentSaved.filter((a) => a.userId !== activeId)
      : currentSaved;
    if (activeId) {
      removeSavedAccount(activeId);
    }
    const supabase = getSupabaseBrowserClient();
    if (supabase) {
      await supabase.auth.signOut({ scope: "local" });
    }
    setUser(null);

    if (remaining.length > 0) {
      const switched = await switchToAccount(remaining[0]);
      if (switched) return "switched";
    }
    return "signed_out";
  }, [removeSavedAccount, switchToAccount, user?.id]);

  return (
    <AuthContext.Provider
      value={{
        user,
        loading,
        isGuest: !user,
        supabaseConfigured: configured,
        savedAccounts,
        signOut,
        switchToAccount,
        signOutAndFallback,
        updateSavedAccountName,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  return useContext(AuthContext);
}
