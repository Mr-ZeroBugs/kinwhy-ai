// Plate-area nutrition logic (TypeScript port matching backend/nutrition.py & public/lib/plate.js 100%).

import type { Locale } from "@/lib/i18n";

export type ProfileId = "standard" | "active" | "endurance";
export type MealType = "main_meal" | "snack" | "drink";

export interface PlateRatio {
  veg: number;
  carb: number;
  protein: number;
}

export interface PlateProfile {
  id: ProfileId;
  code: string;
  label_th: string;
  label_en: string;
  short_th: string;
  short_en: string;
  source_th: string;
  source_en: string;
  target: PlateRatio;
}

export interface PlateReading {
  foodCoverage: number;
  liquidCoverage: number;
  fruitPct: number;
  ratio: PlateRatio;
  score: number | null;
  profile: ProfileId;
  target: PlateRatio;
}

export interface DailyMealInput {
  ratio?: Partial<PlateRatio>;
  plate?: { ratio?: Partial<PlateRatio>; plate_211?: { ratio?: Partial<PlateRatio> } };
  weight?: number | null;
  mealType?: string | null;
  meal_type?: string | null;
}

export interface DailyBalanceResult {
  ratio: PlateRatio;
  score: number;
  profile: ProfileId;
  target: PlateRatio;
  mealCount: number;
  totalWeight: number;
  delta: PlateRatio;
  nextMeal: string;
}

export const CLASS_TO_GROUP: Record<string, Partial<Record<"veg" | "carb" | "protein" | "fruit", number>>> = {
  rice: { carb: 1 },
  other_starch: { carb: 1 },
  sweets: { carb: 1 },
  animal_protein: { protein: 1 },
  egg: { protein: 1 },
  plant_protein: { protein: 1 },
  vegetable: { veg: 1 },
  fruit: { fruit: 1 },
  mixed_dish: { carb: 0.65, protein: 0.25, veg: 0.1 },
};

const NON_PLATE = new Set(["liquid"]);

export const CLASS_NAMES_TH: Record<string, string> = {
  rice: "ข้าว",
  other_starch: "เส้น ขนมปัง มันฝรั่ง",
  animal_protein: "เนื้อสัตว์ ปลา อาหารทะเล",
  egg: "ไข่",
  plant_protein: "เต้าหู้ ถั่ว",
  vegetable: "ผัก",
  fruit: "ผลไม้",
  mixed_dish: "อาหารคลุก",
  sweets: "ขนมหวาน",
  liquid: "น้ำซุป เครื่องดื่ม",
};

export const CLASS_NAMES_EN: Record<string, string> = {
  rice: "Rice",
  other_starch: "Noodles, bread, potato",
  animal_protein: "Meat, fish, seafood",
  egg: "Egg",
  plant_protein: "Tofu, beans",
  vegetable: "Vegetables",
  fruit: "Fruit",
  mixed_dish: "Mixed dish",
  sweets: "Desserts / sweets",
  liquid: "Soup / drinks",
};

export const DEFAULT_PROFILE: ProfileId = "standard";
export const PROFILE_ORDER: ProfileId[] = ["standard", "active", "endurance"];

export const PLATE_PROFILES: Record<ProfileId, PlateProfile> = {
  standard: {
    id: "standard",
    code: "2:1:1",
    label_th: "ทั่วไป / เบาหวาน / ผู้สูงอายุ",
    label_en: "General / Diabetes / Older adults",
    short_th: "ทั่วไป · เบาหวาน · สูงวัย",
    short_en: "General · Diabetes",
    source_th: "กรมอนามัย / สสส., ADA Diabetes Plate 2025, Harvard Plate",
    source_en: "Thai Dept. of Health, ADA Diabetes Plate 2025, Harvard Plate",
    target: { veg: 50, carb: 25, protein: 25 },
  },
  active: {
    id: "active",
    code: "1.5:1.5:1",
    label_th: "ออกกำลังกายประจำ",
    label_en: "Regular exercise",
    short_th: "ออกกำลังกายประจำ",
    short_en: "Active",
    source_th: "USOPC & UCCS Athlete's Plate® (Moderate)",
    source_en: "USOPC & UCCS Athlete's Plate® (Moderate)",
    target: { veg: 37.5, carb: 37.5, protein: 25 },
  },
  endurance: {
    id: "endurance",
    code: "1:2:1",
    label_th: "ซ้อมหนัก / นักกีฬา",
    label_en: "Heavy training / Athletes",
    short_th: "ซ้อมหนัก · นักกีฬา",
    short_en: "Endurance",
    source_th: "USOPC & UCCS Athlete's Plate® (Hard)",
    source_en: "USOPC & UCCS Athlete's Plate® (Hard)",
    target: { veg: 25, carb: 50, protein: 25 },
  },
};

export function profileLabel(p: PlateProfile, locale: Locale = "th"): string {
  return locale === "en" ? p.label_en : p.label_th;
}

export function profileShort(p: PlateProfile, locale: Locale = "th"): string {
  return locale === "en" ? p.short_en : p.short_th;
}

export function profileSource(p: PlateProfile, locale: Locale = "th"): string {
  return locale === "en" ? p.source_en : p.source_th;
}

export const TARGET = PLATE_PROFILES.standard.target;
export const MEAL_WEIGHTS: Record<MealType, number> = {
  main_meal: 1.0,
  snack: 0.35,
  drink: 0.35,
};
export const MIN_FOOD_COVERAGE = 0.02;

const r1 = (x: number) => Math.round(x * 10) / 10;
const r2 = (x: number) => Math.round(x * 100) / 100;

export function getProfile(id: string | ProfileId = DEFAULT_PROFILE): PlateProfile {
  const key = String(id || DEFAULT_PROFILE).trim().toLowerCase() as ProfileId;
  return PLATE_PROFILES[key] ?? PLATE_PROFILES[DEFAULT_PROFILE];
}

export function mealWeight(type?: string | null): number {
  if (!type) return 1.0;
  const key = String(type).trim().toLowerCase() as MealType;
  return MEAL_WEIGHTS[key] ?? 1.0;
}

export function dominantGroup(ratio: Partial<PlateRatio>): "balanced" | "veg" | "protein" | "carb" {
  const veg = Number(ratio?.veg) || 0;
  const carb = Number(ratio?.carb) || 0;
  const prot = Number(ratio?.protein) || 0;
  if (veg >= 15 && carb >= 15 && prot >= 15) return "balanced";
  if (veg >= carb && veg >= prot) return "veg";
  if (prot >= carb) return "protein";
  return "carb";
}

export function formatPct(v: number): string {
  return Math.abs(v - Math.round(v)) < 0.05 ? String(Math.round(v)) : v.toFixed(1);
}

export function plateSummaryTitle(ratio: Partial<PlateRatio>, locale: Locale = "th"): string {
  const veg = Number(ratio?.veg) || 0;
  const carb = Number(ratio?.carb) || 0;
  const prot = Number(ratio?.protein) || 0;
  const hasVeg = veg >= 15;
  const hasCarb = carb >= 15;
  const hasProt = prot >= 15;

  if (locale === "en") {
    if (hasVeg && hasCarb && hasProt) return "All 3 groups";
    if (hasVeg && hasProt && !hasCarb) return "Veg + Protein";
    if (hasVeg && hasCarb && !hasProt) return "Veg + Carbs";
    if (hasCarb && hasProt && !hasVeg) return "Carbs + Protein";

    if (veg >= carb && veg >= prot) return "Veg-heavy";
    if (prot >= carb) return "Protein-heavy";
    return "Carb-heavy";
  }

  if (hasVeg && hasCarb && hasProt) return "ครบ 3 หมวด";
  if (hasVeg && hasProt && !hasCarb) return "ผัก + โปรตีน";
  if (hasVeg && hasCarb && !hasProt) return "ผัก + แป้ง";
  if (hasCarb && hasProt && !hasVeg) return "แป้ง + โปรตีน";

  if (veg >= carb && veg >= prot) return "เน้นผัก";
  if (prot >= carb) return "เน้นโปรตีน";
  return "เน้นแป้ง";
}

export function scoreRatio(ratio: Partial<PlateRatio>, profile: string | ProfileId = DEFAULT_PROFILE): number {
  const target = getProfile(profile).target;
  const d = (["veg", "carb", "protein"] as const).reduce(
    (acc, k) => acc + Math.abs((Number(ratio?.[k]) || 0) - target[k]),
    0,
  );
  return Math.round(Math.max(0, 100 * (1 - d / 150)));
}

export function plateArea(classAreas: Record<string, number>, profile: string | ProfileId = DEFAULT_PROFILE): PlateReading {
  const prof = getProfile(profile);
  const g = { protein: 0, carb: 0, veg: 0, fruit: 0 };
  let food = 0;
  let liquid = 0;
  for (const [name, f0] of Object.entries(classAreas)) {
    const f = Math.max(0, Number(f0) || 0);
    if (name === "background" || f === 0) continue;
    if (NON_PLATE.has(name)) {
      liquid += f;
      continue;
    }
    const split = CLASS_TO_GROUP[name];
    if (!split) continue;
    food += f;
    for (const [k, w] of Object.entries(split)) {
      g[k as keyof typeof g] += f * (w ?? 0);
    }
  }
  const main = g.veg + g.carb + g.protein;
  let ratio: PlateRatio = { veg: 0, carb: 0, protein: 0 };
  let score: number | null = null;
  if (main > 0) {
    ratio = {
      veg: r1((g.veg / main) * 100),
      carb: r1((g.carb / main) * 100),
      protein: r1((g.protein / main) * 100),
    };
    score = scoreRatio(ratio, prof.id);
  }
  const total = g.protein + g.carb + g.veg + g.fruit;
  return {
    foodCoverage: food + liquid,
    liquidCoverage: liquid,
    fruitPct: total > 0 ? r1((g.fruit / total) * 100) : 0,
    ratio,
    score,
    profile: prof.id,
    target: prof.target,
  };
}

export function isFood(plate: PlateReading, foodProb: number): boolean {
  return foodProb >= 0.5 && plate.foodCoverage >= MIN_FOOD_COVERAGE;
}

export function advice(
  plate: PlateReading,
  profile?: string | ProfileId,
  locale: Locale = "th",
): string[] {
  if (plate.score === null) return [];
  const prof = getProfile(profile ?? plate.profile ?? DEFAULT_PROFILE);
  const t = prof.target;
  const r = {
    veg: Math.floor(plate.ratio.veg + 0.5),
    carb: Math.floor(plate.ratio.carb + 0.5),
    protein: Math.floor(plate.ratio.protein + 0.5),
  };
  const tips: string[] = [];
  if (locale === "en") {
    if (prof.id === "standard") {
      if (r.veg < 35) tips.push(`Vegetables make up ${r.veg}% of your plate (target 50%). Try adding 1–2 servings of veggies.`);
      if (r.carb > 35) tips.push(`Carbs take up ${r.carb}% of your plate (target 25%). Try reducing rice or switching to whole grains.`);
      if (r.protein < 15) tips.push("Protein is low — consider adding eggs, fish, chicken breast, or tofu.");
      else if (r.protein > 35) tips.push(`Protein is ${r.protein}% of your plate (above the 25% target). Try adding more vegetables.`);
    } else {
      if (r.veg < t.veg - 15) tips.push(`Vegetables make up ${r.veg}% (target for ${prof.code} is ${t.veg}%). Try adding 1–2 servings of veggies.`);
      if (r.carb > t.carb + 10) tips.push(`Carbs take up ${r.carb}% (target for ${prof.code} is ${t.carb}%). Consider easing up slightly on rice or starch.`);
      else if (r.carb < t.carb - 15) tips.push(`Carbs are ${r.carb}%, below the ${prof.code} target (${t.carb}%). You can add a bit more carbs for energy.`);
      if (r.protein < t.protein - 10) tips.push("Protein is low — consider adding eggs, fish, chicken breast, or tofu.");
      else if (r.protein > t.protein + 10) tips.push(`Protein is ${r.protein}%, above your ${t.protein}% target. Try balancing with more vegetables.`);
    }
    if (!tips.length) {
      tips.push(prof.id === "standard" ? "Great balance — close to the 2:1:1 plate target." : `Great balance — close to your ${prof.code} plate target.`);
    }
    return tips;
  }

  if (prof.id === "standard") {
    if (r.veg < 35) tips.push(`ผักมีแค่ ${r.veg}% ของจาน (เป้าหมายครึ่งจาน) ลองเพิ่มผักอีก 1-2 ทัพพี`);
    if (r.carb > 35) tips.push(`ข้าว-แป้งกินพื้นที่ ${r.carb}% ของจาน (เป้าหมาย 1 ใน 4) ลองลดข้าวลง หรือเปลี่ยนเป็นข้าวกล้อง`);
    if (r.protein < 15) tips.push("โปรตีนน้อยไป ลองเพิ่มไข่ ปลา อกไก่ หรือเต้าหู้");
    else if (r.protein > 35) tips.push(`เนื้อสัตว์ ${r.protein}% ของจาน มากกว่าเป้า 1 ใน 4 ลองเพิ่มผักแทน`);
  } else {
    if (r.veg < t.veg - 15) tips.push(`ผักมีแค่ ${r.veg}% ของจาน (เป้า ${prof.code} คือ ${t.veg}%) ลองเพิ่มผักอีก 1-2 ทัพพี`);
    if (r.carb > t.carb + 10) tips.push(`ข้าว-แป้งกินพื้นที่ ${r.carb}% ของจาน (เป้า ${prof.code} คือ ${t.carb}%) ลองลดข้าวลงเล็กน้อย`);
    else if (r.carb < t.carb - 15) tips.push(`ข้าว-แป้งมี ${r.carb}% ของจาน น้อยกว่าเป้า ${prof.code} (${t.carb}%) เติมข้าวหรือแป้งเพิ่มได้`);
    if (r.protein < t.protein - 10) tips.push("โปรตีนน้อยไป ลองเพิ่มไข่ ปลา อกไก่ หรือเต้าหู้");
    else if (r.protein > t.protein + 10) tips.push(`เนื้อสัตว์ ${r.protein}% ของจาน มากกว่าเป้า ${t.protein}% ลองเพิ่มผักแทน`);
  }
  if (!tips.length) {
    tips.push(prof.id === "standard" ? "สัดส่วนจานนี้ใกล้เคียง 2:1:1 ดีแล้ว" : `สัดส่วนจานนี้ใกล้เคียงโปรไฟล์ ${prof.code} ดีแล้ว`);
  }
  return tips;
}

export function scoreWord(s: number, locale: Locale = "th"): string {
  if (locale === "en") {
    if (s >= 85) return "Great balance";
    if (s >= 70) return "Well balanced";
    if (s >= 50) return "Almost there";
    return "Needs balance";
  }
  if (s >= 85) return "สมดุลดีมาก";
  if (s >= 70) return "ค่อนข้างสมดุล";
  if (s >= 50) return "เกือบแล้ว ปรับอีกนิด";
  return "ยังไม่สมดุล";
}

export function nextMealTip(
  ratio: Partial<PlateRatio>,
  profile: string | ProfileId = DEFAULT_PROFILE,
  locale: Locale = "th",
): string {
  const prof = getProfile(profile);
  const t = prof.target;
  const delta = {
    veg: (Number(ratio?.veg) || 0) - t.veg,
    carb: (Number(ratio?.carb) || 0) - t.carb,
    protein: (Number(ratio?.protein) || 0) - t.protein,
  };
  if (locale === "en") {
    if (delta.veg <= -8 && delta.carb >= 8) {
      return "More greens, less rice on your next plate.";
    }
    if (delta.veg <= -8) {
      return "Add a side of greens to your next meal.";
    }
    if (delta.protein <= -8) {
      return "Add eggs, fish, chicken, or tofu next meal.";
    }
    if (delta.carb <= -8) {
      return "Add a bit of rice or grains for energy.";
    }
    if (delta.carb >= 8) {
      return "Go lighter on carbs next meal; focus on greens & protein.";
    }
    if (delta.protein >= 8) {
      return "Balance your next plate with extra vegetables.";
    }
    return `Right on track with your ${prof.code} target.`;
  }

  if (delta.veg <= -8 && delta.carb >= 8) {
    return "วันนี้แป้งเกินเป้าและผักยังขาด มื้อถัดไปลองลดข้าวลงครึ่งหนึ่งแล้วเพิ่มผัก 1-2 ทัพพี";
  }
  if (delta.veg <= -8) {
    return "วันนี้ผักยังขาดจากเป้า ลองเพิ่มผักอีก 1-2 ทัพพีในมื้อถัดไป (เช่น ผัดผัก ต้มจืด หรือสลัด)";
  }
  if (delta.protein <= -8) {
    return "วันนี้โปรตีนยังน้อยกว่าเป้า มื้อถัดไปลองเติมไข่ ปลา อกไก่ หรือเต้าหู้เพิ่ม";
  }
  if (delta.carb <= -8) {
    return "วันนี้ข้าว-แป้งยังน้อยกว่าเป้า มื้อถัดไปเติมข้าวหรือแป้งเพิ่มเพื่อให้พลังงานพอดี";
  }
  if (delta.carb >= 8) {
    return "วันนี้ข้าว-แป้งเกินเป้าเล็กน้อย มื้อถัดไปลองลดข้าวและเน้นกับข้าวที่มีผักกับโปรตีน";
  }
  if (delta.protein >= 8) {
    return "วันนี้โปรตีนค่อนข้างสูง มื้อถัดไปลองเน้นผักให้มากขึ้นเพื่อให้สมดุลตลอดวัน";
  }
  return `ภาพรวมวันนี้สมดุลใกล้เคียงเป้า ${prof.code} ดีมาก รักษาสัดส่วนนี้ต่อในมื้อถัดไปได้เลย`;
}

export function dailyBalance(
  meals: DailyMealInput[],
  profile: string | ProfileId = DEFAULT_PROFILE,
  locale: Locale = "th",
): DailyBalanceResult | null {
  const prof = getProfile(profile);
  const t = prof.target;
  let sumV = 0;
  let sumC = 0;
  let sumP = 0;
  let wSum = 0;
  let n = 0;
  for (const m of meals || []) {
    const r = m?.ratio || m?.plate?.ratio || m?.plate?.plate_211?.ratio;
    if (!r || typeof r !== "object") continue;
    const veg = Math.max(0, Number(r.veg) || 0);
    const carb = Math.max(0, Number(r.carb) || 0);
    const prot = Math.max(0, Number(r.protein) || 0);
    if (veg + carb + prot <= 0) continue;
    const rawW = m.weight;
    const w = rawW !== undefined && rawW !== null ? Number(rawW) : mealWeight(m.mealType ?? m.meal_type);
    if (!(w > 0)) continue;
    sumV += veg * w;
    sumC += carb * w;
    sumP += prot * w;
    wSum += w;
    n += 1;
  }
  if (n === 0 || wSum <= 0) return null;
  const ratio: PlateRatio = {
    veg: r1(sumV / wSum),
    carb: r1(sumC / wSum),
    protein: r1(sumP / wSum),
  };
  const score = scoreRatio(ratio, prof.id);
  const delta: PlateRatio = {
    veg: r1(ratio.veg - t.veg),
    carb: r1(ratio.carb - t.carb),
    protein: r1(ratio.protein - t.protein),
  };
  return {
    ratio,
    score,
    profile: prof.id,
    target: t,
    mealCount: n,
    totalWeight: r2(wSum),
    delta,
    nextMeal: nextMealTip(ratio, prof.id, locale),
  };
}

export function formatCaregiverSummary(opts: {
  dateText?: string;
  balance: DailyBalanceResult | null;
  mainCount?: number;
  snackCount?: number;
  profile?: string | ProfileId;
  locale?: Locale;
} = { balance: null }): string {
  const { dateText, balance, mainCount = 0, snackCount = 0, profile = DEFAULT_PROFILE, locale = "th" } = opts;
  if (!balance) return "";
  const prof = getProfile(profile || balance.profile);
  const t = prof.target;
  const r = balance.ratio;
  if (locale === "en") {
    const lines = [
      `KinWhy AI Nutrition Summary (${dateText || "Today"})`,
      `Profile: ${prof.code} (${prof.label_en})`,
      snackCount > 0
        ? `Logged: ${mainCount} main · ${snackCount} snack (weighted ${balance.totalWeight})`
        : `Logged: ${balance.mealCount} meal(s)`,
      `${prof.code} daily target similarity: ${Math.round(balance.score)}% (${scoreWord(balance.score, "en")})`,
      `• Veg ${Math.round(r.veg)}% (target ${t.veg}%)`,
      `• Carbs ${Math.round(r.carb)}% (target ${t.carb}%)`,
      `• Protein ${Math.round(r.protein)}% (target ${t.protein}%)`,
      `Next meal tip: ${balance.nextMeal}`,
      "Note: Estimated from plate area on photo, not gram weight.",
    ];
    return lines.join("\n");
  }
  const lines = [
    `สรุปสัดส่วนอาหาร KinWhy AI (${dateText || "วันนี้"})`,
    `โปรไฟล์: ${prof.code} (${prof.label_th})`,
    snackCount > 0
      ? `บันทึกแล้ว: มื้อหลัก ${mainCount} มื้อ · ของว่าง ${snackCount} มื้อ (ถ่วงน้ำหนัก ${balance.totalWeight})`
      : `บันทึกแล้ว: ${balance.mealCount} มื้อ`,
    `ความใกล้เคียงเป้า ${prof.code} ทั้งวัน: ${Math.round(balance.score)}% (${scoreWord(balance.score, "th")})`,
    `• ผัก ${Math.round(r.veg)}% (เป้า ${t.veg}%)`,
    `• ข้าว-แป้ง ${Math.round(r.carb)}% (เป้า ${t.carb}%)`,
    `• โปรตีน ${Math.round(r.protein)}% (เป้า ${t.protein}%)`,
    `แนะนำมื้อถัดไป: ${balance.nextMeal}`,
    "หมายเหตุ: ประเมินจากพื้นที่ภาพบนจาน ไม่ใช่การชั่งน้ำหนักกรัม",
  ];
  return lines.join("\n");
}

export function detectedFromClassAreas(
  classAreas?: Record<string, number>,
  locale: Locale = "th",
): { name: string; pct: number }[] {
  if (!classAreas) return [];
  const names = locale === "en" ? CLASS_NAMES_EN : CLASS_NAMES_TH;
  return Object.entries(classAreas)
    .filter(([k, v]) => k !== "background" && Number(v) > 0.002)
    .sort((a, b) => Number(b[1]) - Number(a[1]))
    .map(([k, v]) => ({
      name: names[k] ?? k,
      pct: Math.round(Number(v) * 1000) / 10,
    }));
}

export interface WearableOverviewPayload {
  veg: number;
  carb: number;
  protein: number;
  dateFrom: string;
  dateTo: string;
}

const BKK_OFFSET_MS = 7 * 3600 * 1000;

export function thaiDateKey(tsMs: number): string {
  const bkk = new Date(tsMs + BKK_OFFSET_MS);
  const y = bkk.getUTCFullYear();
  const m = String(bkk.getUTCMonth() + 1).padStart(2, "0");
  const d = String(bkk.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

export function buildWearableOverview(
  meals: {
    createdAt: number;
    status?: string;
    isFood: boolean;
    mealType: MealType;
    mealWeight: number;
    ratio: PlateRatio;
  }[],
  profileId: ProfileId = DEFAULT_PROFILE,
  range?: { fromMs: number; toMs?: number },
): WearableOverviewPayload {
  const fromMs = range?.fromMs ?? Date.now();
  const toMs = range?.toMs ?? fromMs;
  const k1 = thaiDateKey(fromMs);
  const k2 = thaiDateKey(toMs);
  const dateFrom = k1 <= k2 ? k1 : k2;
  const dateTo = k1 <= k2 ? k2 : k1;

  const filtered = meals.filter((m) => {
    if ((m.status ?? "done") !== "done" || !m.isFood) return false;
    const dk = thaiDateKey(m.createdAt);
    return dk >= dateFrom && dk <= dateTo;
  });

  const bal = dailyBalance(
    filtered.map((m) => ({
      ratio: m.ratio,
      weight: m.mealWeight,
      mealType: m.mealType,
    })),
    profileId,
  );
  if (!bal) {
    return { veg: 0, carb: 0, protein: 0, dateFrom, dateTo };
  }

  // Largest-remainder rounding so veg + carb + protein == 100
  const vals = [bal.ratio.veg, bal.ratio.carb, bal.ratio.protein];
  const floors = vals.map((v) => Math.floor(v));
  const rem = 100 - (floors[0] + floors[1] + floors[2]);
  const order = [0, 1, 2].sort((a, b) => (vals[b] - floors[b]) - (vals[a] - floors[a]));
  for (let i = 0; i < rem; i++) {
    floors[order[i % 3]] += 1;
  }
  return {
    veg: floors[0],
    carb: floors[1],
    protein: floors[2],
    dateFrom,
    dateTo,
  };
}
