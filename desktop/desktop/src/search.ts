import { toLatin } from "./jalali";
import type { CaseRow } from "./types";

export interface SearchOp {
  key: string; // normalised english key
  value: string;
  negate: boolean;
}

export interface SearchQuery {
  text: string[];
  ops: SearchOp[];
}

/** Field and flag keys, in Persian and English (think x.com search operators). */
const KEY_ALIASES: Record<string, string> = {
  "شعبه": "branch", "branch": "branch",
  "وضعیت": "status", "status": "status",
  "فوری": "urgent", "urgent": "urgent",
  "سررسید": "overdue", "overdue": "overdue",
  "دستمزد": "fee", "fee": "fee",
  "اقدام": "action", "action": "action",
  "محل": "place", "place": "place", "location": "place",
  "طرف": "party", "party": "party", "parties": "party",
  "تکلیف": "duty", "duty": "duty",
};

const TRUE_VALUES = new Set(["بله", "true", "1", "دارد", "هست", "yes"]);
const FALSE_VALUES = new Set(["خیر", "false", "0", "ندارد", "نیست", "no"]);

const STATUS_VALUES: Record<string, string> = {
  "باز": "open", "open": "open",
  "تمام‌شده": "done", "تمام شده": "done", "done": "done", "تمامشده": "done",
};

const FEE_VALUES: Record<string, string> = {
  "پرداخت‌نشده": "unpaid", "پرداخت نشده": "unpaid", "unpaid": "unpaid",
  "بخشی": "partial", "بخشی پرداخت شده": "partial", "partial": "partial",
  "پرداخت‌شده": "paid", "پرداخت شده": "paid", "paid": "paid",
};

/** Splits on whitespace but keeps "quoted phrases" together; a leading `-` negates. */
export function parseSearch(q: string): SearchQuery {
  const text: string[] = [];
  const ops: SearchOp[] = [];
  const re = /(-?)"([^"]+)"|(-?)(\S+)/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(q)) !== null) {
    const negate = m[1] === "-" || m[3] === "-";
    const raw = m[2] ?? m[4] ?? "";
    if (!raw) continue;
    const colon = raw.indexOf(":");
    if (colon > 0) {
      const alias = KEY_ALIASES[raw.slice(0, colon).toLowerCase()];
      const value = raw.slice(colon + 1).replace(/^"|"$/g, "");
      if (alias && value) {
        ops.push({ key: alias, value, negate });
        continue;
      }
    } else {
      // a bare flag word (فوری، سررسید…) means "flag is true"
      const alias = KEY_ALIASES[raw.toLowerCase()];
      if (alias && ["urgent", "overdue"].includes(alias)) {
        ops.push({ key: alias, value: "بله", negate });
        continue;
      }
    }
    text.push((negate ? "-" : "") + raw);
  }
  return { text, ops };
}

function asText(v: unknown): string {
  return toLatin(typeof v === "string" ? v : v == null ? "" : String(v));
}

function matchOp(r: CaseRow, op: SearchOp): boolean {
  const v = op.value.trim();
  const hit = (ok: boolean) => (op.negate ? !ok : ok);
  switch (op.key) {
    case "branch": return hit(asText(r.branch).includes(toLatin(v)));
    case "place": return hit(asText(r.location).includes(toLatin(v)));
    case "party": return hit(asText(r.parties).includes(toLatin(v)));
    case "duty": return hit(asText(r.duty).includes(toLatin(v)));
    case "status": {
      const want = STATUS_VALUES[toLatin(v).toLowerCase()] ?? STATUS_VALUES[v];
      if (!want) return true; // unknown value: don't nuke the results
      return hit(r.status === want);
    }
    case "urgent":
    case "overdue": {
      const n = op.key === "urgent" ? r.urgent_open : r.overdue_count;
      const lv = toLatin(v).toLowerCase();
      if (TRUE_VALUES.has(v) || TRUE_VALUES.has(lv)) return hit(n > 0);
      if (FALSE_VALUES.has(v) || FALSE_VALUES.has(lv)) return hit(n === 0);
      return true;
    }
    case "fee": {
      const want = FEE_VALUES[toLatin(v).toLowerCase()] ?? FEE_VALUES[v];
      if (!want) return true;
      return hit(r.fee_status === want);
    }
    case "action": {
      const lv = toLatin(v).toLowerCase();
      if (TRUE_VALUES.has(v) || TRUE_VALUES.has(lv)) return hit(r.action_count > 0);
      if (FALSE_VALUES.has(v) || FALSE_VALUES.has(lv)) return hit(r.action_count === 0);
      return true;
    }
    default: return true;
  }
}

/** Every free-text token must appear somewhere; every operator must match. */
export function matchCase(r: CaseRow, q: SearchQuery): boolean {
  const blob = asText(
    [r.archive_no, r.branch, r.duty, r.description, r.parties, r.location].join(" "),
  );
  for (let tok of q.text) {
    let negate = false;
    if (tok.startsWith("-")) {
      negate = true;
      tok = tok.slice(1);
    }
    if (!tok) continue;
    const found = blob.includes(toLatin(tok));
    if (negate ? found : !found) return false;
  }
  for (const op of q.ops) if (!matchOp(r, op)) return false;
  return true;
}
