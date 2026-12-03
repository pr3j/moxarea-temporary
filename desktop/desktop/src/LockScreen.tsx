import { useEffect, useRef, useState } from "react";
import { t, useI18n } from "./i18n";
import { api, errorText, type AuthMethodInfo, type AuthMethodSpec, type VaultStatus } from "./api";
import { EyeIcon, EyeOffIcon, ShieldIcon } from "./icons";
import { GauntletWalk, MethodEditor } from "./auth";

export function PassInput(props: {
  value: string;
  onChange: (v: string) => void;
  placeholder: string;
  autoFocus?: boolean;
}) {
  const [show, setShow] = useState(false);
  return (
    <div className="pass-wrap">
      <input
        type={show ? "text" : "password"}
        autoFocus={props.autoFocus}
        placeholder={props.placeholder}
        value={props.value}
        onChange={(e) => props.onChange(e.target.value)}
      />
      <button
        type="button"
        className="icon pass-eye"
        title={show ? t("پنهان کردن رمز") : t("نمایش رمز")}
        aria-label={show ? t("پنهان کردن رمز") : t("نمایش رمز")}
        onClick={() => setShow(!show)}
      >
        {show ? <EyeOffIcon size={17} /> : <EyeIcon size={17} />}
      </button>
    </div>
  );
}

function Forgot(props: { onBack: () => void; onWiped: () => void }) {
  const [hint, setHint] = useState<string | null>(null);
  const [confirm, setConfirm] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const word = t("حذف");

  useEffect(() => {
    api.vaultHint().then(setHint).catch(() => setHint(""));
  }, []);

  const wipe = async () => {
    setBusy(true);
    setError(null);
    try {
      await api.vaultWipe();
      props.onWiped();
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <form
      className="lock-box"
      onSubmit={(e) => {
        e.preventDefault();
        if (confirm === word && !busy) void wipe();
      }}
    >
      <div className="lock-icon"><ShieldIcon size={40} /></div>
      <h2>{t("رمز را فراموش کرده‌ام")}</h2>
      <p className="warn">
        {t("بدون رمز قبلی، داده‌ها قابل بازیابی نیستند. اگر پشتیبان رمزگذاری‌شده دارید، همه‌چیز را پاک کنید، رمز جدید بسازید و پشتیبان را برگردانید.")}
      </p>
      <div className="card hint-card">
        <span className="muted">{t("راهنمای رمز")}</span>
        <b>{hint === null ? "…" : hint === "" ? t("راهنمایی ثبت نشده است") : hint}</b>
      </div>
      <label className="field">
        <span>{t("برای تأیید، بنویسید: {word}", { word })}</span>
        <input value={confirm} onChange={(e) => setConfirm(e.target.value)} />
      </label>
      {error && <div className="err">{error}</div>}
      <button className="danger danger-solid" type="submit" disabled={confirm !== word || busy}>
        {busy ? t("لطفاً صبر کنید…") : t("مطمئنم؛ همه‌چیز را پاک کن")}
      </button>
      <button type="button" onClick={props.onBack}>{t("بازگشت")}</button>
    </form>
  );
}

/** First-run wizard: build the whole unlock lineup. */
function CreateVault(props: { onDone: () => void }) {
  const [methods, setMethods] = useState<AuthMethodSpec[]>([
    { id: "", kind: "password", label: "", question: "", secret: "" },
  ]);
  const [hint, setHint] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const complete =
    methods.length > 0 &&
    methods.every((m) => m.secret !== "" && (m.kind !== "question" || m.question.trim() !== ""));

  const submit = async () => {
    setBusy(true);
    setError(null);
    try {
      await api.vaultCreate(methods, hint.trim() === "" ? null : hint.trim());
      props.onDone();
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <form
      className="lock-box wide"
      onSubmit={(e) => {
        e.preventDefault();
        if (complete && !busy) void submit();
      }}
    >
      <div className="lock-icon"><img src="/logo.png" alt="Moxarea" width={64} height={64} /></div>
      <h2>{t("ساخت روش‌های ورود")}</h2>
      <p className="warn">
        {t("روش‌ها را به ترتیب دلخواه بچینید. برای ورود باید همهٔ آن‌ها را پشت‌سرهم و درست وارد کنید؛ اگر یکی اشتباه شود، از اول شروع می‌شود.")}{" "}
        <b>{t("در صورت فراموشی، راهی برای بازیابی اطلاعات وجود ندارد.")}</b>
      </p>
      <MethodEditor methods={methods} onChange={setMethods} />
      <label className="field">
        <span>{t("راهنما (اختیاری؛ هرگز خود رمز را ننویسید)")}</span>
        <input value={hint} onChange={(e) => setHint(e.target.value)} placeholder={t("مثلاً: اسم مدرسه‌ام")} />
      </label>
      {error && <div className="err">{error}</div>}
      <button className="primary" type="submit" disabled={!complete || busy}>
        {busy ? t("لطفاً صبر کنید…") : t("ایجاد و ورود")}
      </button>
    </form>
  );
}

/** Unlock: walk the stored lineup. */
function UnlockVault(props: { onUnlocked: () => void; onForgot: () => void }) {
  const [methods, setMethods] = useState<AuthMethodInfo[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const reset = useRef(0);

  useEffect(() => {
    api.vaultMethods().then(setMethods).catch((e) => setError(errorText(e)));
  }, []);

  const attempt = async (secrets: string[]) => {
    setBusy(true);
    setError(null);
    try {
      await api.vaultUnlockChain(secrets);
      props.onUnlocked();
    } catch (e) {
      setError(errorText(e));
      reset.current += 1; // wrong anywhere -> start over from the first method
      setMethods((m) => (m ? [...m] : m));
    } finally {
      setBusy(false);
    }
  };

  if (error && methods === null) return <p className="err">{error}</p>;

  return (
    <div className="lock-box">
      <div className="lock-icon"><img src="/logo.png" alt="Moxarea" width={64} height={64} /></div>
      <h2>{t("ورود به برنامه")}</h2>
      {methods === null ? (
        <p className="muted">{t("در حال بارگذاری…")}</p>
      ) : (
        <GauntletWalk
          methods={methods}
          submitLabel={busy ? t("لطفاً صبر کنید…") : t("ورود")}
          resetSignal={reset.current}
          onComplete={(s) => void attempt(s)}
        />
      )}
      {error && methods !== null && <div className="err">{error}</div>}
      <button type="button" className="link-btn" onClick={props.onForgot}>
        {t("رمز را فراموش کرده‌ام")}
      </button>
    </div>
  );
}

export default function LockScreen(props: { status: Exclude<VaultStatus, "unlocked">; onUnlocked: () => void }) {
  useI18n();
  const creating = props.status === "uninitialized";
  const [forgot, setForgot] = useState(false);

  if (forgot && !creating) {
    return (
      <div className="lock">
        <Forgot
          onBack={() => setForgot(false)}
          onWiped={() => {
            setForgot(false);
            window.location.reload();
          }}
        />
      </div>
    );
  }

  return (
    <div className="lock">
      {creating ? (
        <CreateVault onDone={props.onUnlocked} />
      ) : (
        <UnlockVault onUnlocked={props.onUnlocked} onForgot={() => setForgot(true)} />
      )}
    </div>
  );
}
