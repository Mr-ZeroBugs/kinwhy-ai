"use client";

import React, { Suspense } from "react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { ChevronLeft } from "lucide-react";
import { useLanguage } from "@/components/language-provider";
import { MealDetailClient } from "@/components/meal-detail-client";

function MealViewInner() {
  const { t } = useLanguage();
  const searchParams = useSearchParams();
  const id = searchParams.get("id")?.trim() ?? "";

  if (!id) {
    return (
      <div className="space-y-4 px-5 pb-10">
        <header className="sticky top-0 z-20 -mx-5 flex h-12 items-center justify-between border-b border-border/50 bg-background/85 px-4 backdrop-blur-md">
          <Link
            href="/history"
            className="inline-flex min-w-[60px] items-center gap-0.5 text-[15px] font-medium text-primary"
            aria-label={t("ย้อนกลับ", "Back")}
          >
            <ChevronLeft className="h-5 w-5 -ml-1" />
            <span className="sr-only">{t("กลับ", "Back")}</span>
          </Link>
          <h1 className="font-head text-[17px] font-semibold text-foreground">{t("ผลวิเคราะห์", "Analysis")}</h1>
          <span className="min-w-[60px]" />
        </header>
        <div className="ceramic-card space-y-4 rounded-[20px] px-5 py-10 text-center">
          <p className="font-head text-base font-semibold text-foreground">{t("ไม่พบข้อมูลมื้ออาหารนี้", "Meal not found")}</p>
          <Link
            href="/history"
            className="inline-flex h-10 items-center rounded-full bg-primary px-5 text-xs font-semibold text-primary-foreground"
          >
            {t("กลับไปหน้าประวัติ", "Back to History")}
          </Link>
        </div>
      </div>
    );
  }

  return <MealDetailClient key={id} id={id} />;
}

export default function MealViewPage() {
  return (
    <Suspense
      fallback={
        <div className="space-y-4 px-5 py-4 pb-10">
          <div className="h-[280px] w-full animate-pulse rounded-[22px] bg-muted" />
          <div className="h-44 w-full animate-pulse rounded-[20px] bg-muted" />
        </div>
      }
    >
      <MealViewInner />
    </Suspense>
  );
}
