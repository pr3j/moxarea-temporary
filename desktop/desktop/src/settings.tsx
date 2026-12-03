import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from "react";
import { api } from "./api";
import { I18nProvider, type Lang } from "./i18n";
import { applyHighContrast, applyTheme, findTheme, resolveColors, resolveHighContrast, type Theme } from "./themes";

export interface UserFont {
  id: string;
  family: string;
  file: string;
}

export interface AppSettings {
  language: Lang;
  theme_id: string;
  custom_themes: Theme[];
  startup: "off" | "normal" | "tray";
  close_to_tray: boolean;
  minimize_to_tray: boolean;
  page_size: number;
  reminders_while_locked: boolean;
  dock_side: "left" | "right";
  panel_side: "left" | "right";
  high_contrast: boolean;
  hc_colors: Record<string, string>;
  font_weight: number;
  font_title: number;
  font_subtitle: number;
  font_button: number;
  search_position: "top" | "bottom";
  panel_width: number;
  list_columns: number; // 0 = auto, 1..3 = fixed column count for the case list and notes grids
  fonts: UserFont[];
  font_title_family: string; // "" = bundled Dana; else a UserFont id
  font_text_family: string;
  font_button_family: string;
  last_notified: string;
  tray_ok?: boolean; // whether a system tray exists (read-only, from the backend)
}

const DEFAULTS: AppSettings = {
  language: "fa", theme_id: "light", custom_themes: [], startup: "off", close_to_tray: false,
  minimize_to_tray: false, page_size: 20, reminders_while_locked: true,
  dock_side: "right", panel_side: "right", high_contrast: false, hc_colors: {},
  font_weight: 400, font_title: 800, font_subtitle: 600,
  font_button: 600, search_position: "top", panel_width: 340, list_columns: 0, fonts: [],
  font_title_family: "", font_text_family: "", font_button_family: "",
  last_notified: "",
};

interface Ctx {
  settings: AppSettings;
  update: (patch: Partial<AppSettings>) => Promise<void>;
}
const SettingsCtx = createContext<Ctx | null>(null);

export const fontFamilyName = (id: string) => `mox-user-${id}`;

/** Registers user fonts with the browser (FontFace) so `--ff-*` can name them. */
async function ensureFonts(fonts: UserFont[]) {
  for (const f of fonts) {
    const name = fontFamilyName(f.id);
    if ([...document.fonts].some((x) => x.family === name)) continue;
    try {
      const bytes = await api.readFontFile(f.file);
      const face = new FontFace(name, bytes);
      await face.load();
      document.fonts.add(face);
    } catch {
      /* a missing file only means the font is skipped */
    }
  }
}

const cssFamily = (slot: string) => {
  if (!slot) return "'Dana', 'Vazirmatn', Tahoma, sans-serif";
  return `'${fontFamilyName(slot)}', 'Dana', Tahoma, sans-serif`;
};

/** Loads the remembered settings before anything is shown (language and theme are needed on the lock screen). */
export function SettingsProvider(props: { children: ReactNode }) {
  const [s, setS] = useState<AppSettings | null>(null);

  useEffect(() => {
    api.settingsGet().then((v) => setS({ ...DEFAULTS, ...v })).catch(() => setS(DEFAULTS));
  }, []);

  const update = useCallback(async (patch: Partial<AppSettings>) => {
    setS((prev) => (prev ? { ...prev, ...patch } : prev)); // optimistic; the backend reply is authoritative
    try {
      setS({ ...DEFAULTS, ...(await api.settingsSet(patch as Record<string, unknown>)) });
    } catch {
      /* keep the optimistic value */
    }
  }, []);

  useEffect(() => {
    if (!s) return;
    const colors = resolveColors(findTheme(s.theme_id, s.custom_themes));
    applyTheme(colors);
    // Layered on top of whichever theme is active; turning it off leaves the theme untouched.
    applyHighContrast(s.high_contrast ? resolveHighContrast(colors, s.hc_colors) : null);
  }, [s?.theme_id, s?.custom_themes, s?.high_contrast, s?.hc_colors]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    // Dana is a variable font: any weight 100..900 interpolates smoothly.
    const root = document.documentElement.style;
    root.setProperty("--font-wght", String(s?.font_weight ?? 400));
    root.setProperty("--fw-title", String(s?.font_title ?? 800));
    root.setProperty("--fw-sub", String(s?.font_subtitle ?? 600));
    root.setProperty("--fw-btn", String(s?.font_button ?? 600));
  }, [s?.font_weight, s?.font_title, s?.font_subtitle, s?.font_button]);

  useEffect(() => {
    // 0 keeps the width-driven auto-fill; 1..3 pins the column count of the archive grid
    const root = document.documentElement.style;
    if (s?.list_columns) root.setProperty("--list-fill", String(s.list_columns));
    else root.removeProperty("--list-fill");
  }, [s?.list_columns]);

  // user fonts: register, then point the per-element family variables at them
  useEffect(() => {
    const fonts = s?.fonts ?? [];
    void ensureFonts(fonts).then(() => {
      const root = document.documentElement.style;
      root.setProperty("--ff-title", cssFamily(s?.font_title_family ?? ""));
      root.setProperty("--ff-text", cssFamily(s?.font_text_family ?? ""));
      root.setProperty("--ff-btn", cssFamily(s?.font_button_family ?? ""));
    });
  }, [s?.fonts, s?.font_title_family, s?.font_text_family, s?.font_button_family]);

  if (!s) return <div style={{ padding: 40, textAlign: "center" }}>…</div>;
  return (
    <SettingsCtx.Provider value={{ settings: s, update }}>
      <I18nProvider lang={s.language}>{props.children}</I18nProvider>
    </SettingsCtx.Provider>
  );
}

export function useSettings(): Ctx {
  const c = useContext(SettingsCtx);
  if (!c) throw new Error("useSettings outside SettingsProvider");
  return c;
}
