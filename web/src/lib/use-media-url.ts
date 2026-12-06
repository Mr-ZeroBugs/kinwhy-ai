"use client";

import { useEffect, useState } from "react";
import { getSignedMediaUrl } from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

export function useMediaUrl(
  blob?: Blob,
  fallbackSrc?: string,
  storagePath?: string,
): string | null {
  const [url, setUrl] = useState<string | null>(null);

  useEffect(() => {
    if (blob) {
      const objUrl = URL.createObjectURL(blob);
      setUrl(objUrl);
      return () => URL.revokeObjectURL(objUrl);
    }
    if (fallbackSrc) {
      setUrl(fallbackSrc);
      return;
    }
    if (!storagePath) {
      setUrl(null);
      return;
    }
    const supabase = getSupabaseBrowserClient();
    if (!supabase) {
      setUrl(null);
      return;
    }
    let active = true;
    getSignedMediaUrl(supabase, storagePath)
      .then((signed) => {
        if (active) setUrl(signed);
      })
      .catch(() => {
        if (active) setUrl(null);
      });
    return () => {
      active = false;
    };
  }, [blob, fallbackSrc, storagePath]);

  return url;
}
