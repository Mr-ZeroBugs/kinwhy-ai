"use client";

import { useEffect, useRef } from "react";
import { usePathname, useRouter } from "next/navigation";
import { App } from "@capacitor/app";
import { Browser } from "@capacitor/browser";
import { Capacitor, type PluginListenerHandle } from "@capacitor/core";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const ROOT_TABS = new Set(["/", "/history", "/care", "/settings", "/login"]);

function normalizePath(p: string): string {
  if (!p || p === "/") return "/";
  return p.endsWith("/") ? p.slice(0, -1) : p;
}

export function CapacitorBridge() {
  const router = useRouter();
  const pathname = usePathname();
  const handledAuthUrlsRef = useRef<Set<string>>(new Set());

  useEffect(() => {
    if (!Capacitor.isNativePlatform()) return;

    let cancelled = false;
    const handles: PluginListenerHandle[] = [];

    const handleAuthCallbackUrl = async (url: string) => {
      if (!url.startsWith("kinwhy://auth-callback")) return;
      if (handledAuthUrlsRef.current.has(url)) return;
      handledAuthUrlsRef.current.add(url);

      await Browser.close().catch(() => {});

      const supabase = getSupabaseBrowserClient();
      if (!supabase) {
        window.dispatchEvent(
          new CustomEvent("kinwhy:oauth-result", { detail: { ok: false } }),
        );
        router.replace("/login?error=auth_callback_failed");
        return;
      }

      try {
        const parsed = new URL(url);
        const code = parsed.searchParams.get("code");
        const hashParams = new URLSearchParams(parsed.hash.replace(/^#/, ""));
        const accessToken = hashParams.get("access_token");
        const refreshToken = hashParams.get("refresh_token");

        if (code) {
          const { error } = await supabase.auth.exchangeCodeForSession(code);
          if (!error) {
            window.dispatchEvent(
              new CustomEvent("kinwhy:oauth-result", { detail: { ok: true } }),
            );
            router.replace("/login?postAuth=1");
            return;
          }
        } else if (accessToken && refreshToken) {
          const { error } = await supabase.auth.setSession({
            access_token: accessToken,
            refresh_token: refreshToken,
          });
          if (!error) {
            window.dispatchEvent(
              new CustomEvent("kinwhy:oauth-result", { detail: { ok: true } }),
            );
            router.replace("/login?postAuth=1");
            return;
          }
        }
      } catch {
        // Fall through to auth error route
      }

      window.dispatchEvent(
        new CustomEvent("kinwhy:oauth-result", { detail: { ok: false } }),
      );
      router.replace("/login?error=auth_callback_failed");
    };

    const setup = async () => {
      const urlHandle = await App.addListener("appUrlOpen", ({ url }) => {
        void handleAuthCallbackUrl(url);
      });

      if (cancelled) {
        await urlHandle.remove();
        return;
      }
      handles.push(urlHandle);

      // Handle cold-start deep link if Android killed the WebView during OAuth
      const launch = await App.getLaunchUrl().catch(() => null);
      if (!cancelled && launch?.url) {
        void handleAuthCallbackUrl(launch.url);
      }
    };

    void setup();

    return () => {
      cancelled = true;
      for (const h of handles) {
        void h.remove();
      }
    };
  }, [router]);

  useEffect(() => {
    if (!Capacitor.isNativePlatform()) return;

    let cancelled = false;
    let backHandle: PluginListenerHandle | null = null;

    const setup = async () => {
      const handle = await App.addListener("backButton", ({ canGoBack }) => {
        const ev = new CustomEvent("kinwhy:hardware-back", { cancelable: true });
        window.dispatchEvent(ev);
        if (ev.defaultPrevented) return;

        const current = normalizePath(pathname);
        if (ROOT_TABS.has(current)) {
          void App.minimizeApp();
          return;
        }

        if (canGoBack || window.history.length > 1) {
          window.history.back();
        } else {
          router.replace("/");
        }
      });

      if (cancelled) {
        await handle.remove();
        return;
      }
      backHandle = handle;
    };

    void setup();

    return () => {
      cancelled = true;
      if (backHandle) {
        void backHandle.remove();
      }
    };
  }, [pathname, router]);

  return null;
}
