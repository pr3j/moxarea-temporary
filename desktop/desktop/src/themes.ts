// Theme engine: colour slots, built-in themes, safe import/export, and applying a theme as CSS variables.

export const THEME_KEYS = [
  "bg", "card", "caseBg", "line", "ink", "muted", "brand", "onBrand", "hover",
  "danger", "dangerBg", "warn", "soon",
  "stAll", "stOpen", "stUrgent", "stOverdue", "stNoAction", "stUnpaid", "stDone", "stVisit", "stSupplementary",
] as const;
export type ThemeKey = (typeof THEME_KEYS)[number];
export type ThemeColors = Record<ThemeKey, string>;

export interface Theme {
  id: string;
  name: string;
  colors: Partial<ThemeColors>;
  builtin?: boolean;
}

/** Persian labels of the colour slots (also used as translation keys). */
export const SLOT_LABELS: Record<ThemeKey, string> = {
  bg: "پس‌زمینه برنامه",
  card: "کارت‌ها و پنجره‌ها",
  caseBg: "پس‌زمینه کارت پرونده",
  line: "خطوط و حاشیه‌ها",
  ink: "رنگ متن",
  muted: "متن کم‌رنگ",
  brand: "رنگ اصلی (دکمه‌ها)",
  onBrand: "متن روی رنگ اصلی",
  hover: "حالت انتخاب / روی ماوس",
  danger: "فوری / خطر",
  dangerBg: "پس‌زمینه موارد فوری",
  warn: "سررسید گذشته",
  soon: "مهلت نزدیک",
  stAll: "رنگ «همه»",
  stOpen: "رنگ پرونده باز",
  stUrgent: "رنگ فوری",
  stOverdue: "رنگ سررسید گذشته",
  stNoAction: "رنگ اقدام‌نشده",
  stUnpaid: "رنگ دستمزد پرداخت‌نشده",
  stDone: "رنگ انجام‌شده",
  stVisit: "رنگ بازدید",
  stSupplementary: "رنگ نظریه تکمیلی",
};

/** Status/pill palettes, tuned per brightness family so every built-in theme "supports all things". */
const STATUS_LIGHT = {
  stAll: "#607d8b", stOpen: "#546e7a", stUrgent: "#d32f2f", stOverdue: "#b71c1c",
  stNoAction: "#ef6c00", stUnpaid: "#5e35b1", stDone: "#2e7d32", stVisit: "#00897b", stSupplementary: "#00695c",
};
const STATUS_DARK = {
  stAll: "#90a4ae", stOpen: "#78909c", stUrgent: "#ff6b6b", stOverdue: "#ff8a80",
  stNoAction: "#ffb74d", stUnpaid: "#b39ddb", stDone: "#81c784", stVisit: "#4dd0e1", stSupplementary: "#4db6ac",
};
const STATUS_CONTRAST = {
  stAll: "#000000", stOpen: "#000000", stUrgent: "#b00000", stOverdue: "#7a0000",
  stNoAction: "#8a3b00", stUnpaid: "#4a1d8a", stDone: "#0a5c1e", stVisit: "#005f56", stSupplementary: "#004d40",
};

export const LIGHT: ThemeColors = {
  bg: "#f4f6f9", card: "#ffffff", caseBg: "#ffffff", line: "#dde3ea", ink: "#1d2733", muted: "#6b7785",
  brand: "#1f3a5f", onBrand: "#ffffff", hover: "#eef2f7",
  danger: "#d32f2f", dangerBg: "#fdeeee", warn: "#e65100", soon: "#f9a825",
  ...STATUS_LIGHT,
};

/** Builds a full theme: the 12 base slots plus the status palette, defaulting to LIGHT for gaps. */
function mk(base: Partial<ThemeColors>, status: Record<string, string>): ThemeColors {
  return { ...LIGHT, ...base, ...status, caseBg: base.caseBg ?? base.card ?? LIGHT.card };
}

// Inspired by the mh3nj VS Code theme family (Persian-named palettes).
const DARK = mk({
  bg: "#0f1620", card: "#18222f", line: "#2b394a", ink: "#e6edf5", muted: "#93a1b3",
  brand: "#3b6fd6", onBrand: "#ffffff", danger: "#ff6b6b", dangerBg: "#3a1d1f",
  warn: "#ff9a4d", soon: "#f2c14e", hover: "#223044",
}, STATUS_DARK);

const CONTRAST = mk({
  bg: "#ffffff", card: "#ffffff", line: "#000000", ink: "#000000", muted: "#333333",
  brand: "#000000", onBrand: "#ffffff", danger: "#b00000", dangerBg: "#ffe5e5",
  warn: "#8a3b00", soon: "#7a5b00", hover: "#e8e8e8",
}, STATUS_CONTRAST);

const FIROUZEH = mk({
  bg: "#284141", card: "#2e4a4a", line: "#1a2e2e", ink: "#e8f2f2", muted: "#7fa3a3",
  brand: "#e8907f", onBrand: "#20302f", danger: "#f26d6d", dangerBg: "#4a2b30",
  warn: "#e8a13c", soon: "#e8c53c", hover: "#33555a",
}, STATUS_DARK);

const ANAR = mk({
  bg: "#43262b", card: "#4c2d33", line: "#331b20", ink: "#f2e8e9", muted: "#a37f86",
  brand: "#ef8093", onBrand: "#3d2227", danger: "#f26d6d", dangerBg: "#552b31",
  warn: "#e8a13c", soon: "#e8c53c", hover: "#553137",
}, STATUS_DARK);

const YASI = mk({
  bg: "#2a2742", card: "#332f4e", line: "#1d1b30", ink: "#e9e8f2", muted: "#8f8ab0",
  brand: "#9a86f0", onBrand: "#232038", danger: "#f26d6d", dangerBg: "#432d3a",
  warn: "#e8a13c", soon: "#e8c53c", hover: "#39355c",
}, STATUS_DARK);

const MOSS = mk({
  bg: "#2a3627", card: "#32402e", line: "#1e271c", ink: "#eaf2e8", muted: "#87a380",
  brand: "#82cf93", onBrand: "#22301f", danger: "#f26d6d", dangerBg: "#463028",
  warn: "#e8a13c", soon: "#d9c53c", hover: "#384a34",
}, STATUS_DARK);

const ZEYTOON = mk({
  bg: "#323f2a", card: "#3b4b32", line: "#242e1d", ink: "#ecf1e9", muted: "#93a483",
  brand: "#a9e789", onBrand: "#2a351f", danger: "#f26d6d", dangerBg: "#463028",
  warn: "#e8a13c", soon: "#d9c53c", hover: "#43573b",
}, STATUS_DARK);

const NILOFAR = mk({
  bg: "#293d40", card: "#31494d", line: "#1c2b2e", ink: "#e9f0f1", muted: "#7d9aa1",
  brand: "#7fd4ea", onBrand: "#1f3134", danger: "#f26d6d", dangerBg: "#463028",
  warn: "#e8a13c", soon: "#e8c53c", hover: "#37565c",
}, STATUS_DARK);

const SEPEHR = mk({
  bg: "#dadeee", card: "#e7ebf5", line: "#b9c1da", ink: "#080b17", muted: "#5c6584",
  brand: "#2442bc", onBrand: "#ffffff", danger: "#c62f3b", dangerBg: "#f6dfe2",
  warn: "#b25e09", soon: "#8a6d00", hover: "#c9d1e8",
}, STATUS_LIGHT);

const LINEN = mk({
  bg: "#efece7", card: "#f7f4ef", line: "#d8d0c2", ink: "#171108", muted: "#7d7264",
  brand: "#995d29", onBrand: "#ffffff", danger: "#b3341f", dangerBg: "#f3ddd3",
  warn: "#9a5b00", soon: "#7a6200", hover: "#e3dacb",
}, STATUS_LIGHT);

const BARAN = mk({
  bg: "#dfe3e9", card: "#eaeef3", line: "#b6beca", ink: "#0c0f13", muted: "#5f6b78",
  brand: "#2f79b1", onBrand: "#ffffff", danger: "#c62f3b", dangerBg: "#f2dbda",
  warn: "#a85e08", soon: "#7d6700", hover: "#c9d2dc",
}, STATUS_LIGHT);

const KAHROBA = mk({
  bg: "#eee5da", card: "#f5eee4", line: "#d6c6ae", ink: "#171008", muted: "#7d6f5c",
  brand: "#bc7a24", onBrand: "#ffffff", danger: "#b3341f", dangerBg: "#f3ddd3",
  warn: "#9a5b00", soon: "#7a6200", hover: "#e1d4bf",
}, STATUS_LIGHT);

export const BUILTIN_THEMES: Theme[] = [
  { id: "light", name: "روشن", colors: LIGHT, builtin: true },
  { id: "dark", name: "تیره", colors: DARK, builtin: true },
  { id: "contrast", name: "کنتراست بالا", colors: CONTRAST, builtin: true },
  { id: "firouzeh", name: "فیروزه", colors: FIROUZEH, builtin: true },
  { id: "anar", name: "انار", colors: ANAR, builtin: true },
  { id: "yasi", name: "یاس", colors: YASI, builtin: true },
  { id: "moss", name: "خزه", colors: MOSS, builtin: true },
  { id: "zeytoon", name: "زیتون", colors: ZEYTOON, builtin: true },
  { id: "nilofar", name: "نیلوفر", colors: NILOFAR, builtin: true },
  { id: "sepehr", name: "سپهر", colors: SEPEHR, builtin: true },
  { id: "linen", name: "کتان", colors: LINEN, builtin: true },
  { id: "baran", name: "باران", colors: BARAN, builtin: true },
  { id: "kahroba", name: "کهربا", colors: KAHROBA, builtin: true },
];

export const isHex = (s: unknown): s is string => typeof s === "string" && /^#[0-9a-fA-F]{6}$/.test(s);

/** Fills missing or invalid slots from the light theme. */
export function resolveColors(theme?: Pick<Theme, "colors">): ThemeColors {
  const out = { ...LIGHT };
  for (const k of THEME_KEYS) {
    const v = theme?.colors[k];
    if (isHex(v)) out[k] = v.toLowerCase();
  }
  return out;
}

export function findTheme(id: string, custom: Theme[]): Theme {
  return BUILTIN_THEMES.find((t) => t.id === id) ?? custom.find((t) => t.id === id) ?? BUILTIN_THEMES[0];
}

const CSS_VAR: Record<ThemeKey, string> = {
  bg: "--bg", card: "--card", caseBg: "--case-bg", line: "--line", ink: "--ink", muted: "--muted",
  brand: "--brand", onBrand: "--on-brand", hover: "--hover",
  danger: "--danger", dangerBg: "--danger-bg", warn: "--warn", soon: "--soon",
  stAll: "--st-all", stOpen: "--st-open", stUrgent: "--st-urgent", stOverdue: "--st-overdue",
  stNoAction: "--st-no-action", stUnpaid: "--st-unpaid", stDone: "--st-done", stVisit: "--st-visit", stSupplementary: "--st-supplementary",
};

/** Inline-style object for a scoped preview (custom properties inherit to children). */
export function cssVars(colors: ThemeColors): Record<string, string> {
  return Object.fromEntries(THEME_KEYS.map((k) => [CSS_VAR[k], colors[k]]));
}

export function applyTheme(colors: ThemeColors) {
  const root = document.documentElement;
  for (const k of THEME_KEYS) root.style.setProperty(CSS_VAR[k], colors[k]);
  // Tell the webview whether native widgets (scrollbars, checkboxes, dropdown lists) should be dark or light.
  const h = colors.bg.replace("#", "");
  const lum = (0.299 * parseInt(h.slice(0, 2), 16) + 0.587 * parseInt(h.slice(2, 4), 16) + 0.114 * parseInt(h.slice(4, 6), 16)) / 255;
  root.style.colorScheme = lum < 0.5 ? "dark" : "light";
}

/** Editable slots of the optional high-contrast overlay (layered on top of any theme). */
export const HC_KEYS = ["line", "ink", "muted", "bg", "card", "brand"] as const;
export type HCKey = (typeof HC_KEYS)[number];
export const HC_LABELS: Record<HCKey, string> = {
  line: "خطوط و لبه‌ها",
  ink: "رنگ متن",
  muted: "متن کم‌رنگ",
  bg: "پس‌زمینه برنامه",
  card: "کارت‌ها",
  brand: "رنگ اصلی",
};
const HC_CSS: Record<HCKey, string> = {
  line: "--line", ink: "--ink", muted: "--muted", bg: "--bg", card: "--card", brand: "--brand",
};

/** True when `hex` is a dark colour (used to pick a readable high-contrast default). */
export function isDarkColor(hex: string): boolean {
  if (!isHex(hex)) return false;
  const h = hex.replace("#", "");
  const lum = (0.299 * parseInt(h.slice(0, 2), 16) + 0.587 * parseInt(h.slice(2, 4), 16) + 0.114 * parseInt(h.slice(4, 6), 16)) / 255;
  return lum < 0.5;
}

/** Effective high-contrast colours: strong edges by default, user overrides win. */
export function resolveHighContrast(colors: ThemeColors, overrides?: Record<string, unknown>): Record<HCKey, string> {
  const dark = isDarkColor(colors.bg);
  const out: Record<HCKey, string> = {
    line: dark ? "#ffffff" : "#000000",
    ink: dark ? "#ffffff" : "#000000",
    muted: dark ? "#d8dee6" : "#222222",
    bg: colors.bg,
    card: colors.card,
    brand: colors.brand,
  };
  for (const k of HC_KEYS) {
    const v = overrides?.[k];
    if (isHex(v)) out[k] = v.toLowerCase();
  }
  return out;
}

/** Applies (or clears) the high-contrast overlay on top of the current theme. */
export function applyHighContrast(overrides: Record<HCKey, string> | null) {
  const root = document.documentElement;
  root.classList.toggle("hc", !!overrides);
  if (!overrides) return;
  for (const k of HC_KEYS) root.style.setProperty(HC_CSS[k], overrides[k]);
}

export function newThemeId(): string {
  return "c-" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
}

export function themeToFile(theme: { name: string; colors: Partial<ThemeColors> }): string {
  return JSON.stringify({ format: "moxarea-theme", version: 1, name: theme.name, colors: resolveColors(theme) }, null, 2);
}

/** Parses an imported theme file. Only #rrggbb colours are kept; the id is always freshly generated. */
export function parseThemeFile(text: string): Theme | null {
  let v: unknown;
  try {
    v = JSON.parse(text);
  } catch {
    return null;
  }
  if (!v || typeof v !== "object") return null;
  const o = v as Record<string, unknown>;
  if (o.format !== "moxarea-theme" || typeof o.name !== "string") return null;
  const name = o.name.trim().slice(0, 60);
  const src = (o.colors && typeof o.colors === "object" ? o.colors : {}) as Record<string, unknown>;
  const colors: Partial<ThemeColors> = {};
  for (const k of THEME_KEYS) if (isHex(src[k])) colors[k] = (src[k] as string).toLowerCase();
  if (!name || Object.keys(colors).length === 0) return null;
  return { id: newThemeId(), name, colors };
}

function luminance(hex: string): number {
  const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

/** WCAG contrast ratio between two #rrggbb colours (1..21). */
export function contrastRatio(a: string, b: string): number {
  const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
}
