import { t } from "./i18n";
import { isoToJalali, toFa } from "./jalali";

/** One structured line of the technical `history.log` (English keys on disk). */
export interface HistoryEvent {
  at?: string;
  kind: string;
  table?: string;
  id?: string;
  label?: string;
  name?: string;
  text?: string;
}

const itemName = (table: string): string => {
  switch (table) {
    case "notices":
      return t("اخطار");
    case "actions":
      return t("اقدام");
    case "payments":
      return t("پرداخت");
    case "attachments":
      return t("پیوست");
    case "notes":
      return t("یادداشت");
    case "todos":
      return t("کار");
    case "templates":
      return t("قالب");
    default:
      return t("پرونده");
  }
};

/** A friendly sentence in the user's language (the file itself stays technical). */
export function historyText(e: HistoryEvent): string {
  const table = e.table ?? "";
  const name = e.name ?? "";
  switch (e.kind) {
    case "attach":
      return t("پیوست «{name}» افزوده شد", { name });
    case "download":
      return t("نسخه‌ای از «{name}» ذخیره شد", { name });
    case "supplement":
      return t("نظریه تکمیلی ساخته شد");
    case "create":
      return table === "cases" ? t("پرونده ساخته شد") : t("«{item}» ثبت شد", { item: itemName(table) });
    case "save":
      return table === "cases" ? t("پرونده ویرایش شد") : t("«{item}» ویرایش شد", { item: itemName(table) });
    case "remove":
      return table === "cases" ? t("پرونده حذف شد") : t("«{item}» حذف شد", { item: itemName(table) });
    default:
      return e.text ?? "";
  }
}

/** `2026-10-19T05:15:33Z` -> `۱۴۰۵/۰۷/۲۷ − ۰۸:۴۵` in the current language. */
export function historyWhen(at?: string): string {
  if (!at) return "";
  const date = isoToJalali(at);
  const d = new Date(at);
  if (Number.isNaN(d.getTime())) return date;
  const time = toFa(`${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`);
  return date ? `${date} − ${time}` : time;
}
