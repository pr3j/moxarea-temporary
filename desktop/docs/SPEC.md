# Moxarea - spec

Offline-first tracker for a court-appointed expert's cases and the court notices attached to them.

## Platforms
- Mobile: Flutter (`mobile/`)
- Desktop: Rust + Tauri + React + TypeScript (built, same `schema.sql`)

## Core rules
- A case owns many notices. Follow-up notices never become new cases.
- A notice with urgent = 1 and done = 0 makes its case red and sorts it to the top.
- Notice kinds: reminder (استحضاری - my reading of the original typo, please confirm), expedite (تسریع انجام کارشناسی), assignment (ابلاغ کارشناسی).
- Dates: stored as Gregorian ISO, displayed and entered as Jalali.
- Attachments: stored as ordinary, openable files named `<stem>-<hash8><ext>`; the SHA-256 prefix keeps backups and sync from duplicating or conflicting, and legacy `ENA1`-encrypted files are auto-decrypted on unlock.
- Parties: each party is a `{name, phone}` pair in `party_contacts`; `parties` keeps the rendered `نام - تلفن` lines for search, export and the docx/xlsx.
- Archive number appears in the case preview, the edit dialog title, and the single-case export.
- **Duty chain (`cases.duties`, JSON `[{n,text,at}]`):** the first entry (n=0) is the original duty, later entries (n≥1) are supplementary opinions («نظریه تکمیلی») recorded on the *same* case; `cases.duty` mirrors the latest text for search/export, and prior entries are shown read-only while adding a new one. The legacy `branch_of` column stays only for older branched data.
- **Payments:** each payment carries a `destination` (`kanoon` = کانون کارشناسان, `markaz` = مرکز کارشناسان); the payer is taken from the case parties (no separate field).
- **Visit filter/stat:** «بازدید» lists open cases that have an action of kind `visit`.
- **Theme groups:** a high-contrast group (`high_contrast` + `hc_colors`, lines/edges/cards/ink/muted/bg/brand) layers over whatever theme is active; on desktop the case list panel can be docked left or right (`panel_side`).
- Merge rule (backup import, future sync): per row, newest updated_at wins; deletes are soft.
- **Information at rest:** the per-case `project.yaml` and `history.log` files are sealed with the `ENI1` magic (`ENI1 | nonce(12) | ChaCha20-Poly1305`); legacy plaintext files are migrated on unlock/startup. Attachments and backups stay plain/portable on purpose (see below).
- **History:** an append-only JSONL log (English technical keys) that the app renders as friendly, localised sentences (create / save / remove / attach / download / supplement). Legacy plain lines are shown as-is. Fixed: revisions and supplementary flow no longer lose the audit trail.
- **Login lineup (both platforms):** the user stacks an ordered set of methods (password / PIN / pattern / security question / + biometric on mobile). Unlocking requires **all of them, in order**; a single wrong answer restarts the whole walk from the first step. Weak methods (PIN/pattern) raise a clear warning but are allowed.

## Roadmap
1. Mobile app (written, not yet run on a device)
2. Tauri desktop app + Word (.docx) opinion draft (core tested; Tauri shell not yet compiled)
3. Security: SQLCipher DB, encrypted backups, passphrase vault (desktop); keystore-keyed DB + biometric lock (mobile) - done. Attachments are kept as plain, openable files on purpose so they can be viewed from any file manager; the DB and backups stay encrypted.
4. Done (this drop): optional notice due date + reminders (phone notifications), .enbak on the phone, local-network sync (QR pairing) - see SYNC.md
5. Done (desktop): offline Persian OCR of notice photos (case from photo, read text from image attachments) with mandatory human review
6. Next: Word opinion template (waiting for the user's sample), then optional voice-to-text for visit notes, phone-side OCR

## Security model
- **Desktop login lineup (chained gauntlet).** The user stacks an ordered set of methods. A random 64-byte master key is derived
  once, then *peeled*: `W0 = master`, `Wi = seal(KEK_i, W_{i-1})`, and only the outermost `W_N` is written to `vault.json` (`v:2`).
  Unlocking derives each method's KEK (Argon2id over its secret) and unwraps the chain inside-out; any single failure aborts the
  whole unlock. `master[0..32]` = SQLCipher key, `master[32..64]` = ChaCha20-Poly1305 key still used to read any legacy `ENA1`
  attachment file. Editing the lineup (reorder / add / delete / change) requires supplying every current secret in order.
- **Information at rest (both platforms):** `project.yaml` / `history.log` are sealed with `ENI1 | nonce(12) | ChaCha20-Poly1305`,
  key = `master[32..64]` (desktop) / the file key (mobile). Attachments stay plain, openable files, and backup ZIPs stay plain so
  they are portable between vaults.
- **Mobile login lineup:** the DB key and file key stay in the OS keystore; the lineup is a UI gate whose Argon2id verifier hashes
  (salts + hashes, no secrets) live under `auth_methods_v2`. Kinds: password / PIN / pattern / security question / biometric
  (`local_auth`). If no lineup is configured, the app falls back to the device screen lock.
- Encrypted backup (.enbak): `ENBK1\0 | m,t,p (u32 LE) | salt(16) | nonce(12) | ChaCha20-Poly1305(zip)`, key = Argon2id(backup passphrase).
