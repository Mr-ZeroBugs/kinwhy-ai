export type Locale = "th" | "en";

export const WEEKDAYS: Record<Locale, readonly string[]> = {
  th: ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"],
  en: ["S", "M", "T", "W", "T", "F", "S"],
};

const SHORT_WEEKDAYS_EN = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] as const;

export const SHORT_MONTHS: Record<Locale, readonly string[]> = {
  th: ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."],
  en: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"],
};

export const FULL_MONTHS: Record<Locale, readonly string[]> = {
  th: [
    "มกราคม",
    "กุมภาพันธ์",
    "มีนาคม",
    "เมษายน",
    "พฤษภาคม",
    "มิถุนายน",
    "กรกฎาคม",
    "สิงหาคม",
    "กันยายน",
    "ตุลาคม",
    "พฤศจิกายน",
    "ธันวาคม",
  ],
  en: [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
  ],
};

const FULL_WEEKDAYS_TH = [
  "วันอาทิตย์",
  "วันจันทร์",
  "วันอังคาร",
  "วันพุธ",
  "วันพฤหัส",
  "วันศุกร์",
  "วันเสาร์",
];

export function fmtTime(ts: number, locale: Locale = "th"): string {
  const d = new Date(ts);
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  return locale === "en" ? `${hh}:${mm}` : `${hh}:${mm} น.`;
}

export function fmtHm(ts: number): string {
  const d = new Date(ts);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

export function fmtShortDate(ts: number, locale: Locale = "th"): string {
  const d = new Date(ts);
  if (locale === "en") {
    return `${SHORT_MONTHS.en[d.getMonth()]} ${d.getDate()}`;
  }
  return `${d.getDate()} ${SHORT_MONTHS.th[d.getMonth()]}`;
}

export function fmtFullDate(date: Date, locale: Locale = "th"): string {
  if (locale === "en") {
    return `${SHORT_WEEKDAYS_EN[date.getDay()]}, ${SHORT_MONTHS.en[date.getMonth()]} ${date.getDate()}, ${date.getFullYear()}`;
  }
  return `${FULL_WEEKDAYS_TH[date.getDay()]} ${date.getDate()} ${SHORT_MONTHS.th[date.getMonth()]} ${date.getFullYear() + 543}`;
}

export function fmtMonthYear(date: Date, locale: Locale = "th"): string {
  if (locale === "en") {
    return `${FULL_MONTHS.en[date.getMonth()]} ${date.getFullYear()}`;
  }
  return `${FULL_MONTHS.th[date.getMonth()]} ${date.getFullYear() + 543}`;
}

export function fmtThaiCalendarDate(dayKey: string, locale: Locale = "th"): string {
  const [y, m, d] = dayKey.split("-").map(Number);
  if (!y || !m || !d) return dayKey;
  if (locale === "en") {
    return `${SHORT_MONTHS.en[m - 1] ?? m} ${d}, ${y}`;
  }
  return `${d} ${SHORT_MONTHS.th[m - 1] ?? m} ${y + 543}`;
}

export function fmtCaptureRange(range: { from: number; to: number }, locale: Locale = "th"): string {
  const fromStr = `${fmtShortDate(range.from, locale)} ${fmtHm(range.from)}`;
  const toStr = `${fmtShortDate(range.to, locale)} ${fmtHm(range.to)}`;
  return locale === "en" ? `Captured ${fromStr} – ${toStr}` : `ถ่ายช่วง ${fromStr} – ${toStr}`;
}
