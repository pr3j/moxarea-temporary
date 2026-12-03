import { useEffect, useRef, useState } from "react";
import { t } from "./i18n";
import { api, errorText, type AuthKind, type AuthMethodInfo, type AuthMethodSpec } from "./api";
import { Field, Modal } from "./Dialogs";
import { PassInput } from "./LockScreen";
import { PlusIcon, TrashIcon } from "./icons";

const KINDS: AuthKind[] = ["password", "pin", "pattern", "question"];

const kindName = (k: AuthKind): string =>
  k === "password" ? t("رمز عبور") : k === "pin" ? t("رمز عددی (PIN)") : k === "pattern" ? t("الگوی هندسی") : t("پرسش و پاسخ");

const weakKind = (k: AuthKind) => k === "pin" || k === "pattern";

const emptySpec = (kind: AuthKind): AuthMethodSpec => ({
  id: "",
  kind,
  label: "",
  question: kind === "question" ? "" : "",
  secret: "",
});

/** A 3×3 pattern lock. The secret is the visited cells joined with commas, e.g. "0,1,2,5,8". */
export function PatternPad(props: { value: string; onChange: (v: string) => void }) {
  const path = props.value ? props.value.split(",").filter((s) => s !== "") : [];
  const toggle = (i: number) => {
    const s = String(i);
    if (path.includes(s)) {
      props.onChange(path.filter((x) => x !== s).join(",")); // undo back to here
    } else {
      props.onChange([...path, s].join(","));
    }
  };
  return (
    <div className="pattern-pad">
      {Array.from({ length: 9 }, (_, i) => {
        const order = path.indexOf(String(i));
        return (
          <button
            type="button"
            key={i}
            className={"pattern-dot" + (order >= 0 ? " on" : "")}
            onClick={() => toggle(i)}
            aria-label={t("خانهٔ {n}", { n: String(i + 1) })}
          >
            {order >= 0 ? order + 1 : ""}
          </button>
        );
      })}
    </div>
  );
}

/** One secret input, shaped by the method's kind. */
export function SecretInput(props: {
  kind: AuthKind;
  value: string;
  onChange: (v: string) => void;
  autoFocus?: boolean;
  placeholder?: string;
}) {
  if (props.kind === "pattern") return <PatternPad value={props.value} onChange={props.onChange} />;
  if (props.kind === "pin")
    return (
      <input
        className="pin-input"
        inputMode="numeric"
        autoFocus={props.autoFocus}
        value={props.value}
        placeholder={props.placeholder ?? t("حداقل ۴ رقم")}
        onChange={(e) => props.onChange(e.target.value.replace(/[^\d۰-۹٠-٩]/g, ""))}
      />
    );
  return (
    <PassInput
      autoFocus={props.autoFocus}
      value={props.value}
      onChange={props.onChange}
      placeholder={props.placeholder ?? (props.kind === "password" ? t("رمز عبور") : t("پاسخ"))}
    />
  );
}

/** Edits an ordered lineup: kinds, labels, questions and secrets, with reorder/delete. */
export function MethodEditor(props: {
  methods: AuthMethodSpec[];
  onChange: (m: AuthMethodSpec[]) => void;
}) {
  const set = (i: number, patch: Partial<AuthMethodSpec>) =>
    props.onChange(props.methods.map((m, j) => (j === i ? { ...m, ...patch } : m)));
  const move = (i: number, dir: -1 | 1) => {
    const j = i + dir;
    if (j < 0 || j >= props.methods.length) return;
    const next = [...props.methods];
    [next[i], next[j]] = [next[j], next[i]];
    props.onChange(next);
  };
  const weak = props.methods.some((m) => weakKind(m.kind));
  return (
    <div className="auth-editor">
      {props.methods.map((m, i) => (
        <div className="auth-method" key={m.id || `new-${i}`}>
          <div className="auth-method-head">
            <span className="auth-step-no">{i + 1}</span>
            <select value={m.kind} onChange={(e) => set(i, { kind: e.target.value as AuthKind, secret: "" })}>
              {KINDS.map((k) => (
                <option key={k} value={k}>
                  {kindName(k)}
                </option>
              ))}
            </select>
            <input
              className="auth-label"
              value={m.label}
              placeholder={t("برچسب (اختیاری)")}
              onChange={(e) => set(i, { label: e.target.value })}
            />
            <div className="auth-method-btns">
              <button type="button" className="icon" disabled={i === 0} title={t("بالا")} onClick={() => move(i, -1)}>
                ↑
              </button>
              <button
                type="button"
                className="icon"
                disabled={i === props.methods.length - 1}
                title={t("پایین")}
                onClick={() => move(i, 1)}
              >
                ↓
              </button>
              <button
                type="button"
                className="icon danger"
                title={t("حذف این روش")}
                disabled={props.methods.length <= 1}
                onClick={() => props.onChange(props.methods.filter((_, j) => j !== i))}
              >
                <TrashIcon size={16} />
              </button>
            </div>
          </div>
          {m.kind === "question" && (
            <input
              className="auth-question"
              value={m.question}
              placeholder={t("پرسش (مثلاً: نام اولین مدرسه؟)")}
              onChange={(e) => set(i, { question: e.target.value })}
            />
          )}
          <SecretInput
            kind={m.kind}
            value={m.secret}
            placeholder={t("رمز این مرحله")}
            onChange={(v) => set(i, { secret: v })}
          />
        </div>
      ))}
      <div className="auth-add">
        {KINDS.map((k) => (
          <button type="button" className="chip" key={k} onClick={() => props.onChange([...props.methods, emptySpec(k)])}>
            <PlusIcon size={14} /> {kindName(k)}
          </button>
        ))}
      </div>
      {weak && (
        <p className="warn">
          {t("هشدار: روش‌های کوتاه مثل PIN و الگو، امنیت را پایین می‌آورند. برای امنیت بیشتر طولانی‌ترشان کنید یا رمز عبور هم اضافه کنید.")}
        </p>
      )}
    </div>
  );
}

/** Walks the lineup step by step. All secrets are returned together; a wrong one fails at the end. */
export function GauntletWalk(props: {
  methods: AuthMethodInfo[];
  submitLabel: string;
  resetSignal?: number;
  onComplete: (secrets: string[]) => void;
}) {
  const [step, setStep] = useState(0);
  const [values, setValues] = useState<string[]>(() => props.methods.map(() => ""));
  const n = props.methods.length;

  useEffect(() => {
    setStep(0);
    setValues(props.methods.map(() => ""));
  }, [props.resetSignal, props.methods]);

  if (n === 0) return null;
  const m = props.methods[Math.min(step, n - 1)];
  const value = values[step] ?? "";
  const canNext = value !== "";
  const setValue = (v: string) => setValues(values.map((x, i) => (i === step ? v : x)));
  const last = step === n - 1;

  return (
    <div className="gauntlet">
      {n > 1 && (
        <div className="gauntlet-progress">
          <span>{t("مرحله {a} از {b}", { a: String(step + 1), b: String(n) })}</span>
          <div className="gauntlet-dots">
            {props.methods.map((_, i) => (
              <i key={i} className={i <= step ? "on" : ""} />
            ))}
          </div>
        </div>
      )}
      <div className="gauntlet-prompt">
        <b>{m.label?.trim() ? m.label : kindName(m.kind)}</b>
        {m.kind === "question" && m.question && <span className="muted">، {m.question}</span>}
      </div>
      <SecretInput
        autoFocus
        kind={m.kind}
        value={value}
        onChange={setValue}
        placeholder={m.kind === "pattern" ? undefined : t("رمز این مرحله")}
      />
      <div className="row end gauntlet-actions">
        {step > 0 && <button type="button" onClick={() => setStep(step - 1)}>{t("مرحلهٔ قبل")}</button>}
        {!last ? (
          <button type="button" className="primary" disabled={!canNext} onClick={() => setStep(step + 1)}>
            {t("مرحلهٔ بعد")}
          </button>
        ) : (
          <button type="button" className="primary" disabled={!canNext} onClick={() => props.onComplete(values)}>
            {props.submitLabel}
          </button>
        )}
      </div>
    </div>
  );
}

/** Settings → edit the whole login lineup. Must first walk the current lineup. */
export function AuthLineupDialog(props: { onDone: () => void; onClose: () => void }) {
  const [methods, setMethods] = useState<AuthMethodInfo[] | null>(null);
  const [oldSecrets, setOldSecrets] = useState<string[] | null>(null);
  const [draft, setDraft] = useState<AuthMethodSpec[]>([]);
  const [hint, setHint] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const resetSignal = useRef(0);

  useEffect(() => {
    api.vaultMethods().then(setMethods).catch((e) => setError(errorText(e)));
    api.vaultHint().then(setHint).catch(() => {});
  }, []);

  const beginEdit = (secrets: string[]) => {
    if (!methods) return;
    setOldSecrets(secrets);
    setDraft(
      methods.map((m, i) => ({
        id: m.id,
        kind: m.kind,
        label: m.label ?? "",
        question: m.question ?? "",
        secret: secrets[i] ?? "",
      }))
    );
    setError(null);
  };

  const save = async () => {
    if (!oldSecrets) return;
    const incomplete = draft.some((d) => d.secret === "" || (d.kind === "question" && d.question.trim() === ""));
    if (incomplete) {
      setError(t("همهٔ روش‌ها باید رمز و (برای پرسش) متن پرسش داشته باشند."));
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await api.vaultUpdateLineup(oldSecrets, draft);
      await api.vaultSetHint(hint);
      props.onDone();
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal title={t("روش‌های ورود")} onClose={props.onClose}>
      {error && <div className="err">{error}</div>}
      {!methods ? (
        <p className="muted">{t("در حال بارگذاری…")}</p>
      ) : !oldSecrets ? (
        <>
          <p className="muted">{t("برای تغییر روش‌های ورود، ابتدا همهٔ مراحل فعلی را به ترتیب درست وارد کنید.")}</p>
          <GauntletWalk
            methods={methods}
            submitLabel={t("ادامهٔ ویرایش")}
            resetSignal={resetSignal.current}
            onComplete={beginEdit}
          />
        </>
      ) : (
        <>
          <Field label={t("راهنمای رمز")}>
            <input value={hint} onChange={(e) => setHint(e.target.value)} placeholder={t("مثلاً: اسم مدرسه‌ام")} />
          </Field>
          <MethodEditor methods={draft} onChange={setDraft} />
          <div className="row end">
            <button onClick={props.onClose}>{t("انصراف")}</button>
            <button className="primary" disabled={busy} onClick={() => void save()}>
              {busy ? t("لطفاً صبر کنید…") : t("ذخیرهٔ روش‌های ورود")}
            </button>
          </div>
        </>
      )}
    </Modal>
  );
}
