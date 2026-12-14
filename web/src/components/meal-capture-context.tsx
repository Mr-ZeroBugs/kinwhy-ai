"use client";

import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { Camera as CapCamera, CameraResultType, CameraSource } from "@capacitor/camera";
import { Capacitor } from "@capacitor/core";
import { Camera, Image as ImageIcon } from "lucide-react";
import { useAuth } from "@/components/auth-provider";
import { useLanguage } from "@/components/language-provider";
import {
  WebBleCameraClient,
  isWebBluetoothSupported,
  type BleConnectionState,
} from "@/lib/ble";
import { buildBleOverviewSnapshot, thaiDateYmd } from "@/lib/ble-overview";
import { isNativeOnnxAvailable } from "@/lib/native-onnx";
import { DEFAULT_PROFILE, thaiDateKey, type ProfileId } from "@/lib/plate";
import { mealHref } from "@/lib/routes";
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
import { useKinWhyData } from "@/lib/use-kinwhy-meals";

export type DeviceState = "off" | "connecting" | "live";

const OFFLINE_GAP_MS = 5 * 60 * 1000;
const BURST_WINDOW_MS = 20 * 1000;
const MANUAL_CAP_SUPPRESS_MS = 15 * 1000;

interface CaptureBlobOptions {
  source?: "web" | "wearable";
  createdAt?: number;
  capturedRange?: { from: number; to: number };
  needsDateConfirm?: boolean;
  blePhotoId?: number;
  bleCrc32?: string;
  onPersisted?: () => void;
}

interface MealCaptureContextValue {
  triggerCapture: () => void;
  captureBlob: (
    fileOrBlob: Blob,
    options?: CaptureBlobOptions,
  ) => Promise<void>;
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
  const {
    meals,
    profileId,
    loading: mealsLoading,
    loadFailed: mealsLoadFailed,
    reload: reloadMeals,
  } = useKinWhyData();
  const { t } = useLanguage();
  const tRef = useRef(t);
  useEffect(() => {
    tRef.current = t;
  }, [t]);
  const cameraRef = useRef<HTMLInputElement | null>(null);
  const galleryRef = useRef<HTMLInputElement | null>(null);
  const sseRef = useRef<EventSource | null>(null);
  const bleRef = useRef<WebBleCameraClient | null>(null);
  const seenEventsRef = useRef<Set<string>>(new Set());
  const toastTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const prevBleStateRef = useRef<BleConnectionState>("disconnected");
  const prevDeviceStateRef = useRef<DeviceState>("off");
  const offlineWindowStartRef = useRef<number | null>(null);
  const connectedAtRef = useRef<number | null>(null);
  const lastBurstPhotoAtRef = useRef<number | null>(null);
  const lastManualCapAtRef = useRef<number | null>(null);
  const explicitOfflineBatchRef = useRef(false);
  const inFlightBleAckRef = useRef<Set<string>>(new Set());
  const prevUserIdRef = useRef<string | null>(user?.id ?? null);
  const activeUserIdRef = useRef<string | null>(user?.id ?? null);
  activeUserIdRef.current = user?.id ?? null;
  const lastSentEpochRef = useRef<number>(-1);
  const lastSentSigRef = useRef<string>("");
  const lastSentDayRef = useRef<number>(0);
  const overviewSyncSeqRef = useRef<number>(0);
  const [dayTick, setDayTick] = useState(0);

  const [status, setStatus] = useState<ModelStatus>(() => modelStatus());
  const [deviceState, setDeviceState] = useState<DeviceState>("off");
  const [bleSupported, setBleSupported] = useState(false);
  const [bleState, setBleState] = useState<BleConnectionState>("disconnected");
  const [bleDeviceName, setBleDeviceName] = useState<string | null>(null);
  const [bleReceivedBytes, setBleReceivedBytes] = useState(0);
  const [toastMsg, setToastMsg] = useState<string | null>(null);
  const [captureSheetOpen, setCaptureSheetOpen] = useState(false);
  const [isNativeCap, setIsNativeCap] = useState(false);

  const notify = useCallback((msg: string) => {
    if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
    setToastMsg(msg);
    toastTimerRef.current = setTimeout(() => {
      setToastMsg(null);
      toastTimerRef.current = null;
    }, 3200);
  }, []);

  const notifyRef = useRef(notify);
  useEffect(() => {
    notifyRef.current = notify;
  }, [notify]);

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
          error: tRef.current(
            `โมเดลทำงานไม่สำเร็จ (${msg}) ลองอีกครั้ง`,
            `Model failed (${msg}). Please try again.`,
          ),
        });
      }
    },
    [user],
  );

  const captureBlob = useCallback(
    async (fileOrBlob: Blob, options?: CaptureBlobOptions) => {
      let shrunk: { blob: Blob; width: number; height: number };
      try {
        shrunk = await shrinkPhoto(fileOrBlob);
      } catch {
        notify(tRef.current("เปิดรูปนี้ไม่ได้ ลองเลือกรูปอื่นครับ", "Could not open this photo. Please choose another."));
        return;
      }

      const meal: StoredMeal = {
        id: newMealId(),
        createdAt: options?.createdAt ?? Date.now(),
        photoBlob: shrunk.blob,
        width: shrunk.width,
        height: shrunk.height,
        status: "analyzing",
        isFood: false,
        mealType: "main_meal",
        mealWeight: 1.0,
        ratio: { veg: 0, carb: 0, protein: 0 },
        source: options?.source ?? "web",
        ownerUserId: user?.id ?? null,
        ...(options?.capturedRange ? { capturedRange: options.capturedRange } : {}),
        ...(options?.needsDateConfirm ? { needsDateConfirm: true } : {}),
        ...(options?.blePhotoId !== undefined ? { blePhotoId: options.blePhotoId } : {}),
        ...(options?.bleCrc32 ? { bleCrc32: options.bleCrc32 } : {}),
      };
      await putLocalMeal(meal);
      options?.onPersisted?.();
      router.push(mealHref(meal.id));
      void runAnalysis(meal);
    },
    [notify, router, runAnalysis, user],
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
    prevDeviceStateRef.current = "off";
    setDeviceState("off");
    setPref("liveWearable", false);
  }, []);

  const connectLive = useCallback(() => {
    const cfg = cloudConfig();
    if (!cfg.url) {
      notify(tRef.current("กรุณาตั้งค่า Cloud API URL ในหน้าตั้งค่าก่อนครับ", "Please configure Cloud API URL in Settings first."));
      return;
    }
    if (sseRef.current) {
      sseRef.current.close();
      sseRef.current = null;
    }
    setPref("liveWearable", true);
    prevDeviceStateRef.current = "connecting";
    setDeviceState("connecting");

    const qs = cfg.accessCode ? `?code=${encodeURIComponent(cfg.accessCode)}` : "";
    const es = new EventSource(`${cfg.url}/api/device/stream${qs}`);
    sseRef.current = es;

    es.onopen = () => {
      const wasLive = prevDeviceStateRef.current === "live";
      prevDeviceStateRef.current = "live";
      setDeviceState("live");
      if (!wasLive) {
        notify(tRef.current("เชื่อมต่อสตรีม Wi-Fi Cloud แล้ว", "Connected to Wi-Fi Cloud stream"));
      }
    };
    es.onerror = () => {
      prevDeviceStateRef.current = "connecting";
      setDeviceState("connecting");
    };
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
          ownerUserId: user?.id ?? null,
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
        router.push(mealHref(meal.id));
        notify(tRef.current("รับภาพจากกล้องห้อยคอแล้ว", "Photo received from wearable camera"));
      } catch {
        /* ignore malformed SSE payload */
      }
    });
  }, [notify, router, user]);

  useEffect(() => {
    setIsNativeCap(Capacitor.isNativePlatform());
    setBleSupported(isWebBluetoothSupported());
    bleRef.current = new WebBleCameraClient({
      onState: (nextState, name) => {
        const wasLive =
          prevBleStateRef.current === "connected" || prevBleStateRef.current === "receiving";
        prevBleStateRef.current = nextState;
        setBleState(nextState);
        if (name !== undefined) setBleDeviceName(name ?? null);
        if (nextState !== "receiving") setBleReceivedBytes(0);

        if (!wasLive && nextState === "connected") {
          const nowTs = Date.now();
          const prevSeen = getPref<number | null>("lastBleSeenAt", null);
          offlineWindowStartRef.current = prevSeen;
          connectedAtRef.current = nowTs;
          lastBurstPhotoAtRef.current = null;
          explicitOfflineBatchRef.current = false;
          setPref("lastBleSeenAt", nowTs);
          notifyRef.current(
            tRef.current(
              `เชื่อมต่อ ${name || "กล้องห้อยคอ"} แล้ว`,
              `Connected to ${name || "wearable camera"}`,
            ),
          );
        } else if (wasLive && nextState === "disconnected") {
          setPref("lastBleSeenAt", Date.now());
          explicitOfflineBatchRef.current = false;
          notifyRef.current(tRef.current("ตัดการเชื่อมต่อกล้องห้อยคอแล้ว", "Wearable camera disconnected"));
        }
      },
      onProgress: (bytes) => setBleReceivedBytes(bytes),
      onCtrlMessage: (msg) => {
        const upper = msg.trim().toUpperCase();
        if (upper === "SYNC_START" || upper === "OFFLINE" || upper === "BATCH") {
          explicitOfflineBatchRef.current = true;
        } else if (upper === "SYNC_END" || upper === "LIVE") {
          explicitOfflineBatchRef.current = false;
        }
      },
      onPhoto: (blob, meta) => {
        const nowTs = Date.now();
        setPref("lastBleSeenAt", nowTs);

        if (meta && meta.photoId > 0) {
          const ackKey = `${meta.photoId}:${meta.crc32Hex}`;
          if (inFlightBleAckRef.current.has(ackKey)) {
            return;
          }
          const acked = getPref<string[]>("bleAckedPhotos", []);
          if (acked.includes(ackKey)) {
            void bleRef.current?.sendAck(meta.photoId, meta.crc32Hex);
            return;
          }
          inFlightBleAckRef.current.add(ackKey);

          let createdAt = nowTs;
          let capturedRange: { from: number; to: number } | undefined;
          let needsDateConfirm = false;

          if (meta.timeKind === 0 && meta.fromUtc > 0) {
            createdAt = meta.fromUtc * 1000;
          } else if (meta.timeKind === 1 && meta.fromUtc > 0 && meta.toUtc >= meta.fromUtc) {
            capturedRange = { from: meta.fromUtc * 1000, to: meta.toUtc * 1000 };
            createdAt = capturedRange.to;
            needsDateConfirm = thaiDateKey(capturedRange.from) !== thaiDateKey(capturedRange.to);
          } else {
            const winStart = offlineWindowStartRef.current;
            if (winStart !== null && winStart <= nowTs) {
              capturedRange = { from: winStart, to: nowTs };
            }
            needsDateConfirm = winStart === null || thaiDateKey(winStart) !== thaiDateKey(nowTs);
          }

          notifyRef.current(
            needsDateConfirm
              ? tRef.current(
                  "รับภาพซิงก์แล้ว (รอช่วยยืนยันวันในหน้าประวัติ)",
                  "Synced photo received (confirm date in History)",
                )
              : tRef.current("รับภาพจากกล้องห้อยคอแล้ว กำลังวิเคราะห์...", "Photo received — analyzing..."),
          );

          void captureBlobRef.current(blob, {
            source: "wearable",
            createdAt,
            capturedRange,
            needsDateConfirm,
            blePhotoId: meta.photoId,
            bleCrc32: meta.crc32Hex,
            onPersisted: () => {
              const cur = getPref<string[]>("bleAckedPhotos", []);
              if (!cur.includes(ackKey)) {
                setPref("bleAckedPhotos", [...cur, ackKey].slice(-500));
              }
              void bleRef.current?.sendAck(meta.photoId, meta.crc32Hex);
            },
          }).finally(() => {
            inFlightBleAckRef.current.delete(ackKey);
          });
          return;
        }

        // Legacy v1 heuristic fallback (firmware without 0xFFFE metadata header)
        const winStart = offlineWindowStartRef.current;
        const winEnd = connectedAtRef.current;
        let capturedRange: { from: number; to: number } | undefined;
        let needsDateConfirm = false;
        if (winStart !== null && winEnd !== null && winEnd - winStart >= OFFLINE_GAP_MS) {
          const manualSuppress =
            lastManualCapAtRef.current !== null &&
            nowTs - lastManualCapAtRef.current <= MANUAL_CAP_SUPPRESS_MS;
          const withinBurst =
            nowTs - winEnd <= BURST_WINDOW_MS ||
            (lastBurstPhotoAtRef.current !== null &&
              nowTs - lastBurstPhotoAtRef.current <= BURST_WINDOW_MS);
          if (explicitOfflineBatchRef.current || (!manualSuppress && withinBurst)) {
            capturedRange = { from: winStart, to: winEnd };
            lastBurstPhotoAtRef.current = nowTs;
            needsDateConfirm = thaiDateKey(winStart) !== thaiDateKey(winEnd);
          }
        }
        notifyRef.current(tRef.current("รับภาพจากกล้องห้อยคอแล้ว กำลังวิเคราะห์...", "Photo received — analyzing..."));
        void captureBlobRef.current(blob, { source: "wearable", capturedRange, needsDateConfirm });
      },
      onError: (msg) => notifyRef.current(msg),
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
    let warmupTimer: ReturnType<typeof setTimeout> | null = null;
    if (cfg.mode === "local" || !cfg.url) {
      loadModel().catch(() => {});
    } else if (isNativeOnnxAvailable()) {
      // Pre-warm bundled Android Native ONNX in background so offline/timeout fallback is instant.
      warmupTimer = setTimeout(() => {
        loadModel().catch(() => {});
      }, 1500);
    }

    return () => {
      unsub();
      if (warmupTimer) clearTimeout(warmupTimer);
      void bleRef.current?.disconnect();
    };
  }, []);

  useEffect(() => {
    const cfg = cloudConfig();
    if (getPref("liveWearable", false) && cfg.url) {
      connectLive();
    }
    return () => {
      if (sseRef.current) {
        sseRef.current.close();
        sseRef.current = null;
      }
    };
  }, [connectLive]);

  // Disconnect BLE when switching accounts while connected so old/new accounts never mix on the device.
  useEffect(() => {
    const nextUid = user?.id ?? null;
    if (prevUserIdRef.current !== nextUid) {
      prevUserIdRef.current = nextUid;
      lastSentEpochRef.current = -1;
      lastSentSigRef.current = "";
      lastSentDayRef.current = 0;
      overviewSyncSeqRef.current += 1;
      if (bleState === "connected" || bleState === "receiving") {
        void bleRef.current?.disconnect();
        notifyRef.current(
          tRef.current(
            "เปลี่ยนบัญชีแล้ว ตัดการเชื่อมต่อกล้องชั่วคราว กรุณาเชื่อมใหม่",
            "Account switched — camera disconnected. Please reconnect.",
          ),
        );
      }
    }
  }, [bleState, user]);

  // Send OV + WK on every new BLE connect and whenever meals, dates, profile, or Thai calendar day change.
  useEffect(() => {
    if (bleState !== "connected" && bleState !== "receiving") {
      if (bleState === "disconnected") {
        lastSentEpochRef.current = -1;
        lastSentSigRef.current = "";
        lastSentDayRef.current = 0;
      }
      return;
    }

    if (mealsLoading) return;

    if (mealsLoadFailed) {
      const retryTimer = setTimeout(() => {
        void reloadMeals();
      }, 3000);
      return () => clearTimeout(retryTimer);
    }

    const client = bleRef.current;
    if (!client) return;
    const epoch = client.getConnectionEpoch();
    const snapshot = buildBleOverviewSnapshot(meals, profileId, Date.now());
    const needsConnectSend = epoch !== lastSentEpochRef.current;
    const needsDataUpdate = snapshot.signature !== lastSentSigRef.current;
    if (!needsConnectSend && !needsDataUpdate) return;

    const seq = ++overviewSyncSeqRef.current;
    const capturedUid = user?.id ?? null;
    void client
      .sendOverview(snapshot.summary, snapshot.endDate, snapshot.days)
      .then((ok) => {
        if (!ok) return;
        if (
          seq !== overviewSyncSeqRef.current ||
          epoch !== client.getConnectionEpoch() ||
          capturedUid !== activeUserIdRef.current
        ) {
          return;
        }
        lastSentEpochRef.current = epoch;
        lastSentSigRef.current = snapshot.signature;
        lastSentDayRef.current = snapshot.endDate;
      });
  }, [bleState, dayTick, meals, mealsLoadFailed, mealsLoading, profileId, reloadMeals, user]);

  // Re-evaluate Thai calendar day every minute while connected so midnight rollover updates WK + OV.
  useEffect(() => {
    if (bleState !== "connected" && bleState !== "receiving") return;
    const timer = setInterval(() => {
      const todayYmd = thaiDateYmd(Date.now());
      if (lastSentDayRef.current > 0 && todayYmd !== lastSentDayRef.current) {
        setDayTick((n) => n + 1);
      }
    }, 60_000);
    return () => clearInterval(timer);
  }, [bleState]);

  const connectBle = useCallback(async () => {
    await bleRef.current?.connect();
  }, []);

  const disconnectBle = useCallback(async () => {
    await bleRef.current?.disconnect();
  }, []);

  const triggerBleCapture = useCallback(async () => {
    lastManualCapAtRef.current = Date.now();
    explicitOfflineBatchRef.current = false;
    await bleRef.current?.triggerCapture();
  }, []);

  useEffect(() => {
    if (!captureSheetOpen) return;
    const onHwBack = (ev: Event) => {
      ev.preventDefault();
      setCaptureSheetOpen(false);
    };
    window.addEventListener("kinwhy:hardware-back", onHwBack);
    return () => window.removeEventListener("kinwhy:hardware-back", onHwBack);
  }, [captureSheetOpen]);

  const pickNativePhoto = useCallback(
    async (source: CameraSource) => {
      setCaptureSheetOpen(false);
      try {
        const photo = await CapCamera.getPhoto({
          source,
          resultType: CameraResultType.Uri,
          width: 1280,
          height: 1280,
          quality: 85,
          correctOrientation: true,
        });
        if (!photo.webPath) return;
        const res = await fetch(photo.webPath);
        if (!res.ok) throw new Error(tRef.current("ไม่สามารถอ่านไฟล์ภาพที่เลือกได้", "Could not read selected photo"));
        const blob = await res.blob();
        await captureBlob(blob, { source: "web" });
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        if (!/cancel|dismiss|no image/i.test(msg)) {
          notify(
            tRef.current(
              "เปิดกล้องหรือคลังรูปภาพไม่สำเร็จ กรุณาตรวจสอบสิทธิ์ของแอป",
              "Could not open camera or photo library. Please check app permissions.",
            ),
          );
        }
      }
    },
    [captureBlob, notify],
  );

  const handleFileChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0];
    e.target.value = "";
    setCaptureSheetOpen(false);
    if (f) void captureBlob(f, { source: "web" });
  };

  const handleCaptureTrigger = useCallback(() => {
    const isAndroid =
      typeof navigator !== "undefined" && /Android/i.test(navigator.userAgent);
    if (isNativeCap || isAndroid) {
      setCaptureSheetOpen(true);
      return;
    }
    galleryRef.current?.click();
  }, [isNativeCap]);

  return (
    <MealCaptureContext.Provider
      value={{
        triggerCapture: handleCaptureTrigger,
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
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-4 pb-[max(20px,env(safe-area-inset-bottom))] backdrop-blur-[2px]"
          role="dialog"
          aria-modal="true"
          aria-label={t("เพิ่มมื้ออาหาร", "Add meal")}
          onClick={() => setCaptureSheetOpen(false)}
        >
          <div
            className="liquid-glass-dock w-full max-w-[340px] overflow-hidden rounded-[24px] p-1.5 backdrop-blur-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            {isNativeCap ? (
              <>
                <button
                  type="button"
                  onClick={() => void pickNativePhoto(CameraSource.Camera)}
                  className="flex w-full cursor-pointer items-center justify-between rounded-[18px] px-4 py-3.5 text-[15px] font-medium text-foreground transition-colors active:bg-foreground/10"
                >
                  <span>{t("ถ่ายภาพ", "Take photo")}</span>
                  <Camera className="h-[19px] w-[19px] text-foreground/85" strokeWidth={1.8} />
                </button>

                <div className="mx-4 h-px bg-foreground/10" />

                <button
                  type="button"
                  onClick={() => void pickNativePhoto(CameraSource.Photos)}
                  className="flex w-full cursor-pointer items-center justify-between rounded-[18px] px-4 py-3.5 text-[15px] font-medium text-foreground transition-colors active:bg-foreground/10"
                >
                  <span>{t("เลือกจากคลังรูปภาพ", "Choose from library")}</span>
                  <ImageIcon className="h-[19px] w-[19px] text-foreground/85" strokeWidth={1.8} />
                </button>
              </>
            ) : (
              <>
                <label
                  htmlFor="kw-camera-input"
                  className="flex w-full cursor-pointer items-center justify-between rounded-[18px] px-4 py-3.5 text-[15px] font-medium text-foreground transition-colors active:bg-foreground/10"
                >
                  <span>{t("ถ่ายภาพ", "Take photo")}</span>
                  <Camera className="h-[19px] w-[19px] text-foreground/85" strokeWidth={1.8} />
                </label>

                <div className="mx-4 h-px bg-foreground/10" />

                <label
                  htmlFor="kw-gallery-input"
                  className="flex w-full cursor-pointer items-center justify-between rounded-[18px] px-4 py-3.5 text-[15px] font-medium text-foreground transition-colors active:bg-foreground/10"
                >
                  <span>{t("เลือกจากคลังรูปภาพ", "Choose from library")}</span>
                  <ImageIcon className="h-[19px] w-[19px] text-foreground/85" strokeWidth={1.8} />
                </label>
              </>
            )}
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
