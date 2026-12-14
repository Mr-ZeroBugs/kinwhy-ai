import type { SupabaseClient } from "@supabase/supabase-js";
import type { MealType, PlateRatio, ProfileId } from "./plate";
import { detectedFromClassAreas, mealWeight } from "./plate";

export interface StoredMeal {
  id: string;
  createdAt: number;
  name?: string;
  photoSrc?: string;
  photoBlob?: Blob;
  overlayBlob?: Blob;
  photoPath?: string;
  overlayPath?: string;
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
  capturedRange?: { from: number; to: number };
  needsDateConfirm?: boolean;
  blePhotoId?: number;
  bleCrc32?: string;
  ownerUserId?: string | null;
}

export interface CaregiverLink {
  id: string;
  patient_id: string;
  caregiver_id: string | null;
  invite_code: string;
  status: "pending" | "active" | "revoked";
  created_at: string;
}

export interface ProfileRow {
  id: string;
  display_name: string | null;
  plate_profile: ProfileId | null;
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

const MEAL_BUCKET = "meal-photos";
const signedUrlCache = new Map<string, { url: string; exp: number }>();

export async function uploadMealMedia(
  supabase: SupabaseClient,
  userId: string,
  mealId: string,
  photoBlob?: Blob,
  overlayBlob?: Blob,
): Promise<{ photoPath?: string; overlayPath?: string }> {
  const out: { photoPath?: string; overlayPath?: string } = {};
  if (photoBlob) {
    const p = `${userId}/${mealId}.jpg`;
    const { error } = await supabase.storage
      .from(MEAL_BUCKET)
      .upload(p, photoBlob, { contentType: "image/jpeg", upsert: true });
    if (!error) out.photoPath = p;
  }
  if (overlayBlob) {
    const op = `${userId}/${mealId}-mask.png`;
    const { error } = await supabase.storage
      .from(MEAL_BUCKET)
      .upload(op, overlayBlob, { contentType: "image/png", upsert: true });
    if (!error) out.overlayPath = op;
  }
  return out;
}

export async function getSignedMediaUrl(supabase: SupabaseClient, path: string): Promise<string | null> {
  if (!path) return null;
  const cached = signedUrlCache.get(path);
  if (cached && Date.now() < cached.exp - 120_000) {
    return cached.url;
  }
  const { data, error } = await supabase.storage.from(MEAL_BUCKET).createSignedUrl(path, 3600);
  if (error || !data?.signedUrl) return null;
  signedUrlCache.set(path, { url: data.signedUrl, exp: Date.now() + 3600 * 1000 });
  return data.signedUrl;
}

export async function listCloudMealsStrict(supabase: SupabaseClient, userId: string): Promise<StoredMeal[]> {
  const { data, error } = await supabase
    .from("meals")
    .select(
      "id, created_at, meal_type, meal_weight, is_food, ratio, class_areas, advice, photo_path, overlay_path, source, model_version",
    )
    .eq("user_id", userId)
    .order("created_at", { ascending: false })
    .limit(80);
  if (error || !data) {
    throw error ?? new Error("Failed to load cloud meals");
  }
  return data.map((row) => {
    const classAreas = (row.class_areas as Record<string, number>) || undefined;
    return {
      id: String(row.id),
      createdAt: new Date(String(row.created_at)).getTime(),
      status: "done",
      isFood: Boolean(row.is_food),
      mealType: (row.meal_type as MealType) || "main_meal",
      mealWeight: Number(row.meal_weight) || mealWeight(row.meal_type as string),
      ratio: (row.ratio as PlateRatio) || { veg: 0, carb: 0, protein: 0 },
      classAreas,
      detected: detectedFromClassAreas(classAreas),
      advice: Array.isArray(row.advice) ? (row.advice as string[]) : undefined,
      photoPath: row.photo_path ? String(row.photo_path) : undefined,
      overlayPath: row.overlay_path ? String(row.overlay_path) : undefined,
      source: row.source === "wearable" ? "wearable" : "web",
      modelVersion: row.model_version ? String(row.model_version) : undefined,
      ownerUserId: userId,
    };
  });
}

export async function listCloudMeals(supabase: SupabaseClient, userId: string): Promise<StoredMeal[]> {
  try {
    return await listCloudMealsStrict(supabase, userId);
  } catch {
    return [];
  }
}

export async function getCloudMeal(supabase: SupabaseClient, id: string): Promise<StoredMeal | null> {
  const { data, error } = await supabase
    .from("meals")
    .select(
      "id, created_at, meal_type, meal_weight, is_food, ratio, class_areas, advice, photo_path, overlay_path, source, model_version",
    )
    .eq("id", id)
    .maybeSingle();
  if (error || !data) return null;
  const classAreas = (data.class_areas as Record<string, number>) || undefined;
  return {
    id: String(data.id),
    createdAt: new Date(String(data.created_at)).getTime(),
    status: "done",
    isFood: Boolean(data.is_food),
    mealType: (data.meal_type as MealType) || "main_meal",
    mealWeight: Number(data.meal_weight) || mealWeight(data.meal_type as string),
    ratio: (data.ratio as PlateRatio) || { veg: 0, carb: 0, protein: 0 },
    classAreas,
    detected: detectedFromClassAreas(classAreas),
    advice: Array.isArray(data.advice) ? (data.advice as string[]) : undefined,
    photoPath: data.photo_path ? String(data.photo_path) : undefined,
    overlayPath: data.overlay_path ? String(data.overlay_path) : undefined,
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
    photo_path: meal.photoPath ?? null,
    overlay_path: meal.overlayPath ?? null,
    source: meal.source,
    model_version: meal.modelVersion ?? "v8",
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

/** Upload photo + overlay to private Supabase Storage and save the meal row under the user's account. */
export async function syncMealToCloud(
  supabase: SupabaseClient,
  userId: string,
  meal: StoredMeal,
  score: number | null,
): Promise<StoredMeal | null> {
  const media = await uploadMealMedia(supabase, userId, meal.id, meal.photoBlob, meal.overlayBlob);
  const withMedia: StoredMeal = {
    ...meal,
    photoPath: media.photoPath ?? meal.photoPath,
    overlayPath: media.overlayPath ?? meal.overlayPath,
  };
  const saved = await insertCloudMeal(supabase, userId, withMedia, score);
  if (saved) {
    await putLocalMeal(saved);
  }
  return saved;
}

export async function updateCloudMealType(supabase: SupabaseClient, mealId: string, mealType: MealType): Promise<void> {
  await supabase
    .from("meals")
    .update({ meal_type: mealType, meal_weight: mealWeight(mealType) })
    .eq("id", mealId);
  notifyLocalChange();
}

export async function deleteCloudMeal(
  supabase: SupabaseClient,
  mealId: string,
  paths?: (string | undefined)[],
): Promise<void> {
  const cleanPaths = (paths ?? []).filter((p): p is string => Boolean(p));
  if (cleanPaths.length > 0) {
    await supabase.storage.from(MEAL_BUCKET).remove(cleanPaths).catch(() => {});
  }
  await supabase.from("meals").delete().eq("id", mealId);
  notifyLocalChange();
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

export async function fetchProfilesByIds(
  supabase: SupabaseClient,
  ids: string[],
): Promise<Record<string, ProfileRow>> {
  const uniq = Array.from(new Set(ids.filter(Boolean)));
  if (uniq.length === 0) return {};
  const { data, error } = await supabase
    .from("profiles")
    .select("id, display_name, plate_profile")
    .in("id", uniq);
  if (error || !data) return {};
  const map: Record<string, ProfileRow> = {};
  for (const r of data) {
    map[String(r.id)] = {
      id: String(r.id),
      display_name: r.display_name ? String(r.display_name) : null,
      plate_profile: (r.plate_profile as ProfileId) || null,
    };
  }
  return map;
}

export async function updateMyProfile(
  supabase: SupabaseClient,
  userId: string,
  patch: { display_name?: string; plate_profile?: ProfileId },
): Promise<boolean> {
  const { error } = await supabase
    .from("profiles")
    .update({ ...patch, updated_at: new Date().toISOString() })
    .eq("id", userId);
  return !error;
}

export async function listPatientMeals(supabase: SupabaseClient, patientId: string): Promise<StoredMeal[]> {
  return listCloudMeals(supabase, patientId);
}

export async function deleteMyAccount(supabase: SupabaseClient): Promise<boolean> {
  const { error } = await supabase.rpc("delete_my_account");
  return !error;
}
