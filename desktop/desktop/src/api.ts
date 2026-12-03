import { invoke } from "@tauri-apps/api/core";
import { t } from "./i18n";
import type { HistoryEvent } from "./historyView";
import type { CasePage, CaseRow, CaseStats, Row } from "./types";

export interface SyncInfo { ip: string; port: number; secret: string; uri: string }
export interface ImportedFont { id: string; family: string; file: string }

export type VaultStatus = "uninitialized" | "locked" | "unlocked";

/** The kinds of login method a user can stack into their unlock lineup. */
export type AuthKind = "password" | "pin" | "pattern" | "question";

/** A method as stored in the vault: kind + prompt only, never the secret. */
export interface AuthMethodInfo {
  id: string;
  kind: AuthKind;
  label: string;
  question?: string;
}

/** A method being created/edited, with its (to-be) secret. */
export interface AuthMethodSpec {
  id: string;
  kind: AuthKind;
  label: string;
  question: string;
  secret: string;
}

/** What the server-side list query accepts (see `CaseQuery::from_value`). */
export interface PagedQuery {
  filter: string;
  text: string[];
  ops: { key: string; value: string; negate: boolean }[];
  page: number;
  page_size: number;
}

/** Any command that fails with "LOCKED" tells the app to show the lock screen. */
async function call<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  try {
    return await invoke<T>(cmd, args);
  } catch (e) {
    if (String(e) === "LOCKED") window.dispatchEvent(new Event("vault-locked"));
    throw e;
  }
}

export const api = {
  settingsGet: () => call<Record<string, any>>("settings_get"),
  settingsSet: (patch: Record<string, unknown>) => call<Record<string, any>>("settings_set", { patch }),
  readTextFile: (path: string) => call<string>("read_text_file", { path }),
  writeTextFile: (path: string, content: string) => call<void>("write_text_file", { path, content }),
  vaultStatus: () => call<VaultStatus>("vault_status"),
  vaultCreate: (methods: AuthMethodSpec[], hint?: string | null) =>
    call<void>("vault_create", { methods, hint: hint ?? null }),
  vaultMethods: () => call<AuthMethodInfo[]>("vault_methods"),
  vaultUnlockChain: (secrets: string[]) => call<void>("vault_unlock_chain", { secrets }),
  vaultUpdateLineup: (oldSecrets: string[], methods: AuthMethodSpec[]) =>
    call<void>("vault_update_lineup", { oldSecrets, methods }),
  vaultUnlock: (passphrase: string) => call<void>("vault_unlock", { passphrase }),
  vaultLock: () => call<void>("vault_lock"),
  vaultHint: () => call<string>("vault_hint"),
  vaultSetHint: (hint: string) => call<void>("vault_set_hint", { hint }),
  vaultWipe: () => call<void>("vault_wipe"),
  deleteEverything: () => call<void>("delete_everything"),

  licenseStatus: () => call<{ licensed: boolean; reason?: string }>("license_status"),
  activateLicense: (path: string) => call<{ ok: boolean }>("activate_license", { path }),

  caseRows: () => call<CaseRow[]>("case_rows"),
  caseRowsPaged: (query: PagedQuery) => call<CasePage>("case_rows_paged", { query }),
  caseStats: () => call<CaseStats>("case_stats"),
  setCasePinned: (id: string, pinned: boolean) => call<void>("set_case_pinned", { id, pinned }),
  reorderPinned: (orderedIds: string[]) => call<void>("reorder_pinned", { orderedIds }),
  getCase: (id: string) => call<CaseRow | null>("get_case", { id }),
  children: (table: "notices" | "actions" | "attachments" | "payments", caseId: string) =>
    call<Row[]>("children", { table, caseId }),
  templateRows: () => call<Row[]>("template_rows"),
  notesRows: (caseId?: string | null) => call<Row[]>("notes_rows", { caseId: caseId ?? null }),
  todoRows: (caseId?: string | null) => call<Row[]>("todo_rows", { caseId: caseId ?? null }),
  save: (table: string, values: Row, id?: string) =>
    call<string>("save", { table, values, id: id ?? null }),
  remove: (table: string, id: string) => call<void>("remove", { table, id }),
  removeCase: (id: string) => call<void>("remove_case", { id }),
  addAttachment: (caseId: string, srcPath: string, name: string, actionId?: string) =>
    call<string>("add_attachment", { caseId, srcPath, name, actionId: actionId ?? null }),
  openAttachment: (caseId: string, storedName: string) =>
    call<void>("open_attachment", { caseId, storedName }),
  downloadAttachment: (caseId: string, storedName: string, destPath: string) =>
    call<void>("download_attachment", { caseId, storedName, destPath }),
  readAttachmentBytes: (caseId: string, storedName: string) =>
    call<ArrayBuffer>("read_attachment_bytes", { caseId, storedName }),
  caseFolder: (caseId: string) => call<string>("case_folder", { caseId }),
  openCaseFolder: (caseId: string) => call<void>("open_case_folder", { caseId }),
  readHistory: (caseId: string) => call<string>("read_history", { caseId }),
  readHistoryEvents: (caseId: string) => call<HistoryEvent[]>("read_history_events", { caseId }),
  setDefaultTemplate: (id: string, isDefault: boolean) =>
    call<void>("set_default_template", { id, isDefault }),
  exportBackup: (destPath: string, passphrase: string | null) =>
    call<void>("export_backup", { destPath, passphrase }),
  importBackup: (srcPath: string, passphrase: string | null) =>
    call<number>("import_backup", { srcPath, passphrase }),
  exportSiteChecklist: (caseId: string, destPath: string) =>
    call<void>("export_site_checklist", { caseId, destPath }),
  exportOpinionDraft: (caseId: string, destPath: string) =>
    call<void>("export_opinion_draft", { caseId, destPath }),
  exportCaseDocx: (caseId: string, destPath: string) =>
    call<void>("export_case_docx", { caseId, destPath }),
  exportXlsx: (destPath: string, headers: string[], rows: string[][]) =>
    call<number>("export_xlsx", { destPath, headers, rows }),
  syncStart: () => call<SyncInfo>("sync_start"),
  syncStop: () => call<void>("sync_stop"),
  syncRunning: () => call<boolean>("sync_running"),
  syncResetPairing: () => call<void>("sync_reset_pairing"),
  exportSyncFile: (destPath: string) => call<number>("export_sync_file", { destPath }),
  importSyncFile: (srcPath: string) => call<number>("import_sync_file", { srcPath }),
  importFontFile: (srcPath: string) => call<ImportedFont>("import_font_file", { srcPath }),
  readFontFile: (file: string) => call<ArrayBuffer>("read_font_file", { file }),
  openPath: (path: string) => call<void>("open_path", { path }),
};

/** Maps backend error codes to messages in the current language. */
export function errorText(e: unknown): string {
  const s = String(e);
  const known: Record<string, string> = {
    WRONG_PASSPHRASE: "رمز عبور اشتباه است",
    PASSPHRASE_TOO_SHORT: "رمز عبور باید حداقل ۸ نویسه باشد",
    NEEDS_PASSPHRASE: "این پشتیبان رمزگذاری شده است",
    DB_UNREADABLE: "پایگاه‌داده خوانده نشد (کلید نادرست یا فایل خراب)",
    DECRYPT_FAILED: "فایل رمزگشایی نشد (آسیب‌دیده یا رمز نادرست)",
    BAD_SYNC_FILE: "فایل همگام‌سازی معتبر نیست",
    HINT_TOO_LONG: "راهنما خیلی طولانی است",
    SQLCIPHER_UNAVAILABLE: "راه‌اندازی رمزگذاری پایگاه‌داده ناموفق بود؛ برنامه را دوباره نصب کنید",
  };
  if (s in known) return t(known[s]);
  // Old databases on builds without SQLCipher failed inside the one-time
  // plaintext migration with this SQLite error; explain it in plain language.
  if (s.includes("no such function: sqlcipher_export"))
    return t("راه‌اندازی رمزگذاری پایگاه‌داده ناموفق بود؛ برنامه را دوباره نصب کنید");
  return s;
}
