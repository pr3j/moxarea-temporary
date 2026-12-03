# Moxarea (موکساریا) - Project Handbook

Offline-first tracker for a court-appointed expert's cases and court notices (ابلاغیه/اخطار).
Phone (Flutter) + desktop (Rust + Tauri + React + TypeScript), Persian/English, encrypted, syncs over local Wi-Fi.

**To continue in a new chat:** upload `expert-notices.zip` and this file, then say
*"Continue the Moxarea project from docs/HANDBOOK.md"*. Everything needed is here.

Status labels used below: **VERIFIED** = compiled/run/tested here. **WRITTEN** = code exists but was never compiled or run.

---

## 0. Latest drop (supersedes older status notes below)

Both platforms now compile, test green, and cover the owner's "sellable" batch:

- **Archive number** shown in the case preview, edit dialog and exports - desktop + mobile. **VERIFIED.**
- **Templates can no longer be deleted** (and the delete confirm uses a real in-app dialog; `window.confirm` is broken in the Tauri webview). **VERIFIED.**
- **Selected case glow** - `.case.sel` sorts last and pulses; the title turns brand-coloured (`.case.sel .case-title-text`). **VERIFIED.**
- **Chosen font applies** to the whole UI (text/title/button CSS vars). **VERIFIED.**
- **Information encrypted at rest** - `project.yaml` and `history.log` are sealed with the `ENI1` magic; legacy plaintext files migrate on unlock/startup. Attachments and backups stay plain/portable on purpose. **VERIFIED.**
- **Friendly, localised history** - an append-only JSONL log (English technical keys) rendered as readable sentences in the user's language; revisions and the supplementary flow now keep the audit trail. **VERIFIED (both).**
- **Multi-method login lineup ("chained gauntlet")** - the user stacks an ordered set of methods; unlocking requires **all of them, in order**, and any single wrong answer restarts from the first step. Weak methods (PIN/pattern) raise a clear warning but are allowed. See §9 (security model). **VERIFIED (both).**
  - Desktop vault is now `v:2` (chained sealing; `vault.rs`); desktop UI is `src/auth.tsx` + rewritten `LockScreen.tsx`; dock entry "روش‌های ورود".
  - Mobile: `lib/auth.dart` (+ `lib/screens/auth_screen.dart`) verifier-hash lineup gate; configured from Settings → امنیت → روش‌های ورود; falls back to the device screen lock when nothing is configured.
- **Case workflow batch (desktop + mobile).** **VERIFIED (tests).**
  - **Supplementary opinion stays on the same case**: `cases.duties` holds `[{n,text,at}]`; n=0 is the original duty, later entries are «نظریه تکمیلی»; prior texts are read-only while adding a new one; `cases.duty` mirrors the latest for search/export; legacy `branch_of` remains only for old branched data (no new case is created).
  - **Payment destination** (`payments.destination`): کانون کارشناسان / مرکز کارشناسان; payer shown from the case parties.
  - **بازدید filter + stat**: open cases with a `kind='visit'` action.
  - **Asymmetric case-info grid** (12 columns, dense flow): archive/branch/date 4, type 7, location 5, parties/duties/description full width. Long duty chains wrap as `.duty-text`.
  - **High-contrast group** (`high_contrast` + `hc_colors`) combinable with any theme, editable in Theme Studio / mobile Settings.
  - **Desktop panel side** (`panel_side: left|right`), independent of tray settings.
  - **No em dashes anywhere** in UI, exports or docs: `، ` in Persian, `, ` in English, ` - ` for name/phone.

Test counts this drop: **core `cargo test -p notices-core --lib` = 43 passed**; desktop `npm test` = search + i18n (409 Persian strings) + themes pass, `npm run typecheck` clean; mobile `flutter analyze` = 0 errors (28 pre-existing info-level deprecations), `flutter test` = 24 passed, `check_i18n.py` = `i18n OK`.

---

## 1. Repository map

```
expert-notices/
  docs/            HANDBOOK.md (this), SPEC.md, SYNC.md (wire protocol), schema.sql (shared DB schema)
  mobile/          Flutter app (lib/, test/crypto_interop_test.dart, README.md)
  desktop/
    crates/notices-core/   Rust core: DB, vault/crypto, backup, sync, settings, reminders, Word draft (has tests)
    src-tauri/             Tauri 2 shell: tray, notifications, autostart, window behaviour, commands
    src/                   React + TypeScript UI (i18n, themes, settings, OCR dialog)
    scripts/               copy-ocr-assets.mjs, i18n tests, codemod
    public/tessdata/       Persian OCR model (fas.traineddata, bundled)
```

## 2. Decisions made by the owner (do not re-ask)

- **Name:** Moxarea / موکساریا (use everywhere user-facing). Logo is finished; owner will send PNGs (see §6).
- **Stack:** desktop = Rust + Tauri + React + TS; mobile = 100 % Flutter. Both offline-first.
- **Voice-to-text: NOT building.** Phones have it; on PC the owner uses Handy (github.com/cjpais/handy).
- **OCR:** the owner will use dedicated external OCR software; no more OCR work. The built-in OCR stays as an optional,
  experimental feature (Settings switch). Owner asked how accurate it is - numbers in §5.
- **Notifications are very important** (deadline reminders).
- **Two languages, English and Farsi,** chosen in Settings; **every setting is remembered automatically.**
- **Theme Studio tab:** apply, delete, save, import, save-and-apply, edit, with a live preview of the app.
- **Tray / startup settings:** startup is a radio (off / run at startup / run at startup in tray - only one active);
  plus two toggles: close to tray, minimize to tray.
- **Status icons:** the logo changes colour with app state (tray + window icon).
- **Word draft:** follow the owner's **"نظریه طلایی"** standard - order: نتیجه فوری → یافته‌های فنی → تحلیل و تطبیق →
  مستندات → پاسخ به قرار → نتیجه نهایی; technical/registry details are never dropped, just organised so the result is not buried.
  Owner said the pasted chat "is not really a template but helps"; no final template file yet.
- Talk to the owner in **English** (Persian only if asked). Persian UI strings are used as translation keys.

## 3. DONE

### 3.1 Core (Rust, `desktop/crates/notices-core`) - VERIFIED (28 tests pass: `cargo test`)
- SQLite + SQLCipher database; schema v2 (`notices.due_on`); in-place upgrades; plaintext→encrypted migration.
- **Vault:** passphrase → Argon2id → wraps a random 64-byte master key (`vault.json`); DB key + attachment key derived from it;
  changing the passphrase only re-wraps. Min 8 chars. No recovery if forgotten.
- Attachments: kept as ordinary, openable files named `<stem>-<hash8><ext>` (the SHA-256 prefix is what makes content-addressing, backup and sync de-duplication work); any legacy `ENA1`-encrypted file is decrypted in place on unlock. The DB, the vault and `.enbak` backups stay encrypted.
- Backups: ZIP (plain) or `.enbak` (Argon2id + ChaCha20-Poly1305); merge rule "newest `updated_at` wins"; soft deletes.
- **LAN sync** (phone = client, desktop = server): QR pairing, encrypted envelopes, replay/skew protection, file transfer with hash check.
  End-to-end test with a real local server (rows + files both ways, wrong secret, replay, tamper, locked → 423).
- **Settings store** (`settings.json`, plain, readable before unlock): language, theme, custom themes (sanitised), startup mode,
  tray options, notification time, reminders-while-locked, OCR switch. Invalid values are ignored.
- **Reminders logic:** deadline snapshot (dates + counts only, no case details), icon-state precedence, once-a-day notification plan with catch-up.
- **Word draft** generator (RTL .docx) in the golden order; checked in LibreOffice rendering.
- Persian date helpers (Gregorian→Jalali), `add_days_iso`.

### 3.2 Desktop UI (React/TS) - typecheck + unit tests pass; `npm test` (OCR extractor, i18n coverage 211 strings, themes)
- Cases, notices (types, urgent flag, optional due date), actions, attachments, dashboard counters
  (open / urgent / overdue / due in 3 days / no action / fee unpaid / done), filters + search, Jalali dates.
- Lock screen, 5-minute auto-lock, change passphrase, backup/restore (encrypted or plain), sync dialog with QR.
- Built-in offline Persian OCR (tesseract.js): "case from photo" + "read text" on image attachments, with a mandatory
  "I compared with the photo" tick.
- **Written and typechecked this session (not yet run in a browser/app):** Settings dialog (General + Theme Studio tabs),
  English/Persian switching (RTL↔LTR), theme variables for the whole stylesheet, theme import/export, contrast warning.

### 3.3 Verified by actually running the desktop app on Linux (xvfb, WebKitGTK) - *earlier shell version*
Vault creation, encrypted DB on disk, creating cases, lock / wrong passphrase / unlock, sync server answering (401 to bad requests),
OCR through the native file picker, encrypted attachment storage, OCR of an encrypted attachment.
**Caveat:** this was before the latest shell rewrite (tray, notifications, autostart, settings). Re-verify.

## 3.4 Verified in the real app on Linux (xvfb + openbox + dunst + SNI tray host) - this session
- Tauri shell **compiles with no errors or warnings** (`cargo check`/`cargo build`, Rust 1.85).
- Vault creation, lock/unlock, cases, notices; window icon + tray icon change colour with state:
  locked grey `#6B7785`, unlocked green `#16A34A`, overdue/urgent red `#DC2626` (red even while locked, survives restart via `reminders.json`).
- Settings dialog; language switch to English (LTR layout flips, window title follows the language); every setting persists in `settings.json`.
- Theme Studio: list, live preview, apply Dark (persisted). Whole app follows the theme.
- Test notification delivered through a real notification daemon (title "موکساریا"/"Moxarea").
- Autostart writes `~/.config/autostart/Moxarea.desktop` with `--autostart` (**bug fixed**: the plugin does not create the folder).
- Close-to-tray hides the window and keeps the process; a second launch brings the window back (single instance).
- Fixed this session: dropdowns unreadable in dark theme (native select styling), counters low-contrast in dark theme,
  window title not following the language, lock screen now shows the real logo instead of an emoji.

## 4. STILL WRITTEN BUT NOT VERIFIED (highest-risk items first)

1. **Flutter app (`mobile/`)** - never compiled (no Flutter SDK reachable from the sandbox). Dart parses cleanly but types/APIs are unchecked.
   Includes: encrypted DB + attachments, lock gate (biometrics), `.enbak` backups, sync client + QR scanner, deadline notifications.
   `mobile/test/crypto_interop_test.dart` holds Rust-made vectors; it must pass before trusting backups/sync between the apps.
   Launcher icons for Android/iOS are ready in `mobile/assets/launcher/` (not wired into a Flutter project yet).
2. Desktop tray states **attention (amber)** and **syncing (blue)**, minimize-to-tray, autostart "in the tray" mode, notification at the set time (only the test notification was exercised).
3. Theme Studio edit / save-as-new / import / export with real file pickers; "High contrast" theme visual check.
4. Windows and macOS builds; real phone ↔ desktop sync; native pickers for backup/Word-save.
5. The release (non-debug) build: the debug binary needs the Vite dev server on :1420; `npm run tauri build` was not run.

## 5. Known limits and honest numbers

- **OCR accuracy (synthetic test only, DejaVu font, simulated phone photos):** with lighting correction ≈ 4 % character errors,
  case/archive number/date right in 9–10 of 10 photos; without correction ≈ 34 % and 7–8 of 10. It misread a branch number (۳→۲) in one
  blurry photo. Real notices (stamps, handwriting, tables, creases, real fonts) will be worse. Treat as suggestions only.
  (General knowledge, not tested here: commercial engines such as ABBYY FineReader, Google Cloud Vision / Google Docs OCR, or
  vision-capable AI assistants usually read Persian better than Tesseract.)
- **Notifications only fire while the app is running** (open or in the tray). No click-to-open action on desktop notifications.
- "Reminders while locked" keeps `reminders.json` (due dates + counts, no case details) in plain text - disclosed in Settings, can be turned off.
- Sync is plain HTTP on the LAN with app-level encryption; no forward secrecy; clocks on both devices should be roughly right (LWW merge).
- The phone cannot show a dynamic status icon (Android/iOS don't allow it); status colours are desktop-only.
- Mobile app still has Persian-only UI, old name, no settings/theme screen.
- Tauri `identifier` is now `com.moxarea.desktop` (it names the app-data folder; an older test vault under `ir.expertnotices.desktop` is not migrated).
- The sync URI scheme is now `moxarea://` on both desktop and mobile (old `enotices://` codes no longer work). The Rust crate name `notices-core` and the DB file name `expert_notices.db` are internal and kept on purpose.

## 6. Logo / status icons - DONE

The owner's PNGs are installed. Their file names were shifted (Status-Normal was red, Status-Critical green, Status-Attention grey,
Status-Locked amber) so they were **mapped by actual colour**: `normal.png` green, `locked.png` grey, `attention.png` amber,
`critical.png` red, `syncing.png` blue (256×256, in `desktop/src-tauri/icons/tray/`). Full logo → `desktop/app-icon.png` (1024×1024),
`npx tauri icon` generated the installer/taskbar icons; Android/iOS icon sets moved to `mobile/assets/launcher/`.
Precedence: Critical > Attention > Syncing > Locked > Normal.
**Phone:** Android/iOS cannot change the app icon dynamically, so status colour on mobile is shown **inside notifications** (use the same coloured logo as the notification icon / large icon) - to build in the Flutter app.

## 7. REMAINING PHASES

**Phase A - Mobile compile (blocked in the sandbox: the Flutter/Dart SDK host is unreachable, only `github.com` works).**
Needs a machine with Flutter. `cd mobile && flutter create . --org com.moxarea --project-name moxarea` (keeps `lib/`), then
`flutter pub get && flutter analyze && flutter test test/crypto_interop_test.dart`. Paste the output to Claude to fix.
Done blind this session: Moxarea name/title, `moxarea://` scheme, status-coloured logo as the large icon of deadline notifications
(red = urgent notice, amber = otherwise; PNGs in `mobile/assets/status/`, declared in `pubspec.yaml`) - all unchecked until Phase A passes.

**Phase B - Mobile parity with desktop:** Persian/English switch, remembered settings screen, themes (light/dark at least),
launcher icons from `mobile/assets/launcher/`, Android `allowBackup=false`.

**Phase C - Desktop verification still open:** amber and blue tray states, minimize-to-tray, autostart "in the tray", the daily notification at the set hour,
Theme Studio edit/save/import/export + High-contrast look, then a **release build** (`npm run tauri build`) on Windows (autostart, tray, toasts, WebView2, firewall prompt for sync).

**Phase D - Real phone ↔ desktop sync test** (needs A and C).

**Phase E - Word draft:** align with the owner's final "نظریه طلایی" template when it exists; optional printable on-site checklist (PDF).

**Optional:** notification click-to-open, paste-text path for external OCR output, code signing, auto-update.

## 8. Cheat-sheet

```bash
# desktop UI
cd desktop && npm install && npm test            # OCR extractor + i18n coverage + themes
npm run dev                                      # copies OCR assets, starts Vite (Tauri: npm run tauri dev)
npm run tauri build                              # installer (needs Rust 1.85+, platform prerequisites)
# Rust core
cd desktop/crates/notices-core && cargo test     # 28 tests incl. LAN sync end-to-end
cargo run --example gen_fixtures                 # regenerate Rust→Dart interop vectors
# mobile
cd mobile && flutter pub get && flutter analyze && flutter test
```

GUI test harness: `/home/claude/work/start_env.sh`-style setup = Xvfb :99 + dbus-launch + openbox + dunst + `gtk-sni-tray-standalone --watcher` (apt: `haskell-gtk-sni-tray-utils`)
+ `npm run dev` + the debug binary `desktop/src-tauri/target/debug/moxarea`. Use a throw-away `HOME`. Sample the tray colour with `import -window root -crop 40x34+0+0`.

Sandbox notes for the next session (Claude): Rust 1.75 is the default and too old - install `rustc-1.85 cargo-1.85` via apt and use
`PATH=/usr/lib/rust-1.85/bin:$PATH CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback`. Tauri needs `libwebkit2gtk-4.1-dev libgtk-3-dev
libsoup-3.0-dev libayatana-appindicator3-dev librsvg2-dev`. Test the GUI with `Xvfb :99`, `xdotool` (set `LANG=C.UTF-8` for Persian text),
`imagemagick import -window root`. The sandbox restarts now and then and **kills background jobs**: start long builds with
`setsid nohup … &` and poll; compiled output in `target/` survives. Never use `pkill -f` (it kills your own shell). A full Tauri debug
build takes ~7–13 min; OpenSSL (vendored SQLCipher) ~4 min.

## 9. Security model (short)

Desktop: an ordered **login lineup** (chained gauntlet) - each method's secret → Argon2id → KEK, coiled so that `W0 = master`,
`Wi = seal(KEK_i, W_{i-1})`, and only `W_N` is stored (`vault.json` `v:2`); unlocking peels the chain inside-out and *any* failure
aborts the whole unlock. `master[0..32]` = SQLCipher DB key, `master[32..64]` = ChaCha20-Poly1305 key for legacy `ENA1` attachments
and for sealing the per-case `project.yaml` / `history.log` (`ENI1`). Encrypted backups (`.enbak`); auto-lock 5 min; decrypted view
copies wiped on lock/exit. Mobile: random DB and file keys in Keystore/Keychain; the login lineup is a UI gate whose Argon2id
verifier hashes live under `auth_methods_v2` (kinds: password / PIN / pattern / question / biometric), falling back to the device
screen lock when unconfigured; Android `allowBackup=false`. Sync: pairing secret from QR → separate request/response keys →
ChaCha20-Poly1305 envelopes, timestamp + request-id replay guard.


## 8. Status update (latest)
- Phase B (phone parity: EN/FA, themes, settings, notification logo icons) - code written, syntax-checked only. Run `mobile/tool/setup_platforms.sh`, then `flutter analyze`, `flutter test`, and fix what appears.
- Phase E: site-visit checklist (Word, 8-row RTL table, prefilled from the case) added: core `build_site_checklist`, command `export_site_checklist`, button on the case page. Core tests and `cargo check` pass; UI strings covered by the i18n test.
- `mobile/tool/check_i18n.py` added (49 missing English strings found and filled).
- Still open: Windows build/test, real phone↔desktop sync test, final "نظریه طلایی" template alignment once supplied, optional notification click-to-open.

## 9. Word template (redesigned)
`docx.rs` now builds a full professional template: navy banner, case card, stats strip, click-to-fill fields (grey placeholders disappear when typed over), tables for actions / measurements / comparison / notices / attachments / court-order answers, signature block, running header, "page X of Y" footer, real Heading styles (Word navigation pane), and a final pre-submission checklist page with clickable checkboxes. Section order is still the "نظریه طلایی" order. Font: B Nazanin (change in Word Styles). Site checklist uses the same look. Edit sections/wording only in `docx.rs`.
