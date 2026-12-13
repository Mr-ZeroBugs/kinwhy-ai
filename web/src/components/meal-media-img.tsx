"use client";

import React, { useEffect, useState } from "react";
import { Utensils } from "lucide-react";
import { useLanguage } from "@/components/language-provider";
import { useMediaUrl } from "@/lib/use-media-url";
import { cn } from "@/lib/utils";

export function MealMediaImg({
  blob,
  fallbackSrc,
  storagePath,
  alt,
  fit = "cover",
  className,
}: {
  blob?: Blob;
  fallbackSrc?: string;
  storagePath?: string;
  alt?: string;
  fit?: "cover" | "contain";
  className?: string;
}) {
  const { t } = useLanguage();
  const resolvedAlt = alt ?? t("ภาพอาหาร", "Meal photo");
  const url = useMediaUrl(blob, fallbackSrc, storagePath);
  const [loaded, setLoaded] = useState(false);

  useEffect(() => {
    setLoaded(false);
  }, [url]);

  if (!url) {
    return (
      <div className={cn("grid place-items-center bg-muted text-muted-foreground/50", className)}>
        <Utensils className="h-5 w-5" strokeWidth={1.6} />
      </div>
    );
  }

  return (
    <div className={cn("relative overflow-hidden bg-muted", className)}>
      {!loaded && <div className="absolute inset-0 animate-pulse bg-muted" aria-hidden="true" />}
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img
        key={url}
        src={url}
        alt={resolvedAlt}
        loading="lazy"
        onLoad={() => setLoaded(true)}
        className={cn(
          "h-full w-full transition-opacity duration-300",
          fit === "contain" ? "object-contain" : "object-cover",
          loaded ? "opacity-100" : "opacity-0",
        )}
      />
    </div>
  );
}
