// Client-side hybrid inference: Cloud (fp32 + parallel decision) with On-Device Native ONNX / WASM (v8_fp16) fallback.
import {
  isNativeOnnxAvailable,
  nativeOnnxAnalyze,
  nativeOnnxWarmup,
} from "./native-onnx";
import {
  DEFAULT_PROFILE,
  advice,
  detectedFromClassAreas,
  isFood,
  plateArea,
  scoreRatio,
  type MealType,
  type PlateReading,
  type ProfileId,
} from "./plate";
import { getPref, setPref } from "./store";

export interface ModelStatus {
  state: "idle" | "loading" | "ready" | "error";
  loaded: number;
  total: number;
  threads: number;
  version?: string;
  message?: string;
}

export interface CloudConfig {
  url: string;
  accessCode: string;
  mode: "auto" | "local";
}

export interface AnalyzeOutput {
  isFood: boolean;
  plate: PlateReading;
  advice: string[];
  classAreas: Record<string, number>;
  detected: { name: string; pct: number }[];
  overlay: Blob | null;
  model: string;
  ms: number;
  mealType: MealType;
  mealWeight: number;
  via: "cloud" | "local";
}

export const GROUP_RGB: Record<string, [number, number, number]> = {
  rice: [217, 119, 6],
  other_starch: [217, 119, 6],
  sweets: [217, 119, 6],
  animal_protein: [225, 29, 72],
  egg: [225, 29, 72],
  plant_protein: [225, 29, 72],
  vegetable: [16, 185, 129],
  fruit: [124, 58, 237],
  mixed_dish: [176, 112, 40],
  liquid: [60, 140, 203],
};

interface WorkerMeta {
  version: string;
  classes: string[];
}

interface WorkerResultMsg {
  type: "result";
  id: number;
  classAreas: Record<string, number>;
  foodProb: number;
  labels: Uint8Array;
  width: number;
  height: number;
  ms: number;
}

let worker: Worker | null = null;
let ready: Promise<void> | null = null;
let meta: WorkerMeta | null = null;
let nextId = 1;
let cloudBackoffUntil = 0;
const pending = new Map<number, { resolve: (m: WorkerResultMsg) => void; reject: (e: Error) => void }>();
const status: ModelStatus = { state: "idle", loaded: 0, total: 0, threads: 1 };
const statusListeners = new Set<(s: ModelStatus) => void>();

export const modelStatus = (): ModelStatus => ({ ...status });
export const onModelStatus = (listener: (s: ModelStatus) => void): (() => void) => {
  statusListeners.add(listener);
  return () => statusListeners.delete(listener);
};

function setStatus(patch: Partial<ModelStatus>) {
  Object.assign(status, patch);
  const snap = modelStatus();
  statusListeners.forEach((l) => l(snap));
}

export function loadModel(): Promise<void> {
  if (typeof window === "undefined") return Promise.resolve();
  if (ready) return ready;

  if (isNativeOnnxAvailable()) {
    setStatus({ state: "loading", message: undefined });
    ready = nativeOnnxWarmup()
      .then((res) => {
        setStatus({
          state: "ready",
          threads: 4,
          version: res.version || "v8",
        });
      })
      .catch((err) => {
        const message = err instanceof Error ? err.message : String(err);
        setStatus({ state: "error", message });
        ready = null;
        throw err;
      });
    return ready;
  }

  setStatus({ state: "loading", message: undefined });
  worker = new Worker("/segmenter.worker.js");
  ready = new Promise<void>((resolve, reject) => {
    if (!worker) {
      reject(new Error("Web Worker ไม่พร้อมใช้งาน"));
      return;
    }
    worker.onmessage = ({ data: m }) => {
      if (m.type === "progress") {
        setStatus({ loaded: m.loaded || 0, total: m.total || 0 });
      } else if (m.type === "ready") {
        meta = m.meta as WorkerMeta;
        setStatus({ state: "ready", threads: m.threads || 1, version: meta.version });
        resolve();
      } else if (m.type === "result") {
        pending.get(m.id)?.resolve(m as WorkerResultMsg);
        pending.delete(m.id);
      } else if (m.type === "error") {
        const err = new Error(String(m.message || "เกิดข้อผิดพลาดในโมเดล"));
        if (m.id && pending.has(m.id)) {
          pending.get(m.id)!.reject(err);
          pending.delete(m.id);
        } else {
          setStatus({ state: "error", message: err.message });
          ready = null;
          reject(err);
        }
      }
    };
    worker.onerror = (ev) => {
      const err = new Error(ev.message || "โหลด Web Worker ไม่สำเร็จ");
      setStatus({ state: "error", message: err.message });
      ready = null;
      reject(err);
    };
    worker.postMessage({ type: "init" });
  });
  return ready;
}

async function canvasToBlob(canvas: OffscreenCanvas | HTMLCanvasElement, type: string, quality?: number): Promise<Blob> {
  if ("convertToBlob" in canvas) {
    return canvas.convertToBlob({ type, quality });
  }
  return new Promise<Blob>((resolve, reject) => {
    (canvas as HTMLCanvasElement).toBlob(
      (b) => (b ? resolve(b) : reject(new Error("แปลงภาพไม่สำเร็จ"))),
      type,
      quality,
    );
  });
}

function makeCanvas(w: number, h: number): OffscreenCanvas | HTMLCanvasElement {
  if (typeof OffscreenCanvas !== "undefined") {
    return new OffscreenCanvas(w, h);
  }
  const c = document.createElement("canvas");
  c.width = w;
  c.height = h;
  return c;
}

function loadHtmlImage(file: Blob): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      URL.revokeObjectURL(url);
      resolve(img);
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      reject(new Error("โหลดรูปภาพไม่สำเร็จ"));
    };
    img.src = url;
  });
}

/** Downscale a photo (longest side 1280, JPEG 0.85) with EXIF orientation applied. */
export async function shrinkPhoto(file: Blob): Promise<{ blob: Blob; width: number; height: number }> {
  let bmp: ImageBitmap | null = null;
  try {
    if (typeof createImageBitmap === "function") {
      try {
        bmp = await createImageBitmap(file, { imageOrientation: "from-image" });
      } catch {
        bmp = await createImageBitmap(file);
      }
    }
  } catch {
    bmp = null;
  }

  if (bmp) {
    try {
      const s = Math.min(1, 1280 / Math.max(bmp.width, bmp.height));
      const w = Math.max(1, Math.round(bmp.width * s));
      const h = Math.max(1, Math.round(bmp.height * s));
      const c = makeCanvas(w, h);
      const ctx = c.getContext("2d") as CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D | null;
      ctx?.drawImage(bmp, 0, 0, w, h);
      return { blob: await canvasToBlob(c, "image/jpeg", 0.85), width: w, height: h };
    } finally {
      bmp.close();
    }
  }

  const img = await loadHtmlImage(file);
  const srcW = img.naturalWidth || img.width;
  const srcH = img.naturalHeight || img.height;
  const s = Math.min(1, 1280 / Math.max(srcW, srcH, 1));
  const w = Math.max(1, Math.round(srcW * s));
  const h = Math.max(1, Math.round(srcH * s));
  const c = document.createElement("canvas");
  c.width = w;
  c.height = h;
  const ctx = c.getContext("2d");
  ctx?.drawImage(img, 0, 0, w, h);
  return { blob: await canvasToBlob(c, "image/jpeg", 0.85), width: w, height: h };
}

export function cloudConfig(): CloudConfig {
  const defaultUrl = process.env.NEXT_PUBLIC_CLOUD_API_URL || "";
  const defaultCode = process.env.NEXT_PUBLIC_CLOUD_ACCESS_CODE || "";
  const url = String(getPref("cloudUrl", defaultUrl) || "").trim().replace(/\/+$/, "");
  const accessCode = String(getPref("cloudCode", defaultCode) || "").trim();
  const mode = getPref<string>("inferMode", "auto") === "local" ? "local" : "auto";
  return { url, accessCode, mode };
}

export function setCloudConfig(next: Partial<CloudConfig>): void {
  if (next.url !== undefined) setPref("cloudUrl", String(next.url).trim().replace(/\/+$/, ""));
  if (next.accessCode !== undefined) setPref("cloudCode", String(next.accessCode).trim());
  if (next.mode !== undefined) setPref("inferMode", next.mode === "local" ? "local" : "auto");
}

export function b64ToBlob(b64: string, mime = "image/png"): Blob {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new Blob([bytes], { type: mime });
}

function blobToBase64(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      const res = typeof reader.result === "string" ? reader.result : "";
      const idx = res.indexOf("base64,");
      resolve(idx >= 0 ? res.slice(idx + 7) : res);
    };
    reader.onerror = () => reject(new Error("อ่านไฟล์ภาพไม่สำเร็จ"));
    reader.readAsDataURL(blob);
  });
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function formatServerResult(data: any, profileId: ProfileId = DEFAULT_PROFILE): AnalyzeOutput {
  const p211 = data?.plate?.plate_211 || {
    ratio: { veg: 0, carb: 0, protein: 0 },
    score: null,
    food_coverage: 0,
    liquid_coverage: 0,
    fruit_pct: 0,
  };
  const ratio = p211.ratio || { veg: 0, carb: 0, protein: 0 };
  const food = Boolean(data?.is_food);
  const hasScore = p211.score !== null && p211.score !== undefined;
  const plate: PlateReading = {
    foodCoverage: p211.food_coverage ?? data?.plate?.food_coverage ?? 0,
    liquidCoverage: p211.liquid_coverage ?? data?.plate?.liquid_coverage ?? 0,
    fruitPct: p211.fruit_pct ?? 0,
    ratio,
    score: hasScore ? scoreRatio(ratio, profileId) : null,
    profile: profileId,
    target: p211.target || { veg: 50, carb: 25, protein: 25 },
  };
  const rawAreas = data?.class_areas;
  const classAreas: Record<string, number> =
    rawAreas && typeof rawAreas === "object" ? { ...rawAreas } : {};
  if (Object.keys(classAreas).length === 0 && Array.isArray(data?.detected_classes)) {
    for (const entry of data.detected_classes) {
      if (entry && typeof entry.class === "string" && entry.pct_of_image !== undefined) {
        classAreas[entry.class] = Number(entry.pct_of_image) / 100;
      }
    }
  }
  const detected = detectedFromClassAreas(classAreas);

  const mtRaw = String(data?.meal_type || "main_meal");
  const mealType: MealType = mtRaw === "snack" || mtRaw === "drink" ? mtRaw : "main_meal";

  return {
    isFood: food,
    plate,
    advice: food ? advice(plate, profileId) : [],
    classAreas,
    detected,
    overlay: data?.overlay_png_b64 ? b64ToBlob(data.overlay_png_b64, "image/png") : null,
    model: data?.model_version || data?.seg?.model || "cloud-fp32",
    ms: Number(data?.ms ?? 0),
    mealType,
    mealWeight: Number(data?.meal_weight ?? (mealType === "main_meal" ? 1.0 : 0.35)),
    via: "cloud",
  };
}

export async function analyzeViaCloud(
  blob: Blob,
  cfg: CloudConfig = cloudConfig(),
  profileId: ProfileId = DEFAULT_PROFILE,
  timeoutMs: number = isNativeOnnxAvailable() ? 4500 : 10000,
): Promise<AnalyzeOutput> {
  if (!cfg.url) throw new Error("ยังไม่ได้ตั้งค่า Cloud URL");
  const fd = new FormData();
  fd.append("image", blob, "meal.jpg");
  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), timeoutMs);
  try {
    const headers: Record<string, string> = cfg.accessCode ? { "X-Access-Code": cfg.accessCode } : {};
    const res = await fetch(`${cfg.url}/api/analyze-image?source=web`, {
      method: "POST",
      body: fd,
      headers,
      signal: ac.signal,
    });
    if (!res.ok) throw new Error(`Cloud ตอบกลับ ${res.status}`);
    const json = await res.json();
    return formatServerResult(json, profileId);
  } finally {
    clearTimeout(timer);
  }
}

async function overlayBlob(labels: Uint8Array, w: number, h: number, classes: string[]): Promise<Blob | null> {
  const img = new ImageData(w, h);
  for (let i = 0; i < labels.length; i++) {
    const col = GROUP_RGB[classes[labels[i]]];
    if (!col) continue;
    img.data[i * 4] = col[0];
    img.data[i * 4 + 1] = col[1];
    img.data[i * 4 + 2] = col[2];
    img.data[i * 4 + 3] = 255;
  }
  const small = makeCanvas(w, h);
  const sctx = small.getContext("2d") as CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D | null;
  sctx?.putImageData(img, 0, 0);
  const big = makeCanvas(w * 4, h * 4);
  const bctx = big.getContext("2d") as CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D | null;
  if (bctx) {
    bctx.imageSmoothingQuality = "high";
    bctx.drawImage(small, 0, 0, w * 4, h * 4);
  }
  return canvasToBlob(big, "image/png");
}

/** Hybrid inference: Cloud (fp32 + Decision Layer) when configured & online, with On-Device Native ONNX / WASM fallback. */
export async function analyze(blob: Blob, profileId: ProfileId = DEFAULT_PROFILE): Promise<AnalyzeOutput> {
  const cfg = cloudConfig();
  const hasNative = isNativeOnnxAvailable();
  const shouldTryCloud =
    cfg.mode === "auto" &&
    Boolean(cfg.url) &&
    typeof navigator !== "undefined" &&
    navigator.onLine &&
    (!hasNative || Date.now() >= cloudBackoffUntil);

  if (shouldTryCloud) {
    try {
      const out = await analyzeViaCloud(blob, cfg, profileId);
      cloudBackoffUntil = 0;
      return out;
    } catch {
      if (hasNative) {
        cloudBackoffUntil = Date.now() + 60_000;
      }
      /* Cloud unavailable or timed out: fall back cleanly to on-device inference */
    }
  }

  if (isNativeOnnxAvailable()) {
    const imageBase64 = await blobToBase64(blob);
    const out = await nativeOnnxAnalyze(imageBase64);
    const version = out.modelVersion || "v8";
    setStatus({ state: "ready", threads: 4, version });

    const plate = plateArea(out.classAreas, profileId);
    const food = isFood(plate, out.foodProb);
    const detected = detectedFromClassAreas(out.classAreas);

    return {
      isFood: food,
      plate,
      advice: food ? advice(plate, profileId) : [],
      classAreas: out.classAreas,
      detected,
      overlay:
        food && out.overlayPngBase64
          ? b64ToBlob(out.overlayPngBase64, "image/png")
          : null,
      model: out.provider ? `${version}-${out.provider}` : version,
      ms: Math.round(out.ms),
      mealType: "main_meal",
      mealWeight: 1.0,
      via: "local",
    };
  }

  await loadModel();
  if (!worker || !meta) throw new Error("โหลดโมเดลไม่สำเร็จ");
  const bitmap = await createImageBitmap(blob);
  const id = nextId++;
  const out = await new Promise<WorkerResultMsg>((resolve, reject) => {
    pending.set(id, { resolve, reject });
    worker!.postMessage({ type: "run", id, bitmap }, [bitmap]);
  });

  const plate = plateArea(out.classAreas, profileId);
  const food = isFood(plate, out.foodProb);
  const detected = detectedFromClassAreas(out.classAreas);

  return {
    isFood: food,
    plate,
    advice: food ? advice(plate, profileId) : [],
    classAreas: out.classAreas,
    detected,
    overlay: food ? await overlayBlob(out.labels, out.width, out.height, meta.classes) : null,
    model: meta.version || "v8",
    ms: Math.round(out.ms),
    mealType: "main_meal",
    mealWeight: 1.0,
    via: "local",
  };
}
