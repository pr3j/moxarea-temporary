import { open, save } from "@tauri-apps/plugin-dialog";
import { useMemo, useState } from "react";
import { api, errorText } from "./api";
import { useConfirm } from "./confirm";
import { t } from "./i18n";
import { useSettings } from "./settings";
import {
  BUILTIN_THEMES, HC_KEYS, HC_LABELS, SLOT_LABELS, THEME_KEYS, contrastRatio, cssVars, findTheme, isHex, newThemeId,
  parseThemeFile, resolveColors, resolveHighContrast, themeToFile, type Theme, type ThemeColors, type ThemeKey,
} from "./themes";
import { BackupIcon, RestoreIcon } from "./icons";

/** Status colours shown as a legend in the preview, in slot order. */
const PV_STATUS: [string, string][] = [
  ["--st-open", "پرونده باز"],
  ["--st-urgent", "فوری"],
  ["--st-overdue", "سررسید گذشته"],
  ["--st-no-action", "اقدام‌نشده"],
  ["--st-unpaid", "دستمزد پرداخت‌نشده"],
  ["--st-done", "تمام‌شده"],
  ["--st-visit", "بازدید"],
  ["--st-supplementary", "نظریه تکمیلی"],
];

/** A miniature of the real app drawn with the draft colours, so changes can be judged before applying. */
function Preview(props: { colors: ThemeColors }) {
  return (
    <div className="pv" style={cssVars(props.colors) as React.CSSProperties}>
      <div className="pv-side">
        <div className="pv-title">{t("موکساریا")}</div>
        <div className="pv-stats">
          <span className="pv-stat">۲</span>
          <span className="pv-stat pv-red">۱</span>
          <span className="pv-stat pv-warn">۳</span>
        </div>
        <div className="pv-input">{t("جست‌وجو…")}</div>
        <div className="pv-chips">
          <span className="pv-chip on">{t("باز")}</span>
          <span className="pv-chip">{t("فوری")}</span>
        </div>
        <div className="pv-chips pv-status">
          {PV_STATUS.map(([v, l]) => (
            <span key={v} className="pv-chip" style={{ background: `var(${v})`, color: "#fff" }}>{t(l)}</span>
          ))}
        </div>
        <div className="pv-case pv-urgent">
          <b>{t("بایگانی")} 1405-77</b>
          <span className="pv-badge">{t("فوری")}</span>
        </div>
        <div className="pv-case">
          <b>{t("بایگانی")} 1405-12</b>
          <span className="pv-badge pv-warnb">{t("سررسید گذشته")}</span>
        </div>
        <div className="pv-case">
          <b>{t("بایگانی")} 1404-90</b>
          <span className="pv-badge pv-soonb">{t("مهلت نزدیک")}</span>
        </div>
      </div>
      <div className="pv-main">
        <div className="pv-card">
          <b>{t("اخطارها و ابلاغ‌ها")}</b>
          <p className="pv-muted">{t("نمونه متن کم‌رنگ برای بررسی خوانایی")}</p>
          <div className="pv-btns">
            <span className="pv-btn pv-primary">{t("ذخیره")}</span>
            <span className="pv-btn">{t("انصراف")}</span>
            <span className="pv-btn pv-dangerb">{t("حذف")}</span>
          </div>
        </div>
      </div>
    </div>
  );
}

const SLOT_HINT_PAIRS: [ThemeKey, ThemeKey][] = [["ink", "bg"], ["ink", "card"], ["onBrand", "brand"]];

export default function ThemeStudio() {
  const { settings, update } = useSettings();
  const confirm = useConfirm();
  const custom = settings.custom_themes;
  const all: Theme[] = useMemo(() => [...BUILTIN_THEMES, ...custom], [custom]);
  const [selectedId, setSelectedId] = useState(settings.theme_id);
  const selected = findTheme(selectedId, custom);
  const [name, setName] = useState(selected.name);
  const [colors, setColors] = useState<ThemeColors>(resolveColors(selected));
  const [msg, setMsg] = useState("");

  const saved = resolveColors(selected);
  const dirty = THEME_KEYS.some((k) => colors[k] !== saved[k]) || name !== selected.name;
  const isBuiltin = !!selected.builtin;
  const label = (th: Theme) => (th.builtin ? t(th.name) : th.name);

  const select = (th: Theme) => {
    setSelectedId(th.id);
    setName(th.name);
    setColors(resolveColors(th));
    setMsg("");
  };

  /** Saves the draft: updates a custom theme in place, or creates a new one when a built-in is edited. */
  const saveDraft = async (apply: boolean) => {
    const cleanName = (isBuiltin ? `${t(selected.name)} (${t("نسخه من")})` : name).trim().slice(0, 60) || t("پوسته جدید");
    const id = isBuiltin ? newThemeId() : selected.id;
    const theme: Theme = { id, name: cleanName, colors: { ...colors } };
    const next = isBuiltin ? [...custom, theme] : custom.map((c) => (c.id === id ? theme : c));
    await update({ custom_themes: next, ...(apply ? { theme_id: id } : {}) });
    setSelectedId(id);
    setName(cleanName);
    setMsg(apply ? t("ذخیره و اعمال شد") : t("ذخیره شد"));
  };

  const applySaved = async () => {
    await update({ theme_id: selected.id });
    setMsg(t("اعمال شد"));
  };

  const del = async () => {
    if (isBuiltin || !(await confirm(t("حذف پوسته «{name}»؟", { name: selected.name })))) return;
    await update({ custom_themes: custom.filter((c) => c.id !== selected.id), ...(settings.theme_id === selected.id ? { theme_id: "light" } : {}) });
    select(BUILTIN_THEMES[0]);
  };

  const duplicate = async () => {
    const th: Theme = { id: newThemeId(), name: `${isBuiltin ? t(selected.name) : name} (${t("نسخه من")})`.slice(0, 60), colors: { ...colors } };
    await update({ custom_themes: [...custom, th] });
    select(th);
  };

  const importTheme = async () => {
    const picked = await open({ multiple: false, filters: [{ name: "Theme", extensions: ["json"] }] });
    if (!picked || Array.isArray(picked)) return;
    try {
      const th = parseThemeFile(await api.readTextFile(picked));
      if (!th) return setMsg(t("فایل پوسته معتبر نیست"));
      await update({ custom_themes: [...custom, th] });
      select(th);
      setMsg(t("پوسته وارد شد"));
    } catch (e) {
      setMsg(errorText(e));
    }
  };

  const exportTheme = async () => {
    const dest = await save({ defaultPath: `${name || "theme"}.json`, filters: [{ name: "Theme", extensions: ["json"] }] });
    if (!dest) return;
    try {
      await api.writeTextFile(dest, themeToFile({ name, colors }));
      setMsg(t("پوسته ذخیره شد"));
    } catch (e) {
      setMsg(errorText(e));
    }
  };

  const lowContrast = SLOT_HINT_PAIRS.filter(([a, b]) => contrastRatio(colors[a], colors[b]) < 4.5);

  return (
    <div className="studio">
      <div className="studio-list">
        {all.map((th) => (
          <button key={th.id} className={`theme-row ${th.id === selectedId ? "sel" : ""}`} onClick={() => select(th)}>
            <span className="grow">{label(th)}</span>
            {th.id === settings.theme_id && <span className="tag">{t("فعال")}</span>}
          </button>
        ))}
        <button className="tool" onClick={() => void importTheme()}><RestoreIcon size={15} /> {t("وارد کردن پوسته")}</button>
      </div>

      <div className="studio-edit">
        <div className="field">
          <span>{t("نام پوسته")}</span>
          <input value={isBuiltin ? t(selected.name) : name} disabled={isBuiltin} onChange={(e) => setName(e.target.value)} />
        </div>
        <div className="swatches">
          {THEME_KEYS.map((k) => (
            <label key={k} className="swatch">
              <input type="color" value={colors[k]} onChange={(e) => setColors({ ...colors, [k]: e.target.value })} />
              <span className="grow">{t(SLOT_LABELS[k])}</span>
              <input
                className={`hex ${isHex(colors[k]) ? "" : "invalid"}`}
                dir="ltr"
                value={colors[k]}
                onChange={(e) => isHex(e.target.value) && setColors({ ...colors, [k]: e.target.value.toLowerCase() })}
              />
            </label>
          ))}
        </div>
        {lowContrast.length > 0 && <p className="warn">{t("خوانایی بعضی رنگ‌ها کم است؛ متن و پس‌زمینه را از هم متمایزتر کنید.")}</p>}

        <fieldset className="hc-group">
          <legend>{t("کنتراست بالا")}</legend>
          <label className="check">
            <input
              type="checkbox"
              checked={settings.high_contrast}
              onChange={(e) => void update({ high_contrast: e.target.checked })}
            />
            {t("فعال")}
          </label>
          <small className="muted">
            {t("این گروه روی هر قالبی لایه می‌شود و می‌تواند جدا از قالب ویرایش شود.")}
          </small>
          <div className="swatches">
            {HC_KEYS.map((k) => {
              const effective = resolveHighContrast(colors, settings.hc_colors)[k];
              return (
                <label key={k} className="swatch">
                  <input
                    type="color"
                    value={effective}
                    onChange={(e) => void update({ hc_colors: { ...settings.hc_colors, [k]: e.target.value } })}
                  />
                  <span className="grow">{t(HC_LABELS[k])}</span>
                  <input
                    className={`hex ${isHex(effective) ? "" : "invalid"}`}
                    dir="ltr"
                    value={effective}
                    onChange={(e) => isHex(e.target.value) && void update({ hc_colors: { ...settings.hc_colors, [k]: e.target.value.toLowerCase() } })}
                  />
                </label>
              );
            })}
          </div>
          {Object.keys(settings.hc_colors).length > 0 && (
            <button onClick={() => void update({ hc_colors: {} })}>{t("بازگشت به پیش‌فرض")}</button>
          )}
        </fieldset>
        <Preview colors={colors} />
        <div className="row wrap">
          <button className="primary" disabled={!dirty && selected.id === settings.theme_id} onClick={() => void (dirty ? saveDraft(true) : applySaved())}>
            {dirty ? t("ذخیره و اعمال") : t("اعمال پوسته")}
          </button>
          <button disabled={!dirty} onClick={() => void saveDraft(false)}>{isBuiltin ? t("ذخیره به‌عنوان پوسته جدید") : t("ذخیره")}</button>
          <button onClick={() => void duplicate()}>{t("کپی")}</button>
          <button className="tool" onClick={() => void exportTheme()}><BackupIcon size={15} /> {t("خروجی پوسته")}</button>
          <button className="danger" disabled={isBuiltin} onClick={() => void del()}>{t("حذف پوسته")}</button>
        </div>
        {msg && <small className="muted">{msg}</small>}
      </div>
    </div>
  );
}
