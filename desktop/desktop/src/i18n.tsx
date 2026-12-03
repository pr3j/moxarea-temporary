import { createContext, useContext, useEffect, type ReactNode } from "react";
import { en } from "./en";

export type Lang = "fa" | "en";

let current: Lang = "fa";
export const getLang = (): Lang => current;

/**
 * Translate a UI string. The Persian text *is* the key (readable in the source); English comes from
 * `en.ts`. `{name}` placeholders are filled from `vars`. Unknown keys fall back to the key itself.
 * `npm run test:i18n` fails if a string used in the source has no English entry.
 */
export function t(key: string, vars?: Record<string, string | number>): string {
  let s = current === "en" ? (en[key] ?? key) : key;
  if (vars) for (const [k, v] of Object.entries(vars)) s = s.split(`{${k}}`).join(String(v));
  return s;
}

const Ctx = createContext<Lang>("fa");

/** Re-renders the caller when the language changes (call once near the root of a screen). */
export const useI18n = () => useContext(Ctx);

export function I18nProvider(props: { lang: Lang; children: ReactNode }) {
  current = props.lang; // set during render so children render in the right language
  useEffect(() => {
    document.documentElement.lang = props.lang;
    document.documentElement.dir = props.lang === "fa" ? "rtl" : "ltr";
  }, [props.lang]);
  return <Ctx.Provider value={props.lang}>{props.children}</Ctx.Provider>;
}
