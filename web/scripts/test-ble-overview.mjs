import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const srcRoot = path.resolve(__dirname, "../src");

// Resolve `@/*` and extensionless TS relative imports when running directly under Node.
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier.startsWith("@/")) {
      const resolved = path.join(srcRoot, specifier.slice(2)) + ".ts";
      return nextResolve(pathToFileURL(resolved).href, context);
    }
    if (specifier.startsWith(".") && !path.extname(specifier) && context.parentURL) {
      const parentDir = path.dirname(fileURLToPath(context.parentURL));
      const resolved = path.resolve(parentDir, `${specifier}.ts`);
      return nextResolve(pathToFileURL(resolved).href, context);
    }
    return nextResolve(specifier, context);
  },
});

const {
  addCalendarDaysYmd,
  buildBleOverviewSnapshot,
  encodeOverviewPackets,
  thaiDateYmd,
} = await import("../src/lib/ble-overview.ts");

const hex = (bytes) => Buffer.from(bytes).toString("hex");

// 1. Golden vectors matching KinWhy-Overview-210/test.mjs
const summary = { dateFrom: 20261215, dateTo: 20261215, veg: 40, carb: 35, protein: 25 };
const days = [true, true, false, true, false, true, true];
assert.deepEqual(
  encodeOverviewPackets(1, summary, 20261215, days).map(hex),
  ["4f56000100010135295f0135295f282319", "574b0135295f6b"],
);
assert.deepEqual(
  encodeOverviewPackets(2, null, 20261215, Array(7).fill(false)).map(hex),
  ["4f56000200000000000000000000000000", "574b0135295f00"],
);
assert.throws(() => encodeOverviewPackets(1, summary, 20260229, days));
assert.throws(() => encodeOverviewPackets(1, { ...summary, veg: 0 }, 20261215, days));

// 2. Calendar subtraction & Asia/Bangkok timezone boundaries
assert.equal(addCalendarDaysYmd(20261215, -6), 20261209);
assert.equal(addCalendarDaysYmd(20260301, -1), 20260228);
// 2026-12-14T17:30:00Z == 2026-12-15 00:30 Asia/Bangkok
assert.equal(thaiDateYmd(Date.parse("2026-12-14T17:30:00Z")), 20261215);
// 2026-12-14T16:30:00Z == 2026-12-14 23:30 Asia/Bangkok
assert.equal(thaiDateYmd(Date.parse("2026-12-14T16:30:00Z")), 20261214);

// 3. Snapshot builder: excludes needsDateConfirm, handles empty account & day rollover
const nowMs = Date.parse("2026-12-15T12:00:00+07:00");
const emptySnap = buildBleOverviewSnapshot([], "standard", nowMs);
assert.equal(emptySnap.summary, null);
assert.equal(emptySnap.endDate, 20261215);
assert.deepEqual(emptySnap.days, Array(7).fill(false));

const snap = buildBleOverviewSnapshot(
  [
    // Confirmed today meal
    {
      createdAt: Date.parse("2026-12-15T08:00:00+07:00"),
      status: "done",
      isFood: true,
      mealType: "main_meal",
      mealWeight: 1,
      ratio: { veg: 40, carb: 35, protein: 25 },
      needsDateConfirm: false,
    },
    // Unconfirmed date meal on 2026-12-13 must be excluded
    {
      createdAt: Date.parse("2026-12-13T12:00:00+07:00"),
      status: "done",
      isFood: true,
      mealType: "main_meal",
      mealWeight: 1,
      ratio: { veg: 50, carb: 25, protein: 25 },
      needsDateConfirm: true,
    },
    // Past day within 7 days (2026-12-09 -> bit 0)
    {
      createdAt: Date.parse("2026-12-09T19:00:00+07:00"),
      status: "done",
      isFood: true,
      mealType: "main_meal",
      mealWeight: 1,
      ratio: { veg: 20, carb: 50, protein: 30 },
    },
  ],
  "standard",
  nowMs,
);

assert.deepEqual(snap.summary, { dateFrom: 20261215, dateTo: 20261215, veg: 40, carb: 35, protein: 25 });
// 2026-12-09 (true), 10(F), 11(F), 12(F), 13(F - unconfirmed), 14(F), 15(true) => mask 0x41 = 65
assert.deepEqual(snap.days, [true, false, false, false, false, false, true]);
assert.deepEqual(
  encodeOverviewPackets(1, snap.summary, snap.endDate, snap.days).map(hex),
  ["4f56000100010135295f0135295f282319", "574b0135295f41"],
);

// Day rollover to 2026-12-16 shifts window to Dec 10..Dec 16 (Dec 9 falls out)
const nextDayMs = Date.parse("2026-12-16T00:05:00+07:00");
const rolloverSnap = buildBleOverviewSnapshot(
  [
    {
      createdAt: Date.parse("2026-12-15T08:00:00+07:00"),
      status: "done",
      isFood: true,
      mealType: "main_meal",
      mealWeight: 1,
      ratio: { veg: 40, carb: 35, protein: 25 },
    },
    {
      createdAt: Date.parse("2026-12-09T19:00:00+07:00"),
      status: "done",
      isFood: true,
      mealType: "main_meal",
      mealWeight: 1,
      ratio: { veg: 20, carb: 50, protein: 30 },
    },
  ],
  "standard",
  nextDayMs,
);
assert.equal(rolloverSnap.endDate, 20261216);
assert.deepEqual(rolloverSnap.days, [false, false, false, false, false, true, false]);
// Summary still reflects the latest day with records (2026-12-15)
assert.deepEqual(rolloverSnap.summary, { dateFrom: 20261215, dateTo: 20261215, veg: 40, carb: 35, protein: 25 });

console.log("Web ble-overview tests passed");
