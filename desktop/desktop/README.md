# Moxarea – Desktop (Tauri 2 + React + TypeScript + Rust)

Same data model and features as the Flutter app, plus a **Word (.docx) draft of the expert opinion**.
Backups made on desktop import on mobile and vice versa (same ZIP format, same merge rule).

## Layout
- `crates/notices-core/` – Rust: SQLite (rusqlite), attachments (SHA-256), backup/merge, Word draft, Jalali formatting. Unit-tested.
- `src-tauri/` – thin Tauri shell exposing core functions as commands.
- `src/` – React + TypeScript UI (RTL, Jalali dates).

## Requirements
Rust 1.85 or newer (this is the version it was built and run with), Node 18+, and the Tauri 2 platform prerequisites
(Windows: Microsoft C++ Build Tools + WebView2; see https://v2.tauri.app/start/prerequisites/).

## Run / build
```bash
npm install
npx tauri icon app-icon.png     # one-time: generates src-tauri/icons (replace app-icon.png with your logo first)
npm run tauri dev               # development window
npm run tauri build             # installer in src-tauri/target/release/bundle/
```

## What has been verified
On Linux (Rust 1.85, WebKitGTK, virtual display) the real Tauri app was built and run: first-run vault creation,
encrypted database on disk, creating a case, lock / wrong passphrase / unlock, and the sync server answering on port 47800.
**Not yet tried:** a Windows build, the native file pickers (attachments, backup, Word save), and a real phone talking to it.

## Tests
```bash
cargo test -p notices-core      # vault, encrypted DB/files/backups, deadlines, sync end-to-end, Jalali, Word draft
cargo run -p notices-core --example gen_fixtures   # regenerate Rust->Dart interop vectors
npm run typecheck
```

## Security
- First launch asks for a passphrase (min. 8 characters). A random master key is wrapped by an Argon2id key derived from it
  (`vault.json`); changing the passphrase re-wraps the key only.
- Database: SQLCipher (AES-256). Attachments: ChaCha20-Poly1305, one encrypted file each. An older plaintext DB or plaintext
  attachments are encrypted automatically on first unlock.
- Auto-lock after 5 minutes of inactivity, or press the lock button. Opening an attachment writes a temporary decrypted copy to
  `<app data>/view/`; it is deleted on lock, on closing the window, and on next start.
- Backups: `.enbak` (Argon2id + ChaCha20-Poly1305) by default; a plain ZIP is offered for transfer to the phone app.
- **There is no recovery if the passphrase is lost.** Keep an encrypted backup somewhere safe and remember the passphrase.
- Not protected against malware running as you while the app is unlocked.

## OCR: case from a photo of the notice
- **📷 از روی عکس** (sidebar): pick a photo of a court notice -> the app reads the Persian text **offline** and suggests the archive
  number, branch, notification date and duty. You review them next to the photo, tick that you compared them, and the case is
  created with the photo attached.
- **🔍** next to an image attachment reads its text; you can copy it or append it to the case description.
  (Photograph on the phone, attach, sync, then read the text on the desktop.)
- Engine: tesseract.js + the Persian `tessdata_fast` model (bundled, ~12 MB of engine files are copied from `node_modules`
  automatically by `npm run dev` / `npm run build`). Images are lighting-corrected first.
- **Accuracy (synthetic test, not real notices):** on simulated phone photos of a Persian notice, character errors were about 4%
  and the case number / archive number / date were correct in 9-10 of 10 photos after lighting correction (34% errors and 7-8 of 10
  without it). It still makes mistakes - e.g. reading a branch number 3 as 2 - which is why nothing is saved until you confirm.
  Stamps, handwriting, tables, creased or dark photos, and fonts unlike the test font will be worse. Tell me how it does on your
  real notices and I will tune it.
- `npm run test:ocr` checks the field extractor.

## Sync with the phone
Click «🔄 همگام‌سازی»: the app starts a local server (port 47800) and shows a QR code. Scan it from the phone app.
The server only runs while that dialog is open and the app is unlocked. Windows may ask to allow the app on private networks.
Protocol and security notes: `../docs/SYNC.md`.

## Deadlines
Notices have an optional due date. The dashboard shows «سررسید گذشته» and «تا ۳ روز دیگر» counters and the case list marks them.
(OS notifications for deadlines are only on the phone for now.)

## Data location
Tauri's per-user app data folder (`expert_notices.db` + `attachments/`).

## Word draft
`پیش‌نویس نظریه (Word)` on a case builds: header → مقدمه → اقدامات انجام‌شده → اخطارهای دریافتی →
مشاهدات → نتیجه. It is a **generic structure**; the exact "نظریه طلایی" template wording is not
known to the app yet. Edit `crates/notices-core/src/docx.rs` or send me your template.
