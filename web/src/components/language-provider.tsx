"use client";

import React, { createContext, useCallback, useContext, useEffect, useState } from "react";
import type { Locale } from "@/lib/i18n";
import { getPref, setPref } from "@/lib/store";

interface LanguageContextValue {
  locale: Locale;
  isEn: boolean;
  setLocale: (next: Locale) => void;
  t: (th: string, en: string) => string;
}

const LanguageContext = createContext<LanguageContextValue>({
  locale: "th",
  isEn: false,
  setLocale: () => {},
  t: (th) => th,
});

export function LanguageProvider({ children }: { children: React.ReactNode }) {
  const [locale, setLocaleState] = useState<Locale>("th");

  useEffect(() => {
    const saved = getPref<Locale>("locale", "th");
    const valid: Locale = saved === "en" ? "en" : "th";
    setLocaleState(valid);
    if (typeof document !== "undefined") {
      document.documentElement.lang = valid;
    }
  }, []);

  const setLocale = useCallback((next: Locale) => {
    const valid: Locale = next === "en" ? "en" : "th";
    setLocaleState(valid);
    setPref("locale", valid);
    if (typeof document !== "undefined") {
      document.documentElement.lang = valid;
    }
  }, []);

  const t = useCallback((th: string, en: string) => (locale === "en" ? en : th), [locale]);

  return (
    <LanguageContext.Provider value={{ locale, isEn: locale === "en", setLocale, t }}>
      {children}
    </LanguageContext.Provider>
  );
}

export function useLanguage() {
  return useContext(LanguageContext);
}
