import { useEffect, useState, type ReactNode } from "react";
import { t } from "./i18n";
import { api } from "./api";
import { actionKinds, expertTypes, feeStatuses, noticeKinds, paymentDestinations } from "./labels";
import { isoToJalali, jalaliToIso, todayIso } from "./jalali";
import type { CaseRow, Duty, Row } from "./types";

const text = (v: unknown) => (typeof v === "string" ? v : "");

export function Modal(props: { title: string; onClose: () => void; wide?: boolean; children: ReactNode }) {
  return (
    <div className="backdrop" onMouseDown={props.onClose}>
      <div className={props.wide ? "modal wide" : "modal"} onMouseDown={(e) => e.stopPropagation()}>
        <h3>{props.title}</h3>
        {props.children}
      </div>
    </div>
  );
}

export function Field(props: { label: string; children: ReactNode }) {
  return (
    <label className="field">
      <span>{props.label}</span>
      {props.children}
    </label>
  );
}

function JalaliInput(props: { label: string; value: string; onChange: (v: string) => void }) {
  const bad = props.value.trim() !== "" && jalaliToIso(props.value) === null;
  return (
    <Field label={props.label}>
      <div className="row">
        <input
          dir="ltr"
          value={props.value}
          placeholder={t("۱۴۰۵/۰۷/۱۵")}
          className={bad ? "invalid" : ""}
          onChange={(e) => props.onChange(e.target.value)}
        />
        <button type="button" onClick={() => props.onChange(isoToJalali(todayIso()))}>
          {t("امروز")}
        </button>
      </div>
      {bad && <small className="err">{t("تاریخ نامعتبر (مثال: 1405/07/15)")}</small>}
    </Field>
  );
}

const optionsOf = (m: Record<string, string>) =>
  Object.entries(m).map(([k, v]) => (
    <option key={k} value={k}>
      {t(v)}
    </option>
  ));

/** Small "قالب" dropdown: inserts a user template of the given kind (default first). */
export function TemplateButton(props: { kind: string; onApply: (body: string) => void }) {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [open, setOpen] = useState(false);
  useEffect(() => {
    if (!open || rows) return;
    api.templateRows().then(setRows).catch(() => setRows([]));
  }, [open, rows]);
  const of = (rows ?? []).filter((r) => r.kind === props.kind);
  of.sort((a, b) => Number(b.is_default === 1) - Number(a.is_default === 1));
  return (
    <span className="tpl-wrap">
      <button type="button" className="tpl-btn" title={t("درج قالب متن")} onClick={() => setOpen((v) => !v)}>
        {t("قالب")}
      </button>
      {open && (
        <div className="tpl-menu" onMouseLeave={() => setOpen(false)}>
          {of.length === 0 && <div className="muted pad">{t("قالبی برای این کار ساخته نشده")}</div>}
          {of.map((r) => (
            <button
              type="button"
              key={String(r.id)}
              onClick={() => {
                props.onApply(text(r.body));
                setOpen(false);
              }}
            >
              {text(r.name)}
              {r.is_default === 1 && <span className="badge sup-badge">{t("پیش‌فرض")}</span>}
            </button>
          ))}
        </div>
      )}
    </span>
  );
}

function Actions(props: { canSave: boolean; onSave: () => void; onClose: () => void }) {
  return (
    <div className="row end">
      <button onClick={props.onClose}>{t("انصراف")}</button>
      <button className="primary" disabled={!props.canSave} onClick={props.onSave}>
        {t("ذخیره")}
      </button>
    </div>
  );
}

function namesOf(json: unknown): string[] {
  try {
    const v = JSON.parse(typeof json === "string" && json ? json : "[]");
    return Array.isArray(v) ? v.map((x) => String(x)) : [];
  } catch {
    return [];
  }
}

/** Experts list: one name for the انفرادی type, several rows for the هیأتی type. */
function ExpertNames(props: { value: string[]; onChange: (v: string[]) => void; showAdd: boolean }) {
  const set = (i: number, v: string) => props.onChange(props.value.map((x, j) => (j === i ? v : x)));
  const remove = (i: number) => props.onChange(props.value.filter((_, j) => j !== i));
  return (
    <>
      {props.value.map((n, i) => (
        <div className="row" key={i}>
          <input value={n} placeholder={i === 0 ? t("نام کارشناس") : t("نام کارشناس {n}", { n: i + 1 })} onChange={(e) => set(i, e.target.value)} />
          {props.value.length > 1 && (
            <button type="button" onClick={() => remove(i)} title={t("حذف این نام")}>
              ✕
            </button>
          )}
        </div>
      ))}
      {props.showAdd && (
        <button type="button" onClick={() => props.onChange([...props.value, ""])}>
          + {t("افزودن کارشناس")}
        </button>
      )}
    </>
  );
}

export interface PartyContact {
  name: string;
  phone: string;
}

/** Reads the structured party list, falling back to the legacy `parties`/`phone` columns. */
export function contactsOf(json: unknown, parties: unknown, phone: unknown): PartyContact[] {
  try {
    const v = JSON.parse(typeof json === "string" && json ? json : "[]");
    if (Array.isArray(v) && v.length) {
      return v.map((x) => ({
        name: String((x as { name?: unknown })?.name ?? ""),
        phone: String((x as { phone?: unknown })?.phone ?? ""),
      }));
    }
  } catch {
    /* fall through to the legacy columns */
  }
  const names = (typeof parties === "string" ? parties : "")
    .split("\n")
    .map((s) => s.trim())
    .filter(Boolean);
  const ph = typeof phone === "string" ? phone.trim() : "";
  if (names.length) return names.map((n, i) => ({ name: n, phone: i === 0 ? ph : "" }));
  return ph ? [{ name: "", phone: ph }] : [];
}

const contactsToParties = (list: PartyContact[]): string =>
  list.map((c) => (c.phone ? `${c.name} - ${c.phone}` : c.name)).filter(Boolean).join("\n");

/** Paired parties: every person next to their own phone number. */
function PartyList(props: { value: PartyContact[]; onChange: (v: PartyContact[]) => void }) {
  const set = (i: number, patch: Partial<PartyContact>) =>
    props.onChange(props.value.map((x, j) => (j === i ? { ...x, ...patch } : x)));
  const remove = (i: number) => props.onChange(props.value.filter((_, j) => j !== i));
  return (
    <div className="party-list">
      {props.value.map((c, i) => (
        <div className="row party-row" key={i}>
          <input
            className="party-name"
            value={c.name}
            placeholder={t("نام طرف")}
            onChange={(x) => set(i, { name: x.target.value })}
          />
          <input
            className="party-phone"
            dir="ltr"
            inputMode="tel"
            value={c.phone}
            placeholder="09xx xxx xxxx"
            onChange={(x) => set(i, { phone: x.target.value })}
          />
          <button type="button" className="icon" title={t("حذف این طرف")} aria-label={t("حذف این طرف")} onClick={() => remove(i)}>
            ✕
          </button>
        </div>
      ))}
      {props.value.length === 0 && <small className="muted">{t("طرفی ثبت نشده")}</small>}
      <button type="button" onClick={() => props.onChange([...props.value, { name: "", phone: "" }])}>
        + {t("افزودن طرف")}
      </button>
    </div>
  );
}

export function CaseDialog(props: {
  existing?: CaseRow;
  /** Shown above the title bar; used for the supplementary flow. */
  title?: string;
  /** The duty field starts empty and is labelled as a brand-new assignment. */
  newDuty?: boolean;
  onSave: (values: Row) => void;
  onClose: () => void;
}) {
  const e = props.existing;
  const [archive, setArchive] = useState(text(e?.archive_no));
  const [branch, setBranch] = useState(text(e?.branch));
  const [date, setDate] = useState(isoToJalali(e ? text(e.notified_on) : todayIso()));
  const [duty, setDuty] = useState(text(e?.duty));
  const [desc, setDesc] = useState(text(e?.description));
  const [contacts, setContacts] = useState<PartyContact[]>(() => contactsOf(e?.party_contacts, e?.parties, e?.phone));
  const [location, setLocation] = useState(text(e?.location));
  const [type, setType] = useState(text(e?.expert_type) || "single");
  const [names, setNames] = useState<string[]>(namesOf(e?.expert_names));
  const [fee, setFee] = useState(text(e?.fee_status) || "unpaid");
  // Nothing is mandatory: a case may be registered now and completed later,
  // so an empty archive number / branch / date all save fine.
  const iso = date.trim() === "" ? "" : jalaliToIso(date);
  const valid = iso !== null;
  const panel = type === "panel";
  const shownNames = panel ? (names.length === 0 ? [""] : names) : [names[0] ?? ""];
  const title =
    props.title ?? (e ? (e.archive_no ? t("ویرایش پرونده، بایگانی {no}", { no: e.archive_no }) : t("ویرایش پرونده")) : t("پرونده جدید"));

  return (
    <Modal title={title} onClose={props.onClose} wide>
      <div className="form-grid">
        <Field label={t("شماره بایگانی")}>
          <input value={archive} onChange={(x) => setArchive(x.target.value)} />
        </Field>
        <Field label={t("نام شعبه")}>
          <input value={branch} onChange={(x) => setBranch(x.target.value)} />
        </Field>
        <JalaliInput label={t("تاریخ ابلاغ")} value={date} onChange={setDate} />
        <Field label={t("شهر / روستا / محل ملک")}>
          <input value={location} onChange={(x) => setLocation(x.target.value)} />
        </Field>
        <Field label={t("نوع کارشناسی")}>
          <select
            value={type}
            onChange={(x) => {
              setType(x.target.value);
              if (x.target.value === "panel" && names.length === 0) setNames([""]);
            }}
          >
            {optionsOf(expertTypes)}
          </select>
        </Field>
        <Field label={t("دستمزد کارشناسی")}>
          <select value={fee} onChange={(x) => setFee(x.target.value)}>{optionsOf(feeStatuses)}</select>
        </Field>
        <div className="field span2">
          <span>{panel ? t("نام کارشناسان (هیأتی)") : t("نام کارشناس")}</span>
          <ExpertNames
            value={shownNames}
            showAdd={panel}
            onChange={(v) => setNames(v)}
          />
        </div>
        <div className="field span2">
          <span>{t("طرفین پرونده")}</span>
          <PartyList value={contacts} onChange={setContacts} />
        </div>
      </div>
      <Field label={props.newDuty ? t("تکلیف کارشناسی جدید") : t("تکلیف کارشناس")}>
        <textarea rows={3} value={duty} onChange={(x) => setDuty(x.target.value)} />
        <TemplateButton kind="duty" onApply={(b) => setDuty((prev) => (prev.trim() ? `${prev}\n${b}` : b))} />
      </Field>
      <Field label={t("توضیحات")}>
        <textarea rows={3} value={desc} onChange={(x) => setDesc(x.target.value)} />
        <TemplateButton kind="description" onApply={(b) => setDesc((prev) => (prev.trim() ? `${prev}\n${b}` : b))} />
      </Field>
      <Actions
        canSave={valid}
        onClose={props.onClose}
        onSave={() => {
          const clean = contacts.map((c) => ({ name: c.name.trim(), phone: c.phone.trim() })).filter((c) => c.name || c.phone);
          props.onSave({
            archive_no: archive.trim(),
            branch: branch.trim(),
            notified_on: (iso ?? "") as string,
            duty: duty.trim(),
            description: desc.trim(),
            parties: contactsToParties(clean),
            party_contacts: JSON.stringify(clean),
            phone: clean.find((c) => c.phone)?.phone ?? "",
            location: location.trim(),
            expert_type: type,
            expert_names: JSON.stringify(shownNames.map((n) => n.trim()).filter(Boolean)),
            fee_status: fee,
            ...(e ? {} : { status: "open" }),
          });
        }}
      />
    </Modal>
  );
}

export function NoticeDialog(props: { existing?: Row; onSave: (v: Row) => void; onClose: () => void }) {
  const n = props.existing;
  const [kind, setKind] = useState(text(n?.kind) || "reminder");
  const [date, setDate] = useState(isoToJalali(n ? text(n.received_on) : todayIso()));
  const [due, setDue] = useState(isoToJalali(text(n?.due_on)));
  const [urgent, setUrgent] = useState(n?.urgent === 1);
  const [body, setBody] = useState(text(n?.text));
  // A date may be left empty: some details arrive later, so nothing is mandatory.
  const iso = date.trim() === "" ? "" : jalaliToIso(date);
  const dateOk = date.trim() === "" || iso !== null;
  const dueIso = due.trim() === "" ? null : jalaliToIso(due);
  const dueOk = due.trim() === "" || dueIso !== null;

  return (
    <Modal title={n ? t("ویرایش اخطار") : t("اخطار / ابلاغ جدید")} onClose={props.onClose}>
      <div className="form-grid">
        <Field label={t("نوع اخطار")}>
          <select value={kind} onChange={(x) => setKind(x.target.value)}>{optionsOf(noticeKinds)}</select>
        </Field>
        <JalaliInput label={t("تاریخ دریافت")} value={date} onChange={setDate} />
        <JalaliInput label={t("مهلت انجام (اختیاری)")} value={due} onChange={setDue} />
        <label className="check urgent self-center">
          <input type="checkbox" checked={urgent} onChange={(x) => setUrgent(x.target.checked)} />
          {t("فوری (دادگاه خواسته زودتر انجام شود)")}
        </label>
      </div>
      <Field label={t("متن / توضیح")}>
        <textarea rows={3} value={body} onChange={(x) => setBody(x.target.value)} />
        <TemplateButton kind="notice" onApply={(b) => setBody((prev) => (prev.trim() ? `${prev}\n${b}` : b))} />
      </Field>
      <Actions
        canSave={dateOk && dueOk}
        onClose={props.onClose}
        onSave={() =>
          props.onSave({
            kind,
            received_on: (iso ?? "") as string,
            due_on: dueIso,
            urgent: urgent ? 1 : 0,
            text: body.trim(),
            done: n?.done ?? 0,
          })
        }
      />
    </Modal>
  );
}

export function ActionDialog(props: { existing?: Row; onSave: (v: Row) => void; onClose: () => void }) {
  const a = props.existing;
  const [kind, setKind] = useState(text(a?.kind) || "visit");
  const [date, setDate] = useState(isoToJalali(a ? text(a.done_on) : todayIso()));
  const [note, setNote] = useState(text(a?.note));
  const [result, setResult] = useState(text(a?.result));
  const iso = date.trim() === "" ? "" : jalaliToIso(date);

  return (
    <Modal title={a ? t("ویرایش اقدام") : t("اقدام جدید")} onClose={props.onClose}>
      <div className="form-grid">
        <Field label={t("نوع اقدام")}>
          <select value={kind} onChange={(x) => setKind(x.target.value)}>{optionsOf(actionKinds)}</select>
        </Field>
        <JalaliInput label={t("تاریخ اقدام")} value={date} onChange={setDate} />
      </div>
      <Field label={t("یادداشت")}>
        <textarea rows={4} value={note} onChange={(x) => setNote(x.target.value)} />
        <TemplateButton kind="action" onApply={(b) => setNote((prev) => (prev.trim() ? `${prev}\n${b}` : b))} />
      </Field>
      <Field label={t("نتیجه")}>
        <textarea rows={2} value={result} onChange={(x) => setResult(x.target.value)} />
        <TemplateButton kind="result" onApply={(b) => setResult((prev) => (prev.trim() ? `${prev}\n${b}` : b))} />
      </Field>
      <Actions
        canSave={iso !== null}
        onClose={props.onClose}
        onSave={() => props.onSave({ kind, done_on: (iso ?? "") as string, note: note.trim(), result: result.trim() })}
      />
    </Modal>
  );
}

/**
 * Records a supplementary opinion on the *same* case: every earlier duty stays visible but
 * disabled, and the new one is numbered (نظریه تکمیلی ۱، ۲، …).
 */
export function DutyDialog(props: {
  previous: Duty[];
  labels: (d: Duty) => string;
  nextLabel: string;
  onSave: (text: string) => void;
  onClose: () => void;
}) {
  const [body, setBody] = useState("");
  return (
    <Modal title={t("نظریه تکمیلی")} onClose={props.onClose}>
      <p className="muted">{t("این متن در همین پرونده ثبت می‌شود و پرونده جدیدی ساخته نمی‌شود.")}</p>
      {props.previous.map((d) => (
        <Field key={d.n} label={props.labels(d)}>
          <textarea rows={2} value={d.text} disabled readOnly />
        </Field>
      ))}
      <Field label={props.nextLabel}>
        <textarea rows={4} value={body} onChange={(x) => setBody(x.target.value)} autoFocus />
      </Field>
      <Actions
        canSave={body.trim() !== ""}
        onClose={props.onClose}
        onSave={() => props.onSave(body.trim())}
      />
    </Modal>
  );
}

/** One installment of the expert fee: amount (free text), date, destination and note. */
export function PaymentDialog(props: { existing?: Row; onSave: (v: Row) => void; onClose: () => void }) {
  const p = props.existing;
  const [amount, setAmount] = useState(text(p?.amount));
  const [date, setDate] = useState(isoToJalali(text(p?.paid_on) || todayIso()));
  const [destination, setDestination] = useState(text(p?.destination) || "kanoon");
  const [note, setNote] = useState(text(p?.note));
  const iso = date.trim() === "" ? "" : jalaliToIso(date);
  return (
    <Modal title={p ? t("ویرایش پرداخت") : t("ثبت پرداخت")} onClose={props.onClose}>
      <div className="form-grid">
        <Field label={t("مبلغ (متن آزاد)")}>
          <input value={amount} onChange={(x) => setAmount(x.target.value)} placeholder={t("مثلاً: ۱۲٫۵۰۰٫۰۰۰ ریال")} />
        </Field>
        <JalaliInput label={t("تاریخ پرداخت")} value={date} onChange={setDate} />
        <Field label={t("مقصد پرداخت")}>
          <select value={destination} onChange={(x) => setDestination(x.target.value)}>{optionsOf(paymentDestinations)}</select>
        </Field>
      </div>
      <Field label={t("توضیح پرداخت")}>
        <textarea rows={2} value={note} onChange={(x) => setNote(x.target.value)} />
      </Field>
      <Actions
        canSave={iso !== null}
        onClose={props.onClose}
        onSave={() => props.onSave({ amount: amount.trim(), paid_on: iso || null, destination, note: note.trim() })}
      />
    </Modal>
  );
}
