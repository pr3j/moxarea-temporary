import jalaali from "jalaali-js";
import { getLang, t } from "./i18n";

const FA = "۰۱۲۳۴۵۶۷۸۹";
const AR = "٠١٢٣٤٥٦٧٨٩";
const pad = (n: number) => String(n).padStart(2, "0");

export const toLatin = (s: string) =>
  s.replace(/[۰-۹]/g, (d) => String(FA.indexOf(d))).replace(/[٠-٩]/g, (d) => String(AR.indexOf(d)));

/** Persian digits in Persian mode, plain digits in English mode. */
export const toFa = (v: string | number) => (getLang() === "fa" ? String(v).replace(/\d/g, (d) => FA[+d]) : String(v));

export function todayIso(): string {
  const d = new Date();
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/** Gregorian ISO (yyyy-mm-dd) -> Jalali display with Persian digits. */
export function isoToJalali(iso?: string | null): string {
  if (!iso || iso.length < 10) return "";
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number);
  if (!y || !m || !d) return "";
  const j = jalaali.toJalaali(y, m, d);
  return toFa(`${j.jy}/${pad(j.jm)}/${pad(j.jd)}`);
}

/** Whole days elapsed since an ISO date (negative when the date is in the future); null if unknown. */
export function daysSince(iso?: string | null): number | null {
  if (!iso || iso.length < 10) return null;
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number);
  if (!y || !m || !d) return null;
  const now = new Date();
  const today = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
  try {
    return Math.round((today - Date.UTC(y, m - 1, d)) / 86_400_000);
  } catch {
    return null;
  }
}

/** "۱۲ روز از ابلاغ" / "امروز" / "۳ روز دیگر" for a notified_on date; "" when unknown. */
export function notifiedAgoLabel(iso?: string | null): string {
  const n = daysSince(iso);
  if (n === null) return "";
  if (n > 0) return t("{n} روز از ابلاغ", { n: toFa(n) });
  if (n === 0) return t("امروز");
  return t("{n} روز دیگر", { n: toFa(-n) });
}

/** Jalali input (yyyy/mm/dd, any digits) -> Gregorian ISO, or null if invalid. */
export function jalaliToIso(input: string): string | null {
  const m = /^(\d{4})[/\-.](\d{1,2})[/\-.](\d{1,2})$/.exec(toLatin(input.trim()));
  if (!m) return null;
  const [jy, jm, jd] = [Number(m[1]), Number(m[2]), Number(m[3])];
  if (!jalaali.isValidJalaaliDate(jy, jm, jd)) return null;
  const g = jalaali.toGregorian(jy, jm, jd);
  return `${g.gy}-${pad(g.gm)}-${pad(g.gd)}`;
}
