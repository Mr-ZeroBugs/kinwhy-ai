"use client";

import React, { createContext, useCallback, useContext, useEffect, useState } from "react";
import { getPref, setPref } from "@/lib/store";

export type ThemeMode = "light" | "dark" | "system";

interface ThemeContextValue {
  mode: ThemeMode;
  resolved: "light" | "dark";
  setMode: (next: ThemeMode) => void;
}

const ThemeContext = createContext<ThemeContextValue>({
  mode: "system",
  resolved: "light",
  setMode: () => {},
});

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const [mode, setModeState] = useState<ThemeMode>("system");
  const [resolved, setResolved] = useState<"light" | "dark">("light");

  const applyTheme = useCallback((nextMode: ThemeMode) => {
    if (typeof window === "undefined") return;
    const prefersDark = window.matchMedia("(prefers-color-scheme: dark)").matches;
    const isDark = nextMode === "dark" || (nextMode === "system" && prefersDark);
    setResolved(isDark ? "dark" : "light");
    const root = document.documentElement;
    root.classList.toggle("dark", isDark);
    root.style.colorScheme = isDark ? "dark" : "light";
  }, []);

  useEffect(() => {
    const saved = getPref<ThemeMode>("themeMode", "system");
    const valid: ThemeMode = saved === "dark" || saved === "light" || saved === "system" ? saved : "system";
    setModeState(valid);
    applyTheme(valid);

    const mq = window.matchMedia("(prefers-color-scheme: dark)");
    const listener = () => {
      const current = getPref<ThemeMode>("themeMode", "system");
      if (current === "system") applyTheme("system");
    };
    mq.addEventListener("change", listener);
    return () => mq.removeEventListener("change", listener);
  }, [applyTheme]);

  const setMode = useCallback(
    (next: ThemeMode) => {
      setModeState(next);
      setPref("themeMode", next);
      applyTheme(next);
    },
    [applyTheme],
  );

  return <ThemeContext.Provider value={{ mode, resolved, setMode }}>{children}</ThemeContext.Provider>;
}

export function useTheme() {
  return useContext(ThemeContext);
}
