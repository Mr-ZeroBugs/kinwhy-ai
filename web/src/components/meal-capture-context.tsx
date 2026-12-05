"use client";

import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/components/auth-provider";
import { DEFAULT_PROFILE, type ProfileId } from "@/lib/plate";
import {
  analyze,
  b64ToBlob,
  cloudConfig,
  formatServerResult,
  loadModel,
  modelStatus,
  onModelStatus,
  setCloudConfig,
  shrinkPhoto,
  type ModelStatus,
} from "@/lib/segment";
import {
  getPref,
  insertCloudMeal,
  listLocalMeals,
  putLocalMeal,
  setPref,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

export type DeviceState = "off" | "connecting" | "live";

interface MealCaptureContextValue {
  triggerCapture: () => void;
  captureBlob: (fileOrBlob: Blob) => Promise<void>;
  reanalyzeMeal: (meal: StoredMeal) => Promise<void>;
  status: ModelStatus;
  retryModel: () => void;
  deviceState: DeviceState;
  connectLive: () => void;
  disconnectLive: () => void;
  notify: (msg: string) => void;
}

const MealCaptureContext = createContext<MealCaptureContextValue>({
  triggerCapture: () => {},
  captureBlob: async () => {},
  reanalyzeMeal: async () => {},
  status: { state: "idle", loaded: 0, total: 0, threads: 1 },
  retryModel: () => {},
  deviceState: "off",
  connectLive: () => {},
  disconnectLive: () => {},
  notify: () => {},
});

function newMealId(): string {
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
    return crypto.randomUUID();
  }
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === "x" ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

export function MealCaptureProvider({ children }: { children: React.ReactNode }) {
  const router = useRouter();
  const { user } = useAuth();
  const fileRef = useRef<HTMLInputElement | null>(null);
  const sseRef = useRef<EventSource | null>(null);
  const seenEventsRef = useRef<Set<string>>(new Set());

  const [status, setStatus] = useState<ModelStatus>(() => modelStatus());
  const [deviceState, setDeviceState] = useState<DeviceState>("off");
  const [toastMsg, setToastMsg] = useState<string | null>(null);

  const notify = useCallback((msg: string) => {
    setToastMsg(msg);
    setTimeout(() => {
      setToastMsg((cur) => (cur === msg ? null : cur));
    }, 3200);
  }, []);

  const runAnalysis = useCallback(
    async (meal: StoredMeal) => {
      if (!meal.photoBlob) return;
      const profileId = getPref<ProfileId>("plateProfile", DEFAULT_PROFILE);
      await putLocalMeal({ ...meal, status: "analyzing", error: undefined });
      try {
        const res = await analyze(meal.photoBlob, profileId);
        const completed: StoredMeal = {
          ...meal,
          status: "done",
          error: undefined,
          isFood: res.isFood,
          mealType: res.mealType,
          mealWeight: res.mealWeight,
          ratio: res.plate.ratio,
          classAreas: res.classAreas,
          detected: res.detected,
          advice: res.advice,
          overlayBlob: res.overlay ?? undefined,
          modelVersion: res.model,
          ms: res.ms,
          via: res.via,
        };
        await putLocalMeal(completed);
        const supabase = getSupabaseBrowserClient();
        if (user && supabase && completed.isFood) {
          await insertCloudMeal(supabase, user.id, completed, res.plate.score);
        }
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        await putLocalMeal({
          ...meal,
          status: "error",
          error: `โมเดลทำงานไม่สำเร็จ (${msg}) ลองอีกครั้ง`,
        });
      }
    },
    [user],
  );

  const captureBlob = useCallback(
    async (fileOrBlob: Blob) => {
      let shrunk: { blob: Blob; width: number; height: number };
      try {
        shrunk = await shrinkPhoto(fileOrBlob);
      } catch {
        notify("เปิดรูปนี้ไม่ได้ ลองเลือกรูปอื่นครับ");
        return;
      }

      const meal: StoredMeal = {
        id: newMealId(),
        createdAt: Date.now(),
        photoBlob: shrunk.blob,
        width: shrunk.width,
        height: shrunk.height,
        status: "analyzing",
        isFood: false,
        mealType: "main_meal",
        mealWeight: 1.0,
        ratio: { veg: 0, carb: 0, protein: 0 },
        source: "web",
      };
      await putLocalMeal(meal);
      router.push(`/meal/${meal.id}`);
      void runAnalysis(meal);
    },
    [notify, router, runAnalysis],
  );

  const disconnectLive = useCallback(() => {
    if (sseRef.current) {
      sseRef.current.close();
      sseRef.current = null;
    }
    setDeviceState("off");
    setPref("liveWearable", false);
  }, []);

  const connectLive = useCallback(() => {
    const cfg = cloudConfig();
    if (!cfg.url) {
      notify("กรุณาตั้งค่า Cloud API URL ในหน้าตั้งค่าก่อนครับ");
      return;
    }
    if (sseRef.current) {
      sseRef.current.close();
      sseRef.current = null;
    }
    setPref("liveWearable", true);
    setDeviceState("connecting");

    const qs = cfg.accessCode ? `?code=${encodeURIComponent(cfg.accessCode)}` : "";
    const es = new EventSource(`${cfg.url}/api/device/stream${qs}`);
    sseRef.current = es;

    es.onopen = () => setDeviceState("live");
    es.onerror = () => setDeviceState("connecting");
    es.addEventListener("meal", async (ev: MessageEvent) => {
      try {
        const data = JSON.parse(String(ev.data));
        const eventId = data.event_id ? String(data.event_id) : "";
        if (eventId) {
          if (seenEventsRef.current.has(eventId)) return;
          const existing = await listLocalMeals();
          if (existing.some((m) => m.deviceEventId === eventId)) {
            seenEventsRef.current.add(eventId);
            return;
          }
          seenEventsRef.current.add(eventId);
        }

        const photoBlob = data.image_b64 ? b64ToBlob(data.image_b64, "image/jpeg") : null;
        if (!photoBlob) return;
        const profileId = getPref<ProfileId>("plateProfile", DEFAULT_PROFILE);
        const formatted = formatServerResult(data, profileId);
        const meal: StoredMeal = {
          id: newMealId(),
          createdAt: Number(data.created_at_ms) || Date.now(),
          photoBlob,
          overlayBlob: formatted.overlay ?? undefined,
          width: data.image_size?.[0] || 640,
          height: data.image_size?.[1] || 480,
          status: "done",
          isFood: formatted.isFood,
          mealType: formatted.mealType,
          mealWeight: formatted.mealWeight,
          ratio: formatted.plate.ratio,
          classAreas: formatted.classAreas,
          detected: formatted.detected,
          advice: formatted.advice,
          source: "wearable",
          modelVersion: formatted.model,
          ms: formatted.ms,
          via: "cloud",
          deviceEventId: eventId || undefined,
        };
        await putLocalMeal(meal);
        const supabase = getSupabaseBrowserClient();
        if (user && supabase && meal.isFood) {
          await insertCloudMeal(supabase, user.id, meal, formatted.plate.score);
        }
        router.push(`/meal/${meal.id}`);
        notify("รับภาพจากกล้องห้อยคอแล้ว");
      } catch {
        /* ignore malformed SSE payload */
      }
    });
  }, [notify, router, user]);

  useEffect(() => {
    const unsub = onModelStatus(setStatus);
    const qp = new URLSearchParams(window.location.search);
    if (qp.has("api")) {
      setCloudConfig({
        url: qp.get("api") || "",
        accessCode: qp.get("code") ?? undefined,
        mode: "auto",
      });
    }
    if (qp.get("mode") === "local") setCloudConfig({ mode: "local" });
    if (qp.get("live") === "1") setPref("liveWearable", true);

    const cfg = cloudConfig();
    if (cfg.mode === "local" || !cfg.url) {
      loadModel().catch(() => {});
    }
    if (getPref("liveWearable", false) && cfg.url) {
      connectLive();
    }

    return () => {
      unsub();
      if (sseRef.current) {
        sseRef.current.close();
        sseRef.current = null;
      }
    };
  }, [connectLive]);

  const handleFileChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0];
    e.target.value = "";
    if (f) void captureBlob(f);
  };

  return (
    <MealCaptureContext.Provider
      value={{
        triggerCapture: () => fileRef.current?.click(),
        captureBlob,
        reanalyzeMeal: runAnalysis,
        status,
        retryModel: () => {
          loadModel().catch(() => {});
        },
        deviceState,
        connectLive,
        disconnectLive,
        notify,
      }}
    >
      {children}
      <input
        ref={fileRef}
        type="file"
        accept="image/*"
        className="hidden"
        onChange={handleFileChange}
      />
      {toastMsg && (
        <div
          role="status"
          aria-live="polite"
          className="glass-panel pointer-events-none fixed bottom-22 left-1/2 z-50 max-w-[calc(100vw-32px)] -translate-x-1/2 truncate whitespace-nowrap rounded-full px-4 py-2 text-xs font-semibold text-foreground"
        >
          {toastMsg}
        </div>
      )}
    </MealCaptureContext.Provider>
  );
}

export function useMealCapture() {
  return useContext(MealCaptureContext);
}
