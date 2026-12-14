// KinWhy AI 2.1.1-D binary BLE overview encoder & snapshot builder (OV 17B + WK 7B).

import { dailyBalance, DEFAULT_PROFILE, type MealType, type PlateRatio, type ProfileId } from "./plate";

export interface BleOverviewSummary {
  dateFrom: number;
  dateTo: number;
  veg: number;
  carb: number;
  protein: number;
}

export interface BleOverviewSnapshot {
  summary: BleOverviewSummary | null;
  endDate: number;
  days: boolean[];
  signature: string;
}

export interface BleOverviewMealInput {
  createdAt: number;
  status?: "analyzing" | "done" | "error";
  isFood: boolean;
  mealType: MealType;
  mealWeight: number;
  ratio: PlateRatio;
  needsDateConfirm?: boolean;
}

const BKK_OFFSET_MS = 7 * 3600 * 1000;

export function dateYmdOK(n: number): boolean {
  if (!Number.isInteger(n) || n < 20200101 || n > 20991231) return false;
  const d = new Date(Date.UTC(Math.floor(n / 10000), (Math.floor(n / 100) % 100) - 1, n % 100));
  return Number(d.toISOString().slice(0, 10).replaceAll("-", "")) === n;
}

export function thaiDateYmd(tsMs: number): number {
  const bkk = new Date(tsMs + BKK_OFFSET_MS);
  return bkk.getUTCFullYear() * 10000 + (bkk.getUTCMonth() + 1) * 100 + bkk.getUTCDate();
}

export function addCalendarDaysYmd(ymd: number, deltaDays: number): number {
  const y = Math.floor(ymd / 10000);
  const m = Math.floor(ymd / 100) % 100;
  const d = ymd % 100;
  const shifted = new Date(Date.UTC(y, m - 1, d + deltaDays));
  return shifted.getUTCFullYear() * 10000 + (shifted.getUTCMonth() + 1) * 100 + shifted.getUTCDate();
}

export function encodeOverviewPackets(
  batch: number,
  summary: BleOverviewSummary | null,
  endDate: number,
  days: boolean[],
): [Uint8Array, Uint8Array] {
  if (
    !Number.isInteger(batch) ||
    batch < 0 ||
    batch > 65535 ||
    !dateYmdOK(endDate) ||
    !Array.isArray(days) ||
    days.length !== 7 ||
    days.some((x) => typeof x !== "boolean")
  ) {
    throw new Error("Invalid batch, date or days");
  }

  const ov = new Uint8Array(17);
  const wk = new Uint8Array(7);
  ov.set([0x4f, 0x56]);
  const view = new DataView(ov.buffer);
  view.setUint16(2, batch, false);

  if (summary !== null) {
    const { dateFrom: a, dateTo: b, veg, carb, protein } = summary;
    if (!(a === 0 && b === 0) && !(dateYmdOK(a) && dateYmdOK(b) && a <= b)) {
      throw new Error("Invalid range");
    }
    if (
      ![veg, carb, protein].every((n) => Number.isInteger(n) && n >= 0 && n <= 100) ||
      Math.abs(veg + carb + protein - 100) > 2
    ) {
      throw new Error("Invalid percentages");
    }
    ov[4] = 0;
    ov[5] = 1;
    view.setUint32(6, a, false);
    view.setUint32(10, b, false);
    ov.set([veg, carb, protein], 14);
  }

  wk.set([0x57, 0x4b]);
  new DataView(wk.buffer).setUint32(2, endDate, false);
  wk[6] = days.reduce((mask, day, i) => mask | (Number(day) << i), 0);
  return [ov, wk];
}

export function buildBleOverviewSnapshot(
  meals: BleOverviewMealInput[],
  profileId: ProfileId = DEFAULT_PROFILE,
  nowMs: number = Date.now(),
): BleOverviewSnapshot {
  const endDate = thaiDateYmd(nowMs);
  const confirmedFood = (meals || []).filter(
    (m) => (m.status ?? "done") === "done" && m.isFood && !m.needsDateConfirm,
  );

  const foodYmdSet = new Set<number>();
  for (const m of confirmedFood) {
    foodYmdSet.add(thaiDateYmd(m.createdAt));
  }

  const days: boolean[] = [];
  for (let offset = -6; offset <= 0; offset++) {
    days.push(foodYmdSet.has(addCalendarDaysYmd(endDate, offset)));
  }

  const scored = confirmedFood.filter((m) => {
    const sum = (Number(m.ratio?.veg) || 0) + (Number(m.ratio?.carb) || 0) + (Number(m.ratio?.protein) || 0);
    return sum > 0 && dateYmdOK(thaiDateYmd(m.createdAt));
  });

  let summary: BleOverviewSummary | null = null;
  if (scored.length > 0) {
    let targetYmd = -1;
    let hasToday = false;
    for (const m of scored) {
      const ymd = thaiDateYmd(m.createdAt);
      if (ymd === endDate) {
        hasToday = true;
        targetYmd = endDate;
        break;
      }
      if (ymd > targetYmd) targetYmd = ymd;
    }
    if (!hasToday && targetYmd < 0) targetYmd = endDate;

    const targetMeals = scored.filter((m) => thaiDateYmd(m.createdAt) === targetYmd);
    const bal = dailyBalance(
      targetMeals.map((m) => ({
        ratio: m.ratio,
        weight: m.mealWeight,
        mealType: m.mealType,
      })),
      profileId,
    );

    if (bal) {
      const vals = [bal.ratio.veg, bal.ratio.carb, bal.ratio.protein];
      const floors = vals.map((v) => Math.floor(v));
      const rem = Math.max(0, 100 - (floors[0] + floors[1] + floors[2]));
      const order = [0, 1, 2].sort((a, b) => (vals[b] - floors[b]) - (vals[a] - floors[a]));
      for (let i = 0; i < rem; i++) {
        floors[order[i % 3]] += 1;
      }
      summary = {
        dateFrom: targetYmd,
        dateTo: targetYmd,
        veg: floors[0],
        carb: floors[1],
        protein: floors[2],
      };
    }
  }

  const sumKey = summary
    ? `${summary.dateFrom}-${summary.dateTo}-${summary.veg}-${summary.carb}-${summary.protein}`
    : "null";
  const signature = `${endDate}|${days.map((d) => (d ? "1" : "0")).join("")}|${sumKey}`;

  return { summary, endDate, days, signature };
}
