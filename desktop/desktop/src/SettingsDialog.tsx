import { useState } from "react";
import { open } from "@tauri-apps/plugin-dialog";
import { api, errorText, type ImportedFont } from "./api";
import { Modal } from "./Dialogs";
import { t } from "./i18n";
import { fontFamilyName, useSettings } from "./settings";
import { toFa } from "./jalali";
import { FontIcon, PaletteIcon, TrashIcon, WarnIcon } from "./icons";
import ThemeStudio from "./ThemeStudio";

type Tab = "general" | "theme" | "about" | "danger";

function WeightSlider(props: { label: string; value: number; preview: string; onChange: (v: number) => void }) {
  return (
    <label className="field">
      <span>{props.label}: {toFa(props.value)}</span>
      <input
        type="range" dir="ltr" min={100} max={900} step={50}
        value={props.value}
        onChange={(e) => props.onChange(Number(e.target.value))}
      />
      <span className="weight-preview" style={{ fontWeight: props.value }}>{props.preview}</span>
    </label>
  );
}

/** Every change is saved immediately and remembered for the next run (no Save button). */
export default function SettingsDialog(props: { onClose: () => void }) {
  const { settings: s, update } = useSettings();
  const [tab, setTab] = useState<Tab>("general");
  const [wipeConfirm, setWipeConfirm] = useState("");
  const [wipeError, setWipeError] = useState<string | null>(null);
  const [wipeBusy, setWipeBusy] = useState(false);
  const [fontError, setFontError] = useState<string | null>(null);
  const trayOk = s.tray_ok !== false;
  const wipeWord = t("حذف");

  const wipe = async () => {
    setWipeBusy(true);
    setWipeError(null);
    try {
      await api.deleteEverything();
      window.location.reload();
    } catch (e) {
      setWipeError(errorText(e));
    } finally {
      setWipeBusy(false);
    }
  };

  const importFont = async () => {
    setFontError(null);
    const src = await open({
      multiple: false,
      filters: [{ name: "Font", extensions: ["ttf", "otf", "woff", "woff2"] }],
    });
    if (!src || Array.isArray(src)) return;
    try {
      const f: ImportedFont = await api.importFontFile(src);
      await update({ fonts: [...s.fonts, f] });
    } catch (e) {
      setFontError(errorText(e));
    }
  };

  const removeFont = (id: string) => {
    void update({ fonts: s.fonts.filter((f) => f.id !== id) });
  };

  const familySelect = (label: string, key: "font_title_family" | "font_text_family" | "font_button_family") => (
    <label className="field">
      <span>{label}</span>
      <select value={s[key]} onChange={(e) => void update({ [key]: e.target.value })}>
        <option value="">{t("پیش‌فرض (دانا)")}</option>
        {s.fonts.map((f) => (
          <option key={f.id} value={f.id}>{f.family}</option>
        ))}
      </select>
    </label>
  );

  return (
    <Modal title={t("تنظیمات")} wide onClose={props.onClose}>
      <div className="tabs">
        <button className={tab === "general" ? "chip on" : "chip"} onClick={() => setTab("general")}>{t("عمومی")}</button>
        <button className={tab === "theme" ? "chip on" : "chip"} onClick={() => setTab("theme")}><PaletteIcon size={14} /> {t("پوسته (Theme Studio)")}</button>
        <button className={tab === "about" ? "chip on" : "chip"} onClick={() => setTab("about")}>{t("درباره")}</button>
        <button className={tab === "danger" ? "chip on chip-danger" : "chip chip-danger"} onClick={() => setTab("danger")}><WarnIcon size={14} /> {t("ناحیه خطر")}</button>
      </div>

      {tab === "general" && (
        <div className="settings-body">
          <fieldset>
            <legend>{t("زبان")}</legend>
            <label className="check"><input type="radio" name="lang" checked={s.language === "fa"} onChange={() => void update({ language: "fa" })} /> فارسی</label>
            <label className="check"><input type="radio" name="lang" checked={s.language === "en"} onChange={() => void update({ language: "en" })} /> English</label>
          </fieldset>

          <fieldset>
            <legend>{t("شروع با سیستم")}</legend>
            <label className="check"><input type="radio" name="startup" checked={s.startup === "off"} onChange={() => void update({ startup: "off" })} /> {t("اجرا نشود")}</label>
            <label className="check"><input type="radio" name="startup" checked={s.startup === "normal"} onChange={() => void update({ startup: "normal" })} /> {t("اجرا هنگام شروع سیستم")}</label>
            <label className="check"><input type="radio" name="startup" checked={s.startup === "tray"} onChange={() => void update({ startup: "tray" })} /> {t("اجرا هنگام شروع سیستم، در سینی")}</label>
            <small className="muted">{t("فقط یکی از این سه حالت فعال است.")}</small>
          </fieldset>

          <fieldset>
            <legend>{t("پنجره و سینی سیستم")}</legend>
            <label className="check"><input type="checkbox" disabled={!trayOk} checked={s.close_to_tray} onChange={(e) => void update({ close_to_tray: e.target.checked })} /> {t("با بستن پنجره، به سینی برود")}</label>
            <label className="check"><input type="checkbox" disabled={!trayOk} checked={s.minimize_to_tray} onChange={(e) => void update({ minimize_to_tray: e.target.checked })} /> {t("با کوچک کردن پنجره، به سینی برود")}</label>
            {!trayOk && <small className="err">{t("سینی سیستم در این دستگاه در دسترس نیست؛ این گزینه‌ها اثری ندارند.")}</small>}
            <label className="check"><input type="checkbox" checked={s.reminders_while_locked} onChange={(e) => void update({ reminders_while_locked: e.target.checked })} /> {t("رنگ آیکون سینی در حالت قفل هم به‌روز شود")}</label>
            <small className="muted">{t("برای این کار فقط تاریخ مهلت‌ها و تعدادشان (بدون هیچ اطلاعات پرونده) در یک فایل ساده کنار برنامه نگه‌داری می‌شود. اگر نمی‌خواهید، این گزینه را خاموش کنید.")}</small>
          </fieldset>

          <fieldset>
            <legend>{t("فهرست پرونده‌ها")}</legend>
            <label className="field">
              <span>{t("تعداد در هر صفحه")}</span>
              <select value={s.page_size} onChange={(e) => void update({ page_size: Number(e.target.value) })}>
                {[10, 20, 50, 100].map((m) => (
                  <option key={m} value={m}>{toFa(m)}</option>
                ))}
              </select>
            </label>
            <label className="field">
              <span>{t("ستون‌های فهرست")}</span>
              <select value={s.list_columns} onChange={(e) => void update({ list_columns: Number(e.target.value) })}>
                {[0, 1, 2, 3].map((c) => (
                  <option key={c} value={c}>{c === 0 ? t("خودکار") : toFa(c) + " " + t("ستون")}</option>
                ))}
              </select>
            </label>
          </fieldset>

          <fieldset>
            <legend><FontIcon size={14} /> {t("قلم‌های دستگاه")}</legend>
            <div className="row">
              <button onClick={() => void importFont()}><FontIcon size={14} /> {t("افزودن قلم (ttf, otf, woff)")}</button>
            </div>
            {s.fonts.length > 0 && (
              <div className="font-list">
                {s.fonts.map((f) => (
                  <div key={f.id} className="item">
                    <span className="grow" style={{ fontFamily: `'${fontFamilyName(f.id)}', 'Dana', Tahoma, sans-serif` }}>{f.family}</span>
                    <button className="icon" title={t("حذف قلم")} aria-label={t("حذف قلم")} onClick={() => removeFont(f.id)}>
                      <TrashIcon size={14} />
                    </button>
                  </div>
                ))}
              </div>
            )}
            {fontError && <small className="err">{fontError}</small>}
            {familySelect(t("قلم تیترها"), "font_title_family")}
            {familySelect(t("قلم متن"), "font_text_family")}
            {familySelect(t("قلم دکمه‌ها"), "font_button_family")}
            <small className="muted">{t("فایل قلم داخل خود برنامه کپی می‌شود؛ بعد از افزودن، از این فهرست انتخاب کنید.")}</small>
          </fieldset>

          <fieldset>
            <legend>{t("داک و قلم")}</legend>
            <label className="check">
              <input type="radio" name="dock" checked={s.dock_side === "right"} onChange={() => void update({ dock_side: "right" })} /> {t("داک راست")}
            </label>
            <label className="check">
              <input type="radio" name="dock" checked={s.dock_side === "left"} onChange={() => void update({ dock_side: "left" })} /> {t("داک چپ")}
            </label>
            <label className="check">
              <input type="radio" name="panel" checked={s.panel_side === "right"} onChange={() => void update({ panel_side: "right" })} /> {t("پنل پرونده‌ها راست")}
            </label>
            <label className="check">
              <input type="radio" name="panel" checked={s.panel_side === "left"} onChange={() => void update({ panel_side: "left" })} /> {t("پنل پرونده‌ها چپ")}
            </label>
            <label className="check">
              <input type="checkbox" checked={s.high_contrast} onChange={(e) => void update({ high_contrast: e.target.checked })} /> {t("کنتراست بالا (لبه‌ها و متن واضح‌تر)")}
            </label>
            <small className="muted">{t("رنگ‌های کنتراست بالا در بخش ظاهر قابل ویرایش است و روی هر قالبی اعمال می‌شود.")}</small>
            <label className="check">
              <input type="radio" name="searchpos" checked={s.search_position === "top"} onChange={() => void update({ search_position: "top" })} /> {t("جست‌وجو بالا")}
            </label>
            <label className="check">
              <input type="radio" name="searchpos" checked={s.search_position === "bottom"} onChange={() => void update({ search_position: "bottom" })} /> {t("جست‌وجو پایین")}
            </label>
            <WeightSlider label={t("ضخامت تیتر")} value={s.font_title} preview={t("موکساریا")} onChange={(v) => void update({ font_title: v })} />
            <WeightSlider label={t("ضخامت زیرتیتر")} value={s.font_subtitle} preview={t("اخطارها و ابلاغ‌ها")} onChange={(v) => void update({ font_subtitle: v })} />
            <WeightSlider label={t("ضخامت متن")} value={s.font_weight} preview={t("یک پرونده را انتخاب کنید یا پرونده جدید بسازید")} onChange={(v) => void update({ font_weight: v })} />
            <WeightSlider label={t("ضخامت دکمه")} value={s.font_button} preview={t("ذخیره")} onChange={(v) => void update({ font_button: v })} />
          </fieldset>
        </div>
      )}

      {tab === "theme" && <ThemeStudio />}

      {tab === "about" && (
        <div className="settings-body">
          <fieldset>
            <legend>{t("درباره برنامه")}</legend>
            <p>{t("موکساریا یک پیگیری آفلاین برای پرونده‌های کارشناسی دادگاه و ابلاغ‌هاست.")}</p>
            <p><strong>{t("توسعه‌دهنده:")}</strong> {t("محسن جعفری (mh3n.com) از DAHGAN (dahgan.com).")}</p>
            <p><strong>{t("نسخه:")}</strong> 0.1.0</p>
          </fieldset>
        </div>
      )}

      {tab === "danger" && (
        <div className="settings-body">
          <fieldset className="danger-zone">
            <legend><WarnIcon size={15} /> {t("حذف همه‌چیز")}</legend>
            <p className="warn danger-text">
              {t("با این کار صندوق، پایگاه‌داده و همه پیوست‌ها برای همیشه پاک می‌شوند. تنظیمات هم به حالت اول برمی‌گردد. این عمل قابل بازگشت نیست.")}
            </p>
            <label className="field">
              <span>{t("برای تأیید حذف، بنویسید: {word}", { word: wipeWord })}</span>
              <input value={wipeConfirm} onChange={(e) => setWipeConfirm(e.target.value)} />
            </label>
            {wipeError && <div className="err">{wipeError}</div>}
            <div className="row">
              <button
                className="danger danger-solid danger-big"
                disabled={wipeConfirm !== wipeWord || wipeBusy}
                onClick={() => void wipe()}
              >
                <WarnIcon size={16} /> {wipeBusy ? t("لطفاً صبر کنید…") : t("حذف همه‌چیز")}
              </button>
            </div>
          </fieldset>
        </div>
      )}

      <div className="row end"><button className="primary" onClick={props.onClose}>{t("بستن")}</button></div>
    </Modal>
  );
}
