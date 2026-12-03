#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use notices_core::crypto::{self, KdfParams};
use notices_core::jalali::to_fa_digits;
use notices_core::reminders::{icon_state, Counts, IconState, ReminderSnapshot};
use notices_core::settings::Settings;
use notices_core::sync::{self, SyncServer, SyncService};
use notices_core::vault::{self, Keys};
use dahgan_license::verify_license_file;
use notices_core::{backup, docx, storage, Db, Row, Session};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::image::Image;
use tauri::ipc::Response;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, RunEvent, State, WindowEvent};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt as _};
use tauri_plugin_opener::OpenerExt;

struct AppState {
    dir: PathBuf,
    att_dir: PathBuf,
    view_dir: PathBuf, // decrypted copies of attachments opened for viewing; wiped on lock/exit
    session: Arc<Mutex<Option<Session>>>,
    sync: Mutex<Option<SyncServer>>,
    settings: Mutex<Settings>,
    quitting: AtomicBool,
    tray_ok: AtomicBool,
    last_icon: Mutex<Option<(IconState, String)>>,
}

fn err<E: std::fmt::Display>(e: E) -> String {
    e.to_string()
}

/// Runs `f` with the unlocked session, or fails with "LOCKED".
fn with<R>(state: &State<AppState>, f: impl FnOnce(&Session, &AppState) -> notices_core::Result<R>) -> Result<R, String> {
    let guard = state.session.lock().map_err(err)?;
    match guard.as_ref() {
        Some(s) => f(s, state).map_err(err),
        None => Err("LOCKED".into()),
    }
}

/// Best-effort history event in the case notebook. The line on disk is compact
/// English/technical JSON; the UI turns it into a friendly sentence in the user's
/// language. Never fails the operation.
fn log_case(state: &AppState, case_id: &str, kind: &str, table: &str, id: &str, label: &str, name: &str) {
    let key = state
        .session
        .lock()
        .ok()
        .and_then(|g| g.as_ref().map(|s| s.keys.files));
    let Some(key) = key else { return };
    let event = json!({
        "at": notices_core::time::now_iso(),
        "kind": kind,
        "table": table,
        "id": id,
        "label": label,
        "name": name,
    });
    let _ = storage::append_history(&state.att_dir, case_id, &key, &event.to_string());
}

fn case_id_of(table: &str, values: &Row, id: Option<&str>) -> Option<String> {
    if table == "cases" {
        return id.map(|s| s.to_string());
    }
    values.get("case_id").and_then(|v| v.as_str()).map(|s| s.to_string())
}

fn wipe_view_dir(state: &AppState) {
    let _ = std::fs::remove_dir_all(&state.view_dir);
}

fn stop_sync(state: &AppState) {
    if let Ok(mut g) = state.sync.lock() {
        if let Some(server) = g.take() {
            server.stop();
        }
    }
}

// ------------------------------------------------------------------ texts (tray, notifications)

fn app_name(lang: &str) -> &'static str {
    if lang == "en" { "Moxarea" } else { "موکساریا" }
}

fn num(lang: &str, n: i64) -> String {
    if lang == "en" { n.to_string() } else { to_fa_digits(&n.to_string()) }
}

fn tray_labels(lang: &str) -> (&'static str, &'static str, &'static str) {
    if lang == "en" { ("Open", "Lock now", "Quit") } else { ("باز کردن", "قفل کردن", "خروج") }
}

fn tooltip(lang: &str, state: IconState, c: &Counts) -> String {
    let en = lang == "en";
    let detail = match state {
        IconState::Critical => {
            let mut parts = vec![];
            if c.overdue > 0 {
                parts.push(if en { format!("{} overdue", c.overdue) } else { format!("{} اخطار از مهلت گذشته", num(lang, c.overdue)) });
            }
            if c.urgent_open > 0 {
                parts.push(if en { format!("{} urgent", c.urgent_open) } else { format!("{} اخطار فوری", num(lang, c.urgent_open)) });
            }
            parts.join(" · ")
        }
        IconState::Attention => {
            if en { format!("{} due within 3 days", c.soon) } else { format!("{} اخطار تا ۳ روز دیگر مهلت دارد", num(lang, c.soon)) }
        }
        IconState::Syncing => (if en { "Syncing" } else { "همگام‌سازی" }).to_string(),
        IconState::Locked => (if en { "Locked" } else { "قفل است" }).to_string(),
        IconState::Normal => (if en { "Ready" } else { "آماده" }).to_string(),
    };
    format!("{} — {}", app_name(lang), detail)
}

// ------------------------------------------------------------------ tray and status icon

fn icon_for(state: IconState) -> Image<'static> {
    let bytes: &[u8] = match state {
        IconState::Normal => include_bytes!("../icons/tray/normal.png"),
        IconState::Locked => include_bytes!("../icons/tray/locked.png"),
        IconState::Attention => include_bytes!("../icons/tray/attention.png"),
        IconState::Critical => include_bytes!("../icons/tray/critical.png"),
        IconState::Syncing => include_bytes!("../icons/tray/syncing.png"),
    };
    Image::from_bytes(bytes).expect("status icon is a valid PNG")
}

struct Status {
    counts: Counts,
    locked: bool,
    syncing: bool,
}

/// Reads the current state. While unlocked the due dates come from the database (and are mirrored to
/// reminders.json, which holds only dates and counts); while locked they come from that file.
fn current_status(app: &AppHandle) -> Status {
    let st = app.state::<AppState>();
    let settings = st.settings.lock().map(|s| s.clone()).unwrap_or_default();
    let syncing = st.sync.lock().map(|g| g.is_some()).unwrap_or(false);
    let today = chrono::Local::now().format("%Y-%m-%d").to_string();
    let (locked, live) = match st.session.lock() {
        Ok(g) => match g.as_ref() {
            Some(s) => (false, s.db.reminder_snapshot().ok()),
            None => (true, None),
        },
        Err(_) => (true, None),
    };
    let snapshot: Option<ReminderSnapshot> = match live {
        Some(snap) => {
            if settings.reminders_while_locked {
                let _ = snap.write(&st.dir);
            } else {
                ReminderSnapshot::remove_file(&st.dir);
            }
            Some(snap)
        }
        None if settings.reminders_while_locked => ReminderSnapshot::read(&st.dir),
        None => None,
    };
    Status { counts: snapshot.map(|s| s.counts(&today)).unwrap_or_default(), locked, syncing }
}

fn apply_icon(app: &AppHandle, state: IconState, tip: String) {
    let st = app.state::<AppState>();
    if let Ok(mut last) = st.last_icon.lock() {
        if last.as_ref() == Some(&(state, tip.clone())) {
            return; // unchanged
        }
        *last = Some((state, tip.clone()));
    }
    if let Some(tray) = app.tray_by_id("main") {
        let _ = tray.set_icon(Some(icon_for(state)));
        let _ = tray.set_tooltip(Some(tip.as_str()));
    }
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.set_icon(icon_for(state));
    }
}

/// Called every 30 s and after any change: refreshes the tray status icon.
fn tick(app: &AppHandle) {
    let st = app.state::<AppState>();
    let settings = st.settings.lock().map(|s| s.clone()).unwrap_or_default();
    let status = current_status(app);
    let state = icon_state(status.locked, status.syncing, &status.counts);
    apply_icon(app, state, tooltip(&settings.language, state, &status.counts));
}

fn build_menu(app: &AppHandle, lang: &str) -> tauri::Result<Menu<tauri::Wry>> {
    let (open, lock, quit) = tray_labels(lang);
    let m_open = MenuItem::with_id(app, "open", open, true, None::<&str>)?;
    let m_lock = MenuItem::with_id(app, "lock", lock, true, None::<&str>)?;
    let m_quit = MenuItem::with_id(app, "quit", quit, true, None::<&str>)?;
    Menu::with_items(app, &[&m_open, &m_lock, &m_quit])
}

fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

fn lock_vault(app: &AppHandle) {
    let st = app.state::<AppState>();
    let _ = current_status(app); // refresh reminders.json one last time while unlocked
    stop_sync(&st);
    if let Ok(mut g) = st.session.lock() {
        *g = None;
    }
    wipe_view_dir(&st);
    let _ = app.emit("vault-locked", ());
    tick(app);
}

fn apply_startup(app: &AppHandle, mode: &str) {
    // The autostart plugin does not create ~/.config/autostart on Linux; enabling fails with ENOENT if it is missing.
    #[cfg(target_os = "linux")]
    if mode != "off" {
        if let Ok(cfg) = app.path().config_dir() {
            let _ = std::fs::create_dir_all(cfg.join("autostart"));
        }
    }
    let al = app.autolaunch();
    let r = if mode == "off" { al.disable() } else { al.enable() };
    if let Err(e) = r {
        eprintln!("autostart: {e}");
    }
}

// ------------------------------------------------------------------ settings

#[tauri::command]
fn settings_get(state: State<AppState>) -> Result<Value, String> {
    let mut v = state.settings.lock().map_err(err)?.to_value();
    v["tray_ok"] = json!(state.tray_ok.load(Ordering::Relaxed));
    Ok(v)
}

#[tauri::command]
fn settings_set(app: AppHandle, state: State<AppState>, patch: Value) -> Result<Value, String> {
    let (old, new) = {
        let mut s = state.settings.lock().map_err(err)?;
        let old = s.clone();
        s.apply_patch(&patch);
        s.save(&state.dir).map_err(err)?;
        (old, s.clone())
    };
    if old.startup != new.startup {
        apply_startup(&app, &new.startup);
    }
    if old.language != new.language {
        if let Some(w) = app.get_webview_window("main") {
            let _ = w.set_title(app_name(&new.language));
        }
        if let (Some(tray), Ok(menu)) = (app.tray_by_id("main"), build_menu(&app, &new.language)) {
            let _ = tray.set_menu(Some(menu));
        }
    }
    tick(&app);
    let mut v = new.to_value();
    v["tray_ok"] = json!(state.tray_ok.load(Ordering::Relaxed));
    Ok(v)
}

const MAX_TEXT_FILE: u64 = 256 * 1024;

/// Reads a small .json file the user picked (theme import).
#[tauri::command]
fn read_text_file(path: String) -> Result<String, String> {
    let p = Path::new(&path);
    if p.extension().and_then(|e| e.to_str()).map(|e| e.eq_ignore_ascii_case("json")) != Some(true) {
        return Err("only .json files".into());
    }
    if std::fs::metadata(p).map_err(err)?.len() > MAX_TEXT_FILE {
        return Err("file too large".into());
    }
    std::fs::read_to_string(p).map_err(err)
}

/// Writes a small text file the user chose (theme export, markdown, plain text).
#[tauri::command]
fn write_text_file(path: String, content: String) -> Result<(), String> {
    let ext_ok = Path::new(&path)
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| ["json", "md", "txt", "csv"].contains(&e.to_lowercase().as_str()))
        .unwrap_or(false);
    if !ext_ok {
        return Err("only .json/.md/.txt/.csv files".into());
    }
    if content.len() as u64 > MAX_TEXT_FILE {
        return Err("content too large".into());
    }
    std::fs::write(path, content).map_err(err)
}

/// Opens a case folder in the system file manager (Explorer), creating it if needed.
#[tauri::command]
fn open_case_folder(app: AppHandle, state: State<AppState>, case_id: String) -> Result<(), String> {
    let dir = with(&state, |_, a| storage::case_dir(&a.att_dir, &case_id))?;
    std::fs::create_dir_all(&dir).map_err(err)?;
    app.opener().open_path(dir.to_string_lossy().into_owned(), None::<&str>).map_err(err)
}

/// The per-case history notebook (`history.log`) as decrypted technical text,
/// newest first (capped).
#[tauri::command]
fn read_history(state: State<AppState>, case_id: String) -> Result<String, String> {
    let (dir, key) = with(&state, |s, a| Ok((storage::case_dir(&a.att_dir, &case_id)?, s.keys.files)))?;
    let p = dir.join("history.log");
    match std::fs::read(&p) {
        Ok(raw) => {
            let s = String::from_utf8_lossy(&crypto::open_info(&key, &raw).map_err(err)?).into_owned();
            Ok(s.lines().rev().take(2000).collect::<Vec<_>>().join("\n"))
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(err(e)),
    }
}

/// The same notebook as structured events (newest first), so the UI can show a
/// friendly, localised sentence instead of the technical log line.
#[tauri::command]
fn read_history_events(state: State<AppState>, case_id: String) -> Result<Vec<Value>, String> {
    let (dir, key) = with(&state, |s, a| Ok((storage::case_dir(&a.att_dir, &case_id)?, s.keys.files)))?;
    let path = dir.join("history.log");
    if !path.is_file() {
        return Ok(Vec::new());
    }
    let text = storage::read_info_text(&path, &key).map_err(err)?;
    Ok(text
        .lines()
        .rev()
        .take(2000)
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(|line| match serde_json::from_str::<Value>(line) {
            Ok(v) if v.get("kind").is_some() => v,
            _ => json!({ "kind": "legacy", "text": line }),
        })
        .collect())
}

/// Makes one template the default for its kind (mirrors `Db::set_default_template`).
#[tauri::command]
fn set_default_template(app: AppHandle, state: State<AppState>, id: String, is_default: bool) -> Result<(), String> {
    with(&state, |s, _| s.db.set_default_template(&id, is_default))?;
    tick(&app);
    Ok(())
}

// ------------------------------------------------------------------ vault

fn start_session(app: &AppHandle, keys: Keys) -> notices_core::Result<()> {
    let state = app.state::<AppState>();
    let db = Db::open_encrypted(&state.dir.join("expert_notices.db"), &keys.db)?;
    // decrypt any attachment stored in the old encrypted format, then file
    // them from the legacy flat store into their case folders
    let _ = storage::decrypt_legacy_files(&state.att_dir, &keys.files);
    let _ = storage::organize_case_dirs(&db, &state.att_dir);
    // seal old plaintext project/history files, then refresh every project document
    let _ = storage::migrate_info_files(&state.att_dir, &keys.files);
    let _ = backup::write_case_yaml_files(&db, &state.att_dir, &keys.files);
    *state.session.lock().map_err(|e| notices_core::Error::Msg(e.to_string()))? = Some(Session { db, keys });
    tick(app);
    Ok(())
}

#[tauri::command]
fn vault_status(state: State<AppState>) -> Result<&'static str, String> {
    if state.session.lock().map_err(err)?.is_some() {
        Ok("unlocked")
    } else if vault::exists(&state.dir) {
        Ok("locked")
    } else {
        Ok("uninitialized")
    }
}

#[tauri::command]
fn vault_create(app: AppHandle, state: State<AppState>, methods: Vec<Value>, hint: Option<String>) -> Result<(), String> {
    let specs: Vec<vault::Spec> = methods.iter().map(vault::Spec::from_value).collect();
    let keys = vault::create(&state.dir, &specs).map_err(err)?;
    if let Some(h) = hint {
        if !h.trim().is_empty() {
            vault::set_hint(&state.dir, h.trim()).map_err(err)?;
        }
    }
    start_session(&app, keys).map_err(err)
}

/// The ordered lineup (kinds + prompts, never secrets). Works while locked so the
/// lock screen can walk it.
#[tauri::command]
fn vault_methods(state: State<AppState>) -> Result<Vec<Value>, String> {
    vault::methods(&state.dir).map_err(err)
}

/// Walks the whole gauntlet: every secret, in order.
#[tauri::command]
fn vault_unlock_chain(app: AppHandle, state: State<AppState>, secrets: Vec<String>) -> Result<(), String> {
    let keys = vault::unlock_chain(&state.dir, &secrets).map_err(err)?;
    start_session(&app, keys).map_err(err)
}

/// Replaces the whole lineup; every current secret must be supplied (in order).
#[tauri::command]
fn vault_update_lineup(state: State<AppState>, old_secrets: Vec<String>, methods: Vec<Value>) -> Result<(), String> {
    let specs: Vec<vault::Spec> = methods.iter().map(vault::Spec::from_value).collect();
    vault::update_lineup(&state.dir, &old_secrets, &specs).map_err(err)
}

/// The plaintext reminder hint (if the user set one). No auth: this is exactly
/// what the "forgot password" screen needs. It is never the password itself.
#[tauri::command]
fn vault_hint(state: State<AppState>) -> Result<String, String> {
    Ok(vault::hint(&state.dir))
}

#[tauri::command]
fn vault_set_hint(state: State<AppState>, hint: String) -> Result<(), String> {
    vault::set_hint(&state.dir, hint.trim()).map_err(err)
}

/// Erases the vault, the encrypted database and all attachments so the app can
/// start over (used by "forgot password" and "delete everything"). The open
/// session is dropped first so no file handle blocks deletion on Windows.
fn erase_all(state: &AppState) {
    if let Ok(mut g) = state.session.lock() {
        *g = None; // drops the Db connection
    }
    let dir = &state.dir;
    let _ = std::fs::remove_file(dir.join("vault.json"));
    let _ = std::fs::remove_file(dir.join("expert_notices.db"));
    let _ = std::fs::remove_file(dir.join("expert_notices.db.enc"));
    let _ = std::fs::remove_file(dir.join("expert_notices.db-journal"));
    let _ = std::fs::remove_file(dir.join("reminders.json"));
    let _ = std::fs::remove_dir_all(&state.att_dir);
    let _ = std::fs::create_dir_all(&state.att_dir);
    wipe_view_dir(state);
}

/// Forgot-password escape hatch: wipes the (unopenable) vault so a new
/// passphrase can be created. Without the old passphrase the old data is
/// cryptographically unrecoverable; the UI steers users to their backup first.
#[tauri::command]
fn vault_wipe(app: AppHandle) -> Result<(), String> {
    let state = app.state::<AppState>();
    erase_all(&state);
    let _ = app.emit("vault-locked", ());
    tick(&app);
    Ok(())
}

/// Settings danger zone: erases everything AND resets preferences to defaults.
#[tauri::command]
fn delete_everything(app: AppHandle) -> Result<(), String> {
    let state = app.state::<AppState>();
    {
        let guard = state.session.lock().map_err(err)?;
        if guard.is_none() {
            return Err("LOCKED".into());
        }
    }
    erase_all(&state);
    if let Ok(mut s) = state.settings.lock() {
        *s = Settings::default();
        let _ = s.save(&state.dir);
    }
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.set_title(app_name("fa"));
    }
    let _ = app.emit("vault-locked", ());
    tick(&app);
    Ok(())
}

#[tauri::command]
fn vault_unlock(app: AppHandle, state: State<AppState>, passphrase: String) -> Result<(), String> {
    let keys = vault::unlock(&state.dir, &passphrase).map_err(err)?;
    start_session(&app, keys).map_err(err)
}

#[tauri::command]
fn vault_lock(app: AppHandle) -> Result<(), String> {
    lock_vault(&app);
    Ok(())
}

#[tauri::command]
fn vault_change_passphrase(state: State<AppState>, old: String, new: String) -> Result<(), String> {
    vault::change_passphrase(&state.dir, &old, &new).map_err(err)
}

// ------------------------------------------------------------------ data

#[tauri::command]
fn case_rows(state: State<AppState>) -> Result<Vec<Row>, String> {
    with(&state, |s, _| s.db.case_rows())
}

/// Server-side filtered/searched/paginated list. `query` is
/// `{filter, text: [...], ops: [{key, value, negate}], page, page_size}`.
#[tauri::command]
fn case_rows_paged(state: State<AppState>, query: Value) -> Result<Value, String> {
    let q = notices_core::db::CaseQuery::from_value(&query);
    let page = with(&state, |s, _| s.db.case_rows_paged(&q))?;
    Ok(json!({ "rows": page.rows, "total": page.total }))
}

#[tauri::command]
fn case_stats(state: State<AppState>) -> Result<Value, String> {
    with(&state, |s, _| s.db.case_stats())
}

/// Pin/unpin a case (pinned cases stay on top of the archive list).
#[tauri::command]
fn set_case_pinned(state: State<AppState>, id: String, pinned: bool) -> Result<(), String> {
    with(&state, |s, _| s.db.set_case_pinned(&id, pinned)).map(|_| ())
}

/// Persist a manual drag order for the pinned block (ids in display order).
#[tauri::command]
fn reorder_pinned(state: State<AppState>, ordered_ids: Vec<String>) -> Result<(), String> {
    with(&state, |s, _| s.db.reorder_pinned(&ordered_ids)).map(|_| ())
}

#[tauri::command]
fn get_case(state: State<AppState>, id: String) -> Result<Option<Row>, String> {
    with(&state, |s, _| s.db.get_case(&id))
}

#[tauri::command]
fn children(state: State<AppState>, table: String, case_id: String) -> Result<Vec<Row>, String> {
    with(&state, |s, _| s.db.children(&table, &case_id))
}

/// The user's text templates (not tied to any case).
#[tauri::command]
fn template_rows(state: State<AppState>) -> Result<Vec<Row>, String> {
    with(&state, |s, _| s.db.export_table("templates"))
}

/// Universal notes plus (when a case id is given) that case's notes.
#[tauri::command]
fn notes_rows(state: State<AppState>, case_id: Option<String>) -> Result<Vec<Row>, String> {
    with(&state, |s, _| s.db.scoped("notes", case_id.as_deref()))
}

/// Universal to-dos plus (when a case id is given) that case's to-dos.
#[tauri::command]
fn todo_rows(state: State<AppState>, case_id: Option<String>) -> Result<Vec<Row>, String> {
    with(&state, |s, _| s.db.scoped("todos", case_id.as_deref()))
}

#[tauri::command]
fn save(app: AppHandle, state: State<AppState>, table: String, values: Row, id: Option<String>) -> Result<String, String> {
    let is_new = id.is_none();
    let cid = case_id_of(&table, &values, id.as_deref());
    let r = with(&state, |s, _| s.db.save(&table, &values, id.as_deref()))?;
    let owner = cid.or_else(|| with(&state, |s, _| s.db.owner_case(&table, &r)).unwrap_or(None));
    if let Some(c) = owner.as_deref() {
        let label = values.get("archive_no").and_then(|v| v.as_str()).unwrap_or("");
        let kind = if is_new {
            if table == "cases" && values.get("branch_of").is_some() { "supplement" } else { "create" }
        } else {
            "save"
        };
        log_case(&state, c, kind, &table, &r, label, "");
        // keep the project's own folder document in sync
        let _ = with(&state, |s, a| backup::write_case_yaml_file(&s.db, &a.att_dir, &s.keys.files, c));
    }
    tick(&app);
    Ok(r)
}

#[tauri::command]
fn remove(app: AppHandle, state: State<AppState>, table: String, id: String) -> Result<(), String> {
    // resolve the owning case first so the history notebook stays complete
    let cid = with(&state, |s, _| s.db.owner_case(&table, &id)).unwrap_or(None);
    // for attachments, remember the stored file so we can erase it from disk
    let att = if table == "attachments" {
        with(&state, |s, _| s.db.get("attachments", &id)).unwrap_or(None)
    } else {
        None
    };
    with(&state, |s, _| s.db.remove(&table, &id))?;
    if let Some(c) = cid.as_deref() {
        log_case(&state, c, "remove", &table, &id, "", "");
        let _ = with(&state, |s, a| backup::write_case_yaml_file(&s.db, &a.att_dir, &s.keys.files, c));
    }
    // Delete the attachment bytes once no live row references them any more.
    if let Some(row) = att {
        let stored = row.get("stored_name").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let case = row.get("case_id").and_then(|v| v.as_str()).map(|s| s.to_string());
        let live = with(&state, |s, _| s.db.attachment_live_refs(&stored)).unwrap_or(1);
        if !stored.is_empty() && live == 0 {
            if let Some(c) = case.as_deref() {
                if let Ok(dir) = storage::case_dir(&state.att_dir, c) {
                    let _ = std::fs::remove_file(dir.join(&stored));
                }
            }
            let _ = std::fs::remove_file(state.att_dir.join(&stored)); // legacy flat store
        }
    }
    tick(&app);
    Ok(())
}

#[tauri::command]
fn remove_case(app: AppHandle, state: State<AppState>, id: String) -> Result<(), String> {
    with(&state, |s, _| s.db.remove_case(&id))?;
    // erase the case folder (attachments + history) so nothing is left behind
    if let Ok(dir) = storage::case_dir(&state.att_dir, &id) {
        let _ = std::fs::remove_dir_all(dir);
    }
    tick(&app);
    Ok(())
}

#[tauri::command]
fn add_attachment(
    state: State<AppState>,
    case_id: String,
    src_path: String,
    name: String,
    action_id: Option<String>,
) -> Result<String, String> {
    let r = with(&state, |s, a| {
        storage::add_attachment(
            &s.db,
            &a.att_dir,
            &s.keys.files,
            &case_id,
            Path::new(&src_path),
            &name,
            None,
            action_id.as_deref(),
        )
    })?;
    log_case(&state, &case_id, "attach", "attachments", &r, "", &name);
    Ok(r)
}

/// Decrypts an attachment into the temporary view folder and opens it with the default app.
#[tauri::command]
fn open_attachment(app: AppHandle, state: State<AppState>, case_id: String, stored_name: String) -> Result<(), String> {
    let path = with(&state, |s, a| {
        let plain = storage::read_attachment(&a.att_dir, &case_id, &stored_name, &s.keys.files)?;
        std::fs::create_dir_all(&a.view_dir)?;
        let p = a.view_dir.join(&stored_name);
        std::fs::write(&p, plain)?;
        Ok(p)
    })?;
    app.opener().open_path(path.to_string_lossy().into_owned(), None::<&str>).map_err(err)
}

/// Saves a decrypted copy of an attachment to the path the user chose (Downloads).
#[tauri::command]
fn download_attachment(state: State<AppState>, case_id: String, stored_name: String, dest_path: String) -> Result<(), String> {
    let bytes = with(&state, |s, a| storage::read_attachment(&a.att_dir, &case_id, &stored_name, &s.keys.files))?;
    std::fs::write(&dest_path, bytes).map_err(err)?;
    log_case(&state, &case_id, "download", "attachments", "", "", &stored_name);
    Ok(())
}

/// The case folder on disk (created on demand): attachments + history.log live here.
#[tauri::command]
fn case_folder(state: State<AppState>, case_id: String) -> Result<String, String> {
    let dir = with(&state, |_, a| storage::case_dir(&a.att_dir, &case_id))?;
    std::fs::create_dir_all(&dir).map_err(err)?;
    Ok(dir.to_string_lossy().into_owned())
}

/// Backup. With a passphrase the file is encrypted (.enbak); without one it is a plain ZIP
/// (needed to move data to the phone app, which cannot read .enbak yet).
#[tauri::command]
fn export_backup(state: State<AppState>, dest_path: String, passphrase: Option<String>) -> Result<(), String> {
    let zip = with(&state, |s, a| backup::export_backup_bytes(&s.db, &a.att_dir, &s.keys.files))?;
    let out = match passphrase.filter(|p| !p.is_empty()) {
        Some(p) => {
            if p.chars().count() < vault::MIN_PASSPHRASE_CHARS {
                return Err("PASSPHRASE_TOO_SHORT".into());
            }
            crypto::seal_backup(&p, &zip, KdfParams::STRONG).map_err(err)?
        }
        None => zip,
    };
    std::fs::write(dest_path, out).map_err(err)
}

/// Fails with "NEEDS_PASSPHRASE" when the file is an encrypted backup and none was given.
#[tauri::command]
fn import_backup(app: AppHandle, state: State<AppState>, src_path: String, passphrase: Option<String>) -> Result<usize, String> {
    let data = std::fs::read(&src_path).map_err(err)?;
    let zip = if crypto::is_encrypted_backup(&data) {
        let p = passphrase.filter(|p| !p.is_empty()).ok_or_else(|| "NEEDS_PASSPHRASE".to_string())?;
        crypto::open_backup(&p, &data).map_err(err)?
    } else {
        data
    };
    let n = with(&state, |s, a| backup::import_backup_bytes(&s.db, &a.att_dir, &s.keys.files, &zip))?;
    let _ = with(&state, |s, a| backup::write_case_yaml_files(&s.db, &a.att_dir, &s.keys.files));
    tick(&app);
    Ok(n)
}

#[tauri::command]
fn export_site_checklist(state: State<AppState>, case_id: String, dest_path: String) -> Result<(), String> {
    with(&state, |s, _| docx::build_site_checklist(&s.db, &case_id, Path::new(&dest_path)))
}

/// Writes the case list as a genuine .xlsx workbook (headers + rows pre-formatted by the UI).
#[tauri::command]
fn export_xlsx(_state: State<AppState>, dest_path: String, headers: Vec<String>, rows: Vec<Vec<String>>) -> Result<usize, String> {
    let bytes = notices_core::xlsx::build_xlsx(&headers, &rows).map_err(err)?;
    let n = rows.len();
    std::fs::write(&dest_path, bytes).map_err(err)?;
    Ok(n)
}

/// Imports a user font file (ttf/otf/woff/woff2) into the app font library.
#[tauri::command]
fn import_font_file(state: State<AppState>, src_path: String) -> Result<Value, String> {
    let src = Path::new(&src_path);
    let ext = src.extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
    if !["ttf", "otf", "woff", "woff2"].contains(&ext.as_str()) {
        return Err("only .ttf/.otf/.woff/.woff2 files".into());
    }
    if std::fs::metadata(src).map_err(err)?.len() > 30 * 1024 * 1024 {
        return Err("file too large".into());
    }
    let id = format!("u{}", chrono::Local::now().format("%Y%m%d%H%M%S%f"));
    let family = src
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("user-font")
        .chars()
        .take(60)
        .collect::<String>();
    let dir = state.dir.join("fonts");
    std::fs::create_dir_all(&dir).map_err(err)?;
    std::fs::copy(src, dir.join(format!("{id}.{ext}"))).map_err(err)?;
    Ok(json!({ "id": id, "family": family, "file": format!("{id}.{ext}") }))
}

/// Absolute path of an imported font file, for @font-face loading.
#[tauri::command]
fn font_file_path(state: State<AppState>, file: String) -> Result<String, String> {
    Ok(safe_font_path(&state, &file)?.to_string_lossy().into_owned())
}

fn safe_font_path(state: &State<AppState>, file: &str) -> Result<std::path::PathBuf, String> {
    if file.contains('/') || file.contains('\\') || file.contains("..") {
        return Err("invalid font file".into());
    }
    let p = state.dir.join("fonts").join(file);
    if !p.is_file() {
        return Err("font file missing".into());
    }
    Ok(p)
}

/// Raw bytes of an imported font file, so the UI can register it with `FontFace`.
#[tauri::command]
fn read_font_file(state: State<AppState>, file: String) -> Result<Response, String> {
    let p = safe_font_path(&state, &file)?;
    Ok(Response::new(std::fs::read(p).map_err(err)?))
}

#[tauri::command]
fn export_opinion_draft(state: State<AppState>, case_id: String, dest_path: String) -> Result<(), String> {
    with(&state, |s, _| docx::build_opinion_draft(&s.db, &case_id, Path::new(&dest_path)))
}

/// General per-case Word report (case card + notices + actions + payments + attachments).
#[tauri::command]
fn export_case_docx(state: State<AppState>, case_id: String, dest_path: String) -> Result<(), String> {
    with(&state, |s, _| docx::build_case_report(&s.db, &case_id, Path::new(&dest_path)))
}

// ------------------------------------------------------------------ local-network sync

const SYNC_PORT: u16 = 47800;

/// Starts the sync server and returns what the phone needs to pair (shown as a QR code).
/// The pairing secret is stored (encrypted) and reused, so a phone pairs once and
/// keeps working across sessions; "New code" rotates it.
#[tauri::command]
fn sync_start(app: AppHandle, state: State<AppState>) -> Result<Value, String> {
    let secret = {
        let guard = state.session.lock().map_err(err)?;
        let s = guard.as_ref().ok_or_else(|| "LOCKED".to_string())?;
        sync::load_or_create_secret(&state.dir, &s.keys.files).map_err(err)?
    };
    stop_sync(&state);
    let svc = Arc::new(SyncService::new(state.session.clone(), state.att_dir.clone(), state.dir.clone(), secret));
    let server = SyncServer::start(svc.clone(), &format!("0.0.0.0:{SYNC_PORT}"))
        .or_else(|_| SyncServer::start(svc, "0.0.0.0:0"))
        .map_err(err)?;
    let port = server.addr.port();
    let ip = sync::local_ip().unwrap_or_else(|| "127.0.0.1".into());
    let key = crypto::hex(&secret);
    *state.sync.lock().map_err(err)? = Some(server);
    tick(&app);
    Ok(json!({
        "ip": ip, "port": port, "secret": key,
        "uri": format!("moxarea://sync?h={ip}&p={port}&k={key}")
    }))
}

#[tauri::command]
fn sync_stop(app: AppHandle, state: State<AppState>) -> Result<(), String> {
    stop_sync(&state);
    tick(&app);
    Ok(())
}

#[tauri::command]
fn sync_running(state: State<AppState>) -> Result<bool, String> {
    Ok(state.sync.lock().map_err(err)?.is_some())
}

/// Invalidates the current pairing: phones must scan a new QR code.
#[tauri::command]
fn sync_reset_pairing(app: AppHandle, state: State<AppState>) -> Result<(), String> {
    stop_sync(&state);
    tick(&app);
    sync::reset_secret(&state.dir).map_err(err)
}

/// Sync-file envelope (plain JSON, NOT a backup): `tables` holds the same
/// per-table rows `Db::snapshot` produces, so import is latest-`updated_at`-wins.
const SYNC_FILE_FORMAT: &str = "moxarea-sync";

/// Exports every live row into a sync file for sneaker-net transfer to the phone.
/// Returns the number of rows written.
#[tauri::command]
fn export_sync_file(state: State<AppState>, dest_path: String) -> Result<usize, String> {
    let (snapshot, n, license) = with(&state, |s, _| {
        let snap = s.db.snapshot()?;
        let n: usize = notices_core::SYNC_TABLES
            .iter()
            .map(|t| snap[t].as_array().map(|a| a.len()).unwrap_or(0))
            .sum();
        let license = std::fs::read_to_string(state.dir.join("license.json")).ok();
        Ok((snap, n, license))
    })
    .map_err(err)?;
    let mut doc = json!({
        "format": SYNC_FILE_FORMAT, "version": 1,
        "exported_at": notices_core::time::now_iso(), "tables": snapshot,
    });
    if let Some(l) = license {
        doc["license"] = Value::String(l);
    }
    std::fs::write(&dest_path, serde_json::to_vec_pretty(&doc).map_err(err)?).map_err(err)?;
    Ok(n)
}

/// Imports a sync file (or a bare tables object); newest `updated_at` wins per row.
/// Returns the number of rows changed. Attachments travel over Wi-Fi sync, not files.
#[tauri::command]
fn import_sync_file(app: AppHandle, state: State<AppState>, src_path: String) -> Result<usize, String> {
    let raw = std::fs::read(&src_path).map_err(err)?;
    if raw.len() > 256 * 1024 * 1024 {
        return Err("BAD_SYNC_FILE".into());
    }
    let doc: Value = serde_json::from_slice(&raw).map_err(|_| "BAD_SYNC_FILE".to_string())?;
    if let Some(f) = doc.get("format").and_then(Value::as_str) {
        if f != SYNC_FILE_FORMAT {
            return Err("BAD_SYNC_FILE".into());
        }
    }
    let tables = doc.get("tables").unwrap_or(&doc);
    let changed = with(&state, |s, _| s.db.merge_snapshot(tables))?;
    if let Some(lic) = doc.get("license").and_then(Value::as_str) {
        let _ = std::fs::write(state.dir.join("license.json"), lic);
    }
    tick(&app);
    Ok(changed)
}

// ------------------------------------------------------------------ stored attachment bytes

/// Decrypted bytes of a stored attachment (for previews); never written to disk.
#[tauri::command]
fn read_attachment_bytes(state: State<AppState>, case_id: String, stored_name: String) -> Result<Response, String> {
    let bytes = with(&state, |s, a| storage::read_attachment(&a.att_dir, &case_id, &stored_name, &s.keys.files))?;
    Ok(Response::new(bytes))
}

#[tauri::command]
fn open_path(app: AppHandle, path: String) -> Result<(), String> {
    app.opener().open_path(path, None::<&str>).map_err(err)
}

// ------------------------------------------------------------------ licensing (DAHGAN engine)

#[tauri::command]
fn license_status(state: State<AppState>) -> Result<Value, String> {
    let path = state.dir.join("license.json");
    if !path.is_file() {
        return Ok(json!({"licensed": false, "reason": "no license file"}));
    }
    match verify_license_file(&path) {
        Ok(lic) => {
            if lic.check_not_expired().is_ok() {
                Ok(json!({"licensed": true}))
            } else {
                Ok(json!({"licensed": false, "reason": "expired"}))
            }
        }
        Err(e) => Ok(json!({"licensed": false, "reason": e.to_string()})),
    }
}

#[tauri::command]
fn activate_license(state: State<AppState>, path: String) -> Result<Value, String> {
    let lic = verify_license_file(std::path::Path::new(&path)).map_err(err)?;
    lic.check_not_expired().map_err(err)?;
    let contents = std::fs::read_to_string(&path).map_err(err)?;
    std::fs::write(state.dir.join("license.json"), contents).map_err(err)?;
    Ok(json!({"ok": true}))
}
fn main() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, Some(vec!["--autostart"])))
        .setup(|app| {
            let dir = app.path().app_data_dir()?;
            let att_dir = dir.join("attachments");
            std::fs::create_dir_all(&att_dir)?;
            let settings = Settings::load(&dir);
            let lang = settings.language.clone();
            let start_in_tray = std::env::args().any(|a| a == "--autostart") && settings.startup == "tray";
            let state = AppState {
                view_dir: dir.join("view"),
                dir,
                att_dir,
                session: Arc::new(Mutex::new(None)),
                sync: Mutex::new(None),
                settings: Mutex::new(settings.clone()),
                quitting: AtomicBool::new(false),
                tray_ok: AtomicBool::new(false),
                last_icon: Mutex::new(None),
            };
            wipe_view_dir(&state); // leftovers from a crash
            app.manage(state);

            // The tray is optional: if it cannot be created (e.g. no appindicator on Linux) the app still
            // works, and "close/minimize to tray" are ignored so the window can never disappear for good.
            let handle = app.handle().clone();
            let tray = build_menu(&handle, &lang).and_then(|menu| {
                TrayIconBuilder::with_id("main")
                    .icon(icon_for(IconState::Locked))
                    .tooltip(tooltip(&lang, IconState::Locked, &Counts::default()))
                    .menu(&menu)
                    .show_menu_on_left_click(false)
                    .on_menu_event(|app, ev| match ev.id.as_ref() {
                        "open" => show_main(app),
                        "lock" => lock_vault(app),
                        "quit" => {
                            app.state::<AppState>().quitting.store(true, Ordering::Relaxed);
                            app.exit(0);
                        }
                        _ => {}
                    })
                    .on_tray_icon_event(|tray, ev| {
                        if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = ev {
                            show_main(tray.app_handle());
                        }
                    })
                    .build(&handle)
            });
            match tray {
                Ok(_) => app.state::<AppState>().tray_ok.store(true, Ordering::Relaxed),
                Err(e) => eprintln!("tray unavailable: {e}"),
            }

            if !(start_in_tray && app.state::<AppState>().tray_ok.load(Ordering::Relaxed)) {
                if let Some(w) = app.get_webview_window("main") {
                    w.show()?;
                }
            }
            apply_startup(&handle, &settings.startup);
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.set_title(app_name(&settings.language));
            }

            tick(&handle);
            std::thread::spawn(move || loop {
                std::thread::sleep(Duration::from_secs(30));
                tick(&handle);
            });
            Ok(())
        })
        .on_window_event(|window, event| {
            let state = window.app_handle().state::<AppState>();
            let tray_ok = state.tray_ok.load(Ordering::Relaxed);
            let (close_to_tray, minimize_to_tray) = state
                .settings
                .lock()
                .map(|s| (s.close_to_tray, s.minimize_to_tray))
                .unwrap_or((false, false));
            match event {
                WindowEvent::CloseRequested { api, .. } => {
                    if tray_ok && close_to_tray && !state.quitting.load(Ordering::Relaxed) {
                        api.prevent_close();
                        let _ = window.hide();
                    } else {
                        wipe_view_dir(&state);
                    }
                }
                WindowEvent::Resized(_) => {
                    if tray_ok && minimize_to_tray && window.is_minimized().unwrap_or(false) {
                        let _ = window.hide();
                    }
                }
                _ => {}
            }
        })
        .invoke_handler(tauri::generate_handler![
            settings_get,
            settings_set,
            read_text_file,
            write_text_file,
            vault_status,
            vault_create,
            vault_methods,
            vault_unlock_chain,
            vault_update_lineup,
            vault_hint,
            vault_set_hint,
            vault_wipe,
            delete_everything,
            vault_unlock,
            vault_lock,
            vault_change_passphrase,
            case_rows,
            case_rows_paged,
            case_stats,
            set_case_pinned,
            reorder_pinned,
            get_case,
            children,
            template_rows,
            notes_rows,
            todo_rows,
            save,
            remove,
            remove_case,
            add_attachment,
            open_attachment,
            download_attachment,
            case_folder,
            open_case_folder,
            read_history,
            read_history_events,
            set_default_template,
            export_backup,
            import_backup,
            export_opinion_draft,
            export_site_checklist,
            export_case_docx,
            export_xlsx,
            import_font_file,
            font_file_path,
            read_font_file,
            sync_start,
            sync_stop,
            sync_running,
            sync_reset_pairing,
            export_sync_file,
            import_sync_file,
            read_attachment_bytes,
            open_path,
            license_status,
            activate_license
        ])
        .build(tauri::generate_context!())
        .expect("error while building Moxarea");

    app.run(|handle, event| {
        if let RunEvent::Exit = event {
            wipe_view_dir(&handle.state::<AppState>());
        }
    });
}
