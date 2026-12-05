import type { SupabaseClient } from "@supabase/supabase-js";
import type { MealType, PlateRatio } from "./plate";
import { mealWeight } from "./plate";

export interface StoredMeal {
  id: string;
  createdAt: number;
  name?: string;
  photoSrc?: string;
  photoBlob?: Blob;
  overlayBlob?: Blob;
  width?: number;
  height?: number;
  status?: "analyzing" | "done" | "error";
  error?: string;
  isFood: boolean;
  mealType: MealType;
  mealWeight: number;
  ratio: PlateRatio;
  classAreas?: Record<string, number>;
  detected?: { name: string; pct: number }[];
  advice?: string[];
  source: "web" | "wearable";
  modelVersion?: string;
  ms?: number;
  via?: "cloud" | "local";
  deviceEventId?: string;
}

export interface CaregiverLink {
  id: string;
  patient_id: string;
  caregiver_id: string | null;
  invite_code: string;
  status: "pending" | "active" | "revoked";
  created_at: string;
}

const PREF_PREFIX = "kinwhy:";
const DB_NAME = "kinwhy-next";
const STORE_NAME = "meals";

const localListeners = new Set<() => void>();
export function onLocalMealsChange(listener: () => void): () => void {
  localListeners.add(listener);
  return () => localListeners.delete(listener);
}
function notifyLocalChange() {
  localListeners.forEach((l) => l());
}

export function getPref<T>(key: string, fallback: T): T {
  if (typeof window === "undefined") return fallback;
  try {
    const raw = window.localStorage.getItem(`${PREF_PREFIX}${key}`);
    return raw ? (JSON.parse(raw) as T) : fallback;
  } catch {
    return fallback;
  }
}

export function setPref<T>(key: string, val: T): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(`${PREF_PREFIX}${key}`, JSON.stringify(val));
  } catch {
    /* ignore storage quota failures */
  }
}

function openLocalDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, 1);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains(STORE_NAME)) {
        const store = db.createObjectStore(STORE_NAME, { keyPath: "id" });
        store.createIndex("byCreated", "createdAt");
      }
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

export async function listLocalMeals(): Promise<StoredMeal[]> {
  if (typeof window === "undefined" || !("indexedDB" in window)) return [];
  const db = await openLocalDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(STORE_NAME, "readonly");
    const req = tx.objectStore(STORE_NAME).index("byCreated").getAll();
    req.onsuccess = () =>
      resolve(((req.result as StoredMeal[]) || []).sort((a, b) => b.createdAt - a.createdAt));
    req.onerror = () => reject(req.error);
  });
}

export async function getLocalMeal(id: string): Promise<StoredMeal | null> {
  if (typeof window === "undefined" || !("indexedDB" in window)) return null;
  const db = await openLocalDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(STORE_NAME, "readonly");
    const req = tx.objectStore(STORE_NAME).get(id);
    req.onsuccess = () => resolve((req.result as StoredMeal) || null);
    req.onerror = () => reject(req.error);
  });
}

export async function putLocalMeal(meal: StoredMeal): Promise<void> {
  if (typeof window === "undefined" || !("indexedDB" in window)) return;
  const db = await openLocalDb();
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(STORE_NAME, "readwrite");
    tx.objectStore(STORE_NAME).put(meal);
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
  notifyLocalChange();
}

export async function deleteLocalMeal(id: string): Promise<void> {
  if (typeof window === "undefined" || !("indexedDB" in window)) return;
  const db = await openLocalDb();
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(STORE_NAME, "readwrite");
    tx.objectStore(STORE_NAME).delete(id);
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
  notifyLocalChange();
}

export async function clearLocalMeals(): Promise<void> {
  if (typeof window === "undefined" || !("indexedDB" in window)) return;
  const db = await openLocalDb();
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(STORE_NAME, "readwrite");
    tx.objectStore(STORE_NAME).clear();
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
  notifyLocalChange();
}

export async function listCloudMeals(supabase: SupabaseClient, userId: string): Promise<StoredMeal[]> {
  const { data, error } = await supabase
    .from("meals")
    .select("id, created_at, meal_type, meal_weight, is_food, ratio, class_areas, advice, source, model_version")
    .eq("user_id", userId)
    .order("created_at", { ascending: false })
    .limit(80);
  if (error || !data) return [];
  return data.map((row) => ({
    id: String(row.id),
    createdAt: new Date(String(row.created_at)).getTime(),
    status: "done",
    isFood: Boolean(row.is_food),
    mealType: (row.meal_type as MealType) || "main_meal",
    mealWeight: Number(row.meal_weight) || mealWeight(row.meal_type as string),
    ratio: (row.ratio as PlateRatio) || { veg: 0, carb: 0, protein: 0 },
    classAreas: (row.class_areas as Record<string, number>) || undefined,
    advice: Array.isArray(row.advice) ? (row.advice as string[]) : undefined,
    source: row.source === "wearable" ? "wearable" : "web",
    modelVersion: row.model_version ? String(row.model_version) : undefined,
  }));
}

export async function getCloudMeal(supabase: SupabaseClient, id: string): Promise<StoredMeal | null> {
  const { data, error } = await supabase
    .from("meals")
    .select("id, created_at, meal_type, meal_weight, is_food, ratio, class_areas, advice, source, model_version")
    .eq("id", id)
    .maybeSingle();
  if (error || !data) return null;
  return {
    id: String(data.id),
    createdAt: new Date(String(data.created_at)).getTime(),
    status: "done",
    isFood: Boolean(data.is_food),
    mealType: (data.meal_type as MealType) || "main_meal",
    mealWeight: Number(data.meal_weight) || mealWeight(data.meal_type as string),
    ratio: (data.ratio as PlateRatio) || { veg: 0, carb: 0, protein: 0 },
    classAreas: (data.class_areas as Record<string, number>) || undefined,
    advice: Array.isArray(data.advice) ? (data.advice as string[]) : undefined,
    source: data.source === "wearable" ? "wearable" : "web",
    modelVersion: data.model_version ? String(data.model_version) : undefined,
  };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function insertCloudMeal(
  supabase: SupabaseClient,
  userId: string,
  meal: StoredMeal,
  score: number | null,
): Promise<StoredMeal | null> {
  const payload: Record<string, unknown> = {
    user_id: userId,
    created_at: new Date(meal.createdAt).toISOString(),
    meal_type: meal.mealType,
    meal_weight: meal.mealWeight,
    is_food: meal.isFood,
    ratio: meal.ratio,
    score,
    class_areas: meal.classAreas ?? {},
    advice: meal.advice ?? [],
    source: meal.source,
    model_version: meal.modelVersion ?? "v7",
  };
  if (UUID_RE.test(meal.id)) {
    payload.id = meal.id;
  }
  const { data, error } = await supabase
    .from("meals")
    .insert(payload)
    .select("id")
    .single();
  if (error || !data) return null;
  return { ...meal, id: String(data.id) };
}

export async function updateCloudMealType(supabase: SupabaseClient, mealId: string, mealType: MealType): Promise<void> {
  await supabase
    .from("meals")
    .update({ meal_type: mealType, meal_weight: mealWeight(mealType) })
    .eq("id", mealId);
}

export async function deleteCloudMeal(supabase: SupabaseClient, mealId: string): Promise<void> {
  await supabase.from("meals").delete().eq("id", mealId);
}

export async function listCaregiverLinks(supabase: SupabaseClient, userId: string): Promise<CaregiverLink[]> {
  const { data, error } = await supabase
    .from("caregiver_links")
    .select("id, patient_id, caregiver_id, invite_code, status, created_at")
    .or(`patient_id.eq.${userId},caregiver_id.eq.${userId}`)
    .order("created_at", { ascending: false });
  if (error || !data) return [];
  return data as CaregiverLink[];
}

export async function createCaregiverInvite(supabase: SupabaseClient, userId: string): Promise<CaregiverLink | null> {
  const chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  let code = "";
  const arr = new Uint8Array(6);
  if (typeof crypto !== "undefined" && crypto.getRandomValues) {
    crypto.getRandomValues(arr);
  }
  for (let i = 0; i < 6; i++) code += chars[(arr[i] || i * 7) % chars.length];

  const { data, error } = await supabase
    .from("caregiver_links")
    .insert({ patient_id: userId, invite_code: code, status: "pending" })
    .select("id, patient_id, caregiver_id, invite_code, status, created_at")
    .single();
  if (error || !data) return null;
  return data as CaregiverLink;
}

export async function revokeCaregiverLink(supabase: SupabaseClient, linkId: string): Promise<void> {
  await supabase.from("caregiver_links").delete().eq("id", linkId);
}

export async function acceptCaregiverInvite(supabase: SupabaseClient, code: string): Promise<boolean> {
  const clean = code.trim().toUpperCase();
  if (!clean) return false;
  const { data, error } = await supabase.rpc("accept_caregiver_invite", { p_code: clean });
  return !error && Boolean(data);
}
