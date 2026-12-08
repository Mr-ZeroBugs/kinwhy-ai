"use client";

import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { Camera, Image as ImageIcon, X } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import {
  WebBleCameraClient,
  isWebBluetoothSupported,
  type BleConnectionState,
} from "@/lib/ble";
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
  listLocalMeals,
  putLocalMeal,
  setPref,
  syncMealToCloud,
  type StoredMeal,
} from "@/lib/store";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

export type DeviceState = "off" | "connecting" | "live";

interface MealCaptureContextValue {
  triggerCapture: () => void;
  captureBlob: (fileOrBlob: Blob, options?: { source?: "web" | "wearable" }) => Promise<void>;
  reanalyzeMeal: (meal: StoredMeal) => Promise<void>;
  status: ModelStatus;
  retryModel: () => void;
  deviceState: DeviceState;
  connectLive: () => void;
  disconnectLive: () => void;
  bleSupported: boolean;
  bleState: BleConnectionState;
  bleDeviceName: string | null;
  bleReceivedBytes: number;
  connectBle: () => Promise<void>;
  disconnectBle: () => Promise<void>;
  triggerBleCapture: () => Promise<void>;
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
  bleSupported: false,
  bleState: "disconnected",
  bleDeviceName: null,
  bleReceivedBytes: 0,
  connectBle: async () => {},
  disconnectBle: async () => {},
  triggerBleCapture: async () => {},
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
  const cameraRef = useRef<HTMLInputElement | null>(null);
  const galleryRef = useRef<HTMLInputElement | null>(null);
  const sseRef = useRef<EventSource | null>(null);
  const bleRef = useRef<WebBleCameraClient | null>(null);
  const seenEventsRef = useRef<Set<string>>(new Set());
  const toastTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const [status, setStatus] = useState<ModelStatus>(() => modelStatus());
  const [deviceState, setDeviceState] = useState<DeviceState>("off");
  const [bleSupported, setBleSupported] = useState(false);
  const [bleState, setBleState] = useState<BleConnectionState>("disconnected");
  const [bleDeviceName, setBleDeviceName] = useState<string | null>(null);
  const [bleReceivedBytes, setBleReceivedBytes] = useState(0);
  const [toastMsg, setToastMsg] = useState<string | null>(null);
  const [captureSheetOpen, setCaptureSheetOpen] = useState(false);

  const notify = useCallback((msg: string) => {
    if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
    setToastMsg(msg);
    toastTimerRef.current = setTimeout(() => {
      setToastMsg(null);
      toastTimerRef.current = null;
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
          await syncMealToCloud(supabase, user.id, completed, res.plate.score);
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
    async (fileOrBlob: Blob, options?: { source?: "web" | "wearable" }) => {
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
        source: options?.source ?? "web",
      };
      await putLocalMeal(meal);
      router.push(`/meal/${meal.id}`);
      void runAnalysis(meal);
    },
    [notify, router, runAnalysis],
  );

  const captureBlobRef = useRef(captureBlob);
  useEffect(() => {
    captureBlobRef.current = captureBlob;
  }, [captureBlob]);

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
          await syncMealToCloud(supabase, user.id, meal, formatted.plate.score);
        }
        router.push(`/meal/${meal.id}`);
        notify("รับภาพจากกล้องห้อยคอแล้ว");
      } catch {
        /* ignore malformed SSE payload */
      }
    });
  }, [notify, router, user]);

  useEffect(() => {
    setBleSupported(isWebBluetoothSupported());
    bleRef.current = new WebBleCameraClient({
      onState: (nextState, name) => {
        setBleState(nextState);
        if (name !== undefined) setBleDeviceName(name ?? null);
        if (nextState !== "receiving") setBleReceivedBytes(0);
      },
      onProgress: (bytes) => setBleReceivedBytes(bytes),
      onPhoto: (blob) => {
        notify("รับภาพจากกล้องห้อยคอแล้ว กำลังวิเคราะห์...");
        void captureBlobRef.current(blob, { source: "wearable" });
      },
      onError: (msg) => notify(msg),
    });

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
      void bleRef.current?.disconnect();
    };
  }, [connectLive, notify]);

  const connectBle = useCallback(async () => {
    await bleRef.current?.connect();
  }, []);

  const disconnectBle = useCallback(async () => {
    await bleRef.current?.disconnect();
  }, []);

  const triggerBleCapture = useCallback(async () => {
    await bleRef.current?.triggerCapture();
  }, []);

  const handleFileChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0];
    e.target.value = "";
    setCaptureSheetOpen(false);
    if (f) void captureBlob(f, { source: "web" });
  };

  return (
    <MealCaptureContext.Provider
      value={{
        triggerCapture: () => setCaptureSheetOpen(true),
        captureBlob,
        reanalyzeMeal: runAnalysis,
        status,
        retryModel: () => {
          loadModel().catch(() => {});
        },
        deviceState,
        connectLive,
        disconnectLive,
        bleSupported,
        bleState,
        bleDeviceName,
        bleReceivedBytes,
        connectBle,
        disconnectBle,
        triggerBleCapture,
        notify,
      }}
    >
      {children}
      <input
        id="kw-camera-input"
        ref={cameraRef}
        type="file"
        accept="image/*"
        capture="environment"
        className="sr-only"
        onChange={handleFileChange}
      />
      <input
        id="kw-gallery-input"
        ref={galleryRef}
        type="file"
        accept="image/*"
        className="sr-only"
        onChange={handleFileChange}
      />
      {captureSheetOpen && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/45 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-labelledby="capture-sheet-title"
          onClick={() => setCaptureSheetOpen(false)}
        >
          <div
            className="w-full max-w-[448px] space-y-2.5 pb-[env(safe-area-inset-bottom)]"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="overflow-hidden rounded-[24px] border border-border bg-card p-2 shadow-2xl">
              <div className="flex items-center justify-between px-3 py-2">
                <h2 id="capture-sheet-title" className="font-head text-[15px] font-semibold text-foreground">
                  เพิ่มมื้ออาหาร
                </h2>
                <button
                  type="button"
                  onClick={() => setCaptureSheetOpen(false)}
                  aria-label="ปิด"
                  className="grid h-7 w-7 cursor-pointer place-items-center rounded-full bg-(--pill) text-foreground"
                >
                  <X className="h-3.5 w-3.5" />
                </button>
              </div>

              <label
                htmlFor="kw-camera-input"
                className="flex w-full cursor-pointer items-center gap-3.5 rounded-[18px] px-3 py-3 text-left transition-colors hover:bg-(--pill)/60 active:scale-98"
              >
                <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-primary text-primary-foreground">
                  <Camera className="h-5 w-5" strokeWidth={2} />
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block text-sm font-semibold text-foreground">ถ่ายภาพ</span>
                  <span className="block text-xs text-muted-foreground">เปิดกล้องหลังเพื่อถ่ายจานอาหาร</span>
                </span>
              </label>

              <div className="mx-3 h-px bg-border/60" />

              <label
                htmlFor="kw-gallery-input"
                className="flex w-full cursor-pointer items-center gap-3.5 rounded-[18px] px-3 py-3 text-left transition-colors hover:bg-(--pill)/60 active:scale-98"
              >
                <span className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-(--pill) text-foreground">
                  <ImageIcon className="h-5 w-5" strokeWidth={2} />
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block text-sm font-semibold text-foreground">เลือกจากคลังรูปภาพ</span>
                  <span className="block text-xs text-muted-foreground">เลือกรูปอาหารที่มีอยู่แล้วในเครื่อง</span>
                </span>
              </label>
            </div>

            <button
              type="button"
              onClick={() => setCaptureSheetOpen(false)}
              className="h-12 w-full cursor-pointer rounded-full border border-border bg-card text-sm font-semibold text-foreground shadow-lg"
            >
              ยกเลิก
            </button>
          </div>
        </div>
      )}
      {toastMsg && (
        <div
          role="status"
          aria-live="polite"
          className="liquid-glass-dock pointer-events-none fixed bottom-24 left-1/2 z-50 max-w-[calc(100vw-32px)] -translate-x-1/2 truncate whitespace-nowrap rounded-full px-4 py-2.5 text-xs font-semibold text-foreground"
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
