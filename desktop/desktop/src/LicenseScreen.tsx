import { open } from "@tauri-apps/plugin-dialog";
import { useState } from "react";
import { api, errorText } from "./api";
import { useSettings } from "./settings";

const STR: Record<"fa" | "en", Record<string, string>> = {
  fa: {
    title: "مجوز استفاده",
    body: "برای استفاده از این برنامه به یک مجوز معتبر نیاز دارید. فایل مجوز دریافتی را انتخاب کنید.",
    pick: "انتخاب فایل مجوز",
    busy: "در حال بررسی…",
    ok: "مجوز با موفقیت فعال شد",
    invalid: "مجوز نامعتبر است",
  },
  en: {
    title: "License Required",
    body: "This application requires a valid license. Please select the license file you received.",
    pick: "Select License File",
    busy: "Verifying…",
    ok: "License activated successfully",
    invalid: "Invalid license",
  },
};

export default function LicenseScreen({ onLicensed }: { onLicensed: () => void }) {
  const { settings, update } = useSettings();
  const [lang, setLang] = useState<"fa" | "en">(settings?.language === "en" ? "en" : "fa");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const s = STR[lang];

  const pick = async () => {
    setErr(null);
    setMsg(null);
    const src = await open({ multiple: false, filters: [{ name: "License", extensions: ["json", "lic"] }] });
    if (!src || Array.isArray(src)) return;
    setBusy(true);
    try {
      const r = await api.activateLicense(src);
      if (r?.ok) {
        setMsg(s.ok);
        setTimeout(onLicensed, 800);
      } else {
        setErr(s.invalid);
      }
    } catch (e) {
      setErr(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  const switchLang = async (l: "fa" | "en") => {
    setLang(l);
    try { await update({ language: l }); } catch { /* ignore */ }
    document.documentElement.lang = l;
    document.documentElement.dir = l === "fa" ? "rtl" : "ltr";
  };

  return (
    <div className="lock-screen" style={{ display: "flex", flexDirection: "column", alignItems: "center", justifyContent: "center", gap: 16, padding: 24 }}>
      <div style={{ position: "absolute", top: 16, right: 16, display: "flex", gap: 8 }}>
        <button className="btn small" onClick={() => switchLang("fa")} disabled={lang === "fa"}>FA</button>
        <button className="btn small" onClick={() => switchLang("en")} disabled={lang === "en"}>EN</button>
      </div>
      <h2>{s.title}</h2>
      <p style={{ maxWidth: 420, textAlign: "center" }}>{s.body}</p>
      <button className="btn primary" onClick={pick} disabled={busy}>
        {busy ? s.busy : s.pick}
      </button>
      {msg && <div className="toast">{msg}</div>}
      {err && <div className="toast" style={{ background: "var(--danger, #c00)" }}>{err}</div>}
    </div>
  );
}
