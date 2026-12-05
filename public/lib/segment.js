// Main-thread client for segmenter.worker.js: hybrid Cloud (fp32 + parallel decision) with On-Device WASM fallback.
import { advice, CLASS_NAMES_TH, isFood, plateArea } from './plate.js';
import { pref, setPref } from './store.js';

export const GROUP_RGB = {
  rice: [224, 154, 0], other_starch: [224, 154, 0], sweets: [224, 154, 0],
  animal_protein: [229, 72, 77], egg: [229, 72, 77], plant_protein: [229, 72, 77],
  vegetable: [34, 160, 90], fruit: [142, 78, 198], mixed_dish: [176, 112, 40], liquid: [60, 140, 203],
};

let worker = null, ready = null, meta = null, nextId = 1;
const pending = new Map();
const status = { state: 'idle', loaded: 0, total: 0, threads: 1 };
const statusListeners = new Set();
export const modelStatus = () => ({ ...status });
export const onModelStatus = (l) => (statusListeners.add(l), () => statusListeners.delete(l));
const setStatus = (p) => { Object.assign(status, p); statusListeners.forEach((l) => l(modelStatus())); };

export function loadModel() {
  if (ready) return ready;
  setStatus({ state: 'loading' });
  worker = new Worker(new URL('../segmenter.worker.js', import.meta.url));
  ready = new Promise((resolve, reject) => {
    worker.onmessage = ({ data: m }) => {
      if (m.type === 'progress') setStatus({ loaded: m.loaded, total: m.total });
      else if (m.type === 'ready') { meta = m.meta; setStatus({ state: 'ready', threads: m.threads, version: m.meta.version }); resolve(); }
      else if (m.type === 'result') { pending.get(m.id)?.resolve(m); pending.delete(m.id); }
      else if (m.type === 'error') {
        if (m.id && pending.has(m.id)) { pending.get(m.id).reject(new Error(m.message)); pending.delete(m.id); }
        else { setStatus({ state: 'error', message: m.message }); ready = null; reject(new Error(m.message)); }
      }
    };
    worker.postMessage({ type: 'init' });
  });
  return ready;
}

/** Downscale a photo for storage (longest side 1280, JPEG). Applies EXIF orientation. */
export async function shrinkPhoto(file) {
  const bmp = await createImageBitmap(file, { imageOrientation: 'from-image' });
  const s = Math.min(1, 1280 / Math.max(bmp.width, bmp.height));
  const w = Math.round(bmp.width * s), h = Math.round(bmp.height * s);
  const c = new OffscreenCanvas(w, h);
  c.getContext('2d').drawImage(bmp, 0, 0, w, h);
  bmp.close();
  return { blob: await c.convertToBlob({ type: 'image/jpeg', quality: 0.85 }), width: w, height: h };
}

export function cloudConfig() {
  const url = String(pref('cloudUrl', '') || '').trim().replace(/\/+$/, '');
  const accessCode = String(pref('cloudCode', '') || '').trim();
  const mode = pref('inferMode', 'auto') === 'local' ? 'local' : 'auto';
  return { url, accessCode, mode };
}

export function setCloudConfig({ url, accessCode, mode } = {}) {
  if (url !== undefined) setPref('cloudUrl', String(url).trim().replace(/\/+$/, ''));
  if (accessCode !== undefined) setPref('cloudCode', String(accessCode).trim());
  if (mode !== undefined) setPref('inferMode', mode === 'local' ? 'local' : 'auto');
}

export function b64ToBlob(b64, mime = 'image/png') {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new Blob([bytes], { type: mime });
}

export function formatServerResult(data) {
  const p211 = data.plate?.plate_211 || { ratio: { veg: 0, carb: 0, protein: 0 }, score: null, food_coverage: 0, liquid_coverage: 0, fruit_pct: 0 };
  const plate = {
    foodCoverage: p211.food_coverage ?? 0,
    liquidCoverage: p211.liquid_coverage ?? 0,
    fruitPct: p211.fruit_pct ?? 0,
    ratio: p211.ratio || { veg: 0, carb: 0, protein: 0 },
    score: p211.score ?? null,
  };
  const detected = Object.entries(data.class_areas || {})
    .filter(([k, v]) => k !== 'background' && v > 0.002)
    .sort((a, b) => b[1] - a[1])
    .map(([k, v]) => ({ name: CLASS_NAMES_TH[k] ?? k, pct: Math.round(v * 1000) / 10 }));
  return {
    isFood: Boolean(data.is_food),
    plate,
    advice: data.is_food ? (data.advice || advice(plate)) : [],
    detected,
    overlay: data.overlay_png_b64 ? b64ToBlob(data.overlay_png_b64, 'image/png') : null,
    model: data.model_version || 'cloud-fp32',
    ms: data.ms ?? 0,
    mealType: data.meal_type || 'main_meal',
    mealWeight: data.meal_weight ?? 1.0,
    decision: data.decision || null,
    via: 'cloud',
  };
}

export async function analyzeViaCloud(blob, cfg = cloudConfig()) {
  if (!cfg.url) throw new Error('ยังไม่ได้ตั้งค่า Cloud URL');
  const fd = new FormData();
  fd.append('image', blob, 'meal.jpg');
  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), 8000);
  try {
    const headers = cfg.accessCode ? { 'X-Access-Code': cfg.accessCode } : {};
    const res = await fetch(`${cfg.url}/api/analyze-image?source=web`, { method: 'POST', body: fd, headers, signal: ac.signal });
    if (!res.ok) throw new Error(`Cloud ตอบกลับ ${res.status}`);
    return formatServerResult(await res.json());
  } finally {
    clearTimeout(timer);
  }
}

/** Run Cloud (fp32 + decision) when configured & online, falling back to On-Device WASM seamlessly. */
export async function analyze(blob) {
  const cfg = cloudConfig();
  if (cfg.mode === 'auto' && cfg.url && navigator.onLine) {
    try {
      return await analyzeViaCloud(blob, cfg);
    } catch (_) {
      /* Cloud unavailable or timed out: fall back to on-device WASM model */
    }
  }
  await loadModel();
  const bitmap = await createImageBitmap(blob);
  const id = nextId++;
  const out = await new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    worker.postMessage({ type: 'run', id, bitmap }, [bitmap]);
  });
  const plate = plateArea(out.classAreas);
  const food = isFood(plate, out.foodProb);
  const detected = Object.entries(out.classAreas)
    .filter(([k, v]) => k !== 'background' && v > 0.002)
    .sort((a, b) => b[1] - a[1])
    .map(([k, v]) => ({ name: CLASS_NAMES_TH[k] ?? k, pct: Math.round(v * 1000) / 10 }));
  return {
    isFood: food, plate, advice: food ? advice(plate) : [], detected,
    overlay: await overlayBlob(out.labels, out.width, out.height),
    model: meta?.version, ms: out.ms, via: 'local',
  };
}

async function overlayBlob(labels, w, h) {
  const img = new ImageData(w, h);
  for (let i = 0; i < labels.length; i++) {
    const col = GROUP_RGB[meta.classes[labels[i]]];
    if (!col) continue;
    img.data[i * 4] = col[0]; img.data[i * 4 + 1] = col[1]; img.data[i * 4 + 2] = col[2]; img.data[i * 4 + 3] = 255;
  }
  const small = new OffscreenCanvas(w, h);
  small.getContext('2d').putImageData(img, 0, 0);
  const big = new OffscreenCanvas(w * 4, h * 4); // smooth the 4-px stair steps
  const ctx = big.getContext('2d');
  ctx.imageSmoothingQuality = 'high';
  ctx.drawImage(small, 0, 0, w * 4, h * 4);
  return big.convertToBlob({ type: 'image/png' });
}
