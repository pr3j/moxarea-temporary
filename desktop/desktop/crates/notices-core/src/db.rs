use crate::crypto::{self, Key32};
use crate::{time, Error, Result};
use rusqlite::{params, params_from_iter, types::Value as Sql, types::ValueRef, Connection, OptionalExtension};
use serde_json::{Map, Value};
use std::path::Path;

pub type Row = Map<String, Value>;

pub const SYNC_TABLES: [&str; 8] = ["cases", "notices", "actions", "attachments", "payments", "templates", "notes", "todos"];

const SCHEMA: &str = include_str!("../schema.sql");

/// Whitelist of columns per table. Also guards every interpolated identifier.
pub fn columns(table: &str) -> Result<&'static [&'static str]> {
    Ok(match table {
        "cases" => &[
            "id", "archive_no", "branch", "notified_on", "duty", "description", "expert_type",
            "expert_names", "parties", "party_contacts", "phone", "location", "fee_status", "status",
            "branch_of", "duties", "pinned", "pin_order", "created_at", "updated_at", "deleted",
        ],
        "notices" => &[
            "id", "case_id", "kind", "received_on", "due_on", "urgent", "text", "done", "created_at",
            "updated_at", "deleted",
        ],
        "actions" => &[
            "id", "case_id", "kind", "done_on", "note", "result", "created_at", "updated_at",
            "deleted",
        ],
        "attachments" => &[
            "id", "case_id", "notice_id", "action_id", "file_name", "stored_name", "created_at",
            "updated_at", "deleted",
        ],
        "payments" => &[
            "id", "case_id", "amount", "paid_on", "destination", "note", "created_at", "updated_at",
            "deleted",
        ],
        "templates" => &[
            "id", "name", "kind", "body", "is_default", "created_at", "updated_at", "deleted",
        ],
        "notes" => &["id", "case_id", "body", "created_at", "updated_at", "deleted"],
        "todos" => &["id", "case_id", "text", "done", "created_at", "updated_at", "deleted"],
        _ => return Err(Error::Msg(format!("unknown table: {table}"))),
    })
}

fn to_sql(v: &Value) -> Result<Sql> {
    Ok(match v {
        Value::Null => Sql::Null,
        Value::Bool(b) => Sql::Integer(*b as i64),
        Value::Number(n) => match n.as_i64() {
            Some(i) => Sql::Integer(i),
            None => Sql::Real(n.as_f64().unwrap_or(0.0)),
        },
        Value::String(s) => Sql::Text(s.clone()),
        _ => return Err(Error::Msg("unsupported value type".into())),
    })
}

fn is_plaintext_sqlite(path: &Path) -> bool {    use std::io::Read;
    let mut head = [0u8; 16];
    std::fs::File::open(path)
        .and_then(|mut f| f.read_exact(&mut head))
        .map(|_| &head == b"SQLite format 3\0")
        .unwrap_or(false)
}

/// Returns the linked SQLCipher version, or `None` when this binary was built
/// without SQLCipher (plain SQLite). Used to fail fast with a clear message
/// instead of the cryptic `no such function: sqlcipher_export`.
fn cipher_version(conn: &Connection) -> Option<String> {
    conn.query_row("PRAGMA cipher_version;", [], |r| r.get::<_, Option<String>>(0))
        .unwrap_or(None)
}

fn ensure_sqlcipher(conn: &Connection) -> Result<()> {
    match cipher_version(conn) {
        Some(v) if !v.trim().is_empty() => Ok(()),
        _ => Err(Error::Msg("SQLCIPHER_UNAVAILABLE".into())),
    }
}

/// Copies one table from a plaintext connection into an encrypted one.
/// Only columns present on both sides are copied, so old databases without
/// newer columns (e.g. `due_on`) still migrate.
fn copy_table(plain: &Connection, enc: &Connection, table: &str) -> Result<()> {
    let wanted = columns(table)?;
    let mut existing: Vec<String> = Vec::new();
    {
        let mut st = plain.prepare(&format!("PRAGMA table_info({table})"))?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            existing.push(r.get::<_, String>(1)?);
        }
    }
    let cols: Vec<&str> = wanted.iter().copied().filter(|c| existing.contains(&c.to_string())).collect();
    if cols.is_empty() {
        return Ok(());
    }
    let list = cols.join(", ");
    let mut st = plain.prepare(&format!("SELECT {list} FROM {table}"))?;
    let names: Vec<String> = st.column_names().iter().map(|s| s.to_string()).collect();
    let mut rows = st.query([])?;
    let ph = vec!["?"; cols.len()].join(",");
    let insert = format!("INSERT INTO {table} ({}) VALUES ({ph})", names.join(","));
    let mut ins = enc.prepare(&insert)?;
    while let Some(r) = rows.next()? {
        let mut vals: Vec<Sql> = Vec::with_capacity(names.len());
        for i in 0..names.len() {
            vals.push(match r.get_ref(i)? {
                ValueRef::Null => Sql::Null,
                ValueRef::Integer(v) => Sql::Integer(v),
                ValueRef::Real(v) => Sql::Real(v),
                ValueRef::Text(v) => Sql::Text(String::from_utf8_lossy(v).into_owned()),
                ValueRef::Blob(v) => Sql::Blob(v.to_vec()),
            });
        }
        ins.execute(params_from_iter(vals))?;
    }
    Ok(())
}

/// Manual fallback when `sqlcipher_export` is unavailable: rebuilds the
/// encrypted database row by row. Requires SQLCipher on the encrypted side.
fn migrate_manual(path: &Path, key: &Key32, tmp: &Path) -> Result<()> {
    let _ = std::fs::remove_file(tmp);
    let plain = Connection::open(path)?;
    {
        let enc = Connection::open(tmp)?;
        enc.execute_batch(&format!("PRAGMA key = \"x'{}'\";", crypto::hex(key)))?;
        ensure_sqlcipher(&enc)?;
        enc.execute_batch(SCHEMA)?;
        enc.execute_batch("BEGIN")?;
        let res: Result<()> = (|| {
            for t in SYNC_TABLES {
                // a table missing in a very old file is fine
                let n: i64 = plain
                    .query_row(
                        "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
                        [t],
                        |r| r.get(0),
                    )
                    .unwrap_or(0);
                if n > 0 {
                    copy_table(&plain, &enc, t)?;
                }
            }
            Ok(())
        })();
        match res {
            Ok(()) => enc.execute_batch("COMMIT")?,
            Err(e) => {
                let _ = enc.execute_batch("ROLLBACK");
                return Err(e);
            }
        }
        // sanity: the new file must not be plaintext
        drop(enc);
    }
    drop(plain);
    if is_plaintext_sqlite(tmp) {
        let _ = std::fs::remove_file(tmp);
        return Err(Error::Msg("SQLCIPHER_UNAVAILABLE".into()));
    }
    std::fs::remove_file(path)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// One-time upgrade of an old unencrypted database file to SQLCipher.
fn migrate_plaintext(path: &Path, key: &Key32) -> Result<()> {
    if !path.exists() || !is_plaintext_sqlite(path) {
        return Ok(());
    }
    // Empty (0-byte) files created by a previous failed open are just removed.
    if std::fs::metadata(path).map(|m| m.len()).unwrap_or(1) == 0 {
        std::fs::remove_file(path)?;
        return Ok(());
    }
    let tmp = path.with_extension("db.enc");
    let _ = std::fs::remove_file(&tmp);
    {
        let conn = Connection::open(path)?;
        // Fail fast when the binary has no SQLCipher support at all.
        if cipher_version(&conn).map(|v| v.trim().is_empty()).unwrap_or(true) {
            // `cipher_version` on the plaintext handle may be empty even in a
            // good build; verify with a fresh in-memory handle instead.
            let probe = Connection::open_in_memory()?;
            ensure_sqlcipher(&probe)?;
        }
        let target = tmp.to_string_lossy().replace('\'', "''");
        let exported = conn.execute_batch(&format!(
            "ATTACH DATABASE '{target}' AS enc KEY \"x'{}'\"; SELECT sqlcipher_export('enc'); DETACH DATABASE enc;",
            crypto::hex(key)
        ));
        match exported {
            Ok(()) => {}
            Err(e) => {
                let msg = e.to_string();
                drop(conn);
                if msg.contains("no such function: sqlcipher_export") {
                    // Old/plain SQLite build or stripped export: copy manually.
                    return migrate_manual(path, key, &tmp);
                }
                let _ = std::fs::remove_file(&tmp);
                return Err(Error::Db(e));
            }
        }
    }
    if is_plaintext_sqlite(&tmp) {
        let _ = std::fs::remove_file(&tmp);
        return Err(Error::Msg("SQLCIPHER_UNAVAILABLE".into()));
    }
    std::fs::remove_file(path)?;
    std::fs::rename(&tmp, path)?;
    Ok(())
}

pub struct Db {
    conn: Connection,
}

/// One structured search operator from the frontend parser (see desktop src/search.ts).
#[derive(Debug, Clone)]
pub struct CaseOp {
    pub key: String,
    pub value: String,
    pub negate: bool,
}

/// Server-side list query: tab filter + parsed search + pagination.
#[derive(Debug, Clone, Default)]
pub struct CaseQuery {
    pub filter: String,
    pub text: Vec<String>,
    pub ops: Vec<CaseOp>,
    pub page: u32,
    pub page_size: u32,
}

pub struct CasePage {
    pub rows: Vec<Row>,
    pub total: usize,
}

impl CaseQuery {
    /// Parses the wire format the frontend sends:
    /// `{filter, text: [...], ops: [{key, value, negate}], page, page_size}`.
    pub fn from_value(v: &Value) -> Self {
        let arr = |k: &str| {
            v[k].as_array()
                .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
                .unwrap_or_default()
        };
        Self {
            filter: v["filter"].as_str().unwrap_or("open").to_string(),
            text: arr("text"),
            ops: v["ops"]
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter_map(|o| {
                            Some(CaseOp {
                                key: o["key"].as_str()?.to_string(),
                                value: o["value"].as_str().unwrap_or("").to_string(),
                                negate: o["negate"].as_bool().unwrap_or(false),
                            })
                        })
                        .collect()
                })
                .unwrap_or_default(),
            page: v["page"].as_u64().unwrap_or(1).max(1) as u32,
            page_size: v["page_size"].as_u64().unwrap_or(20).clamp(5, 200) as u32,
        }
    }
}

/// Persian/Arabic-Indic digits folded to Latin, so `۱۲۳` matches `123`.
fn fold_digits(s: &str) -> String {
    s.chars()
        .map(|c| match c {
            '۰' | '٠' => '0',
            '۱' | '١' => '1',
            '۲' | '٢' => '2',
            '۳' | '٣' => '3',
            '۴' | '٤' => '4',
            '۵' | '٥' => '5',
            '۶' | '٦' => '6',
            '۷' | '٧' => '7',
            '۸' | '٨' => '8',
            '۹' | '٩' => '9',
            _ => c,
        })
        .collect()
}

/// Same folding inside SQL via a custom `fold()` function (this SQLCipher
/// build predates SQLite's `translate()`). Registered on every connection
/// the app opens; plain `Connection::open` handles in tests never run fold SQL.
fn fold_col(col: &str) -> String {
    format!("fold({col})")
}

fn register_fold(conn: &Connection) -> Result<()> {
    use rusqlite::functions::FunctionFlags;
    conn.create_scalar_function(
        "fold",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |ctx| {
            let s: Option<String> = ctx.get(0)?;
            Ok(fold_digits(&s.unwrap_or_default()))
        },
    )?;
    Ok(())
}

fn escape_like(s: &str) -> String {
    s.replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_")
}

fn norm_status(v: &str) -> Option<&'static str> {
    Some(match v {
        "open" | "باز" => "open",
        "done" | "تمام‌شده" | "تمام شده" | "تمامشده" => "done",
        _ => return None,
    })
}

fn norm_fee(v: &str) -> Option<&'static str> {
    Some(match v {
        "unpaid" | "پرداخت‌نشده" | "پرداخت نشده" => "unpaid",
        "partial" | "بخشی" | "بخشی پرداخت شده" => "partial",
        "paid" | "پرداخت‌شده" | "پرداخت شده" => "paid",
        _ => return None,
    })
}

fn norm_bool(v: &str) -> Option<bool> {
    let t = v.trim().to_lowercase();
    match t.as_str() {
        "1" | "true" | "yes" | "بله" | "دارد" | "هست" => Some(true),
        "0" | "false" | "no" | "خیر" | "ندارد" | "نیست" => Some(false),
        _ => None,
    }
}

impl Db {
    pub fn open(path: &Path) -> Result<Self> {
        let conn = Connection::open(path)?;
        register_fold(&conn)?;
        Self::init(conn)
    }

    /// Opens (or creates) a SQLCipher-encrypted database with a raw 256-bit key.
    /// An existing plaintext database at `path` is encrypted in place first.
    pub fn open_encrypted(path: &Path, key: &Key32) -> Result<Self> {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        migrate_plaintext(path, key)?;
        let conn = Connection::open(path)?;
        register_fold(&conn)?;
        conn.execute_batch(&format!("PRAGMA key = \"x'{}'\";", crypto::hex(key)))?;
        // The binary must actually speak SQLCipher; otherwise a fresh database
        // would silently be plaintext and the *next* login would fail in
        // `migrate_plaintext` with `no such function: sqlcipher_export`.
        ensure_sqlcipher(&conn)?;
        // Soften `PRAGMA key` mistakes into DB_UNREADABLE (wrong passphrase /
        // corrupt file) instead of leaking SQLite internals to the UI.
        conn.query_row("SELECT COUNT(*) FROM sqlite_master", [], |r| r.get::<_, i64>(0))
            .map_err(|_| Error::Msg("DB_UNREADABLE".into()))?;
        // A correctly keyed SQLCipher file is never plaintext on disk.
        // (Only checked for files that already existed before this call.)
        Self::init(conn)
    }

    pub fn open_in_memory() -> Result<Self> {
        let conn = Connection::open_in_memory()?;
        register_fold(&conn)?;
        Self::init(conn)
    }

    fn init(conn: Connection) -> Result<Self> {
        let n: i64 = conn.query_row(
            "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='cases'",
            [],
            |r| r.get(0),
        )?;
        if n == 0 {
            conn.execute_batch(SCHEMA)?;
        } else {
            // upgrade older databases in place (every version so far)
            Self::ensure_column(&conn, "notices", "due_on", "TEXT")?;
            Self::ensure_column(&conn, "cases", "phone", "TEXT")?;
            Self::ensure_column(&conn, "cases", "party_contacts", "TEXT NOT NULL DEFAULT '[]'")?;
            Self::ensure_column(&conn, "cases", "expert_names", "TEXT NOT NULL DEFAULT '[]'")?;
            Self::ensure_column(&conn, "cases", "branch_of", "TEXT")?;
            Self::ensure_column(&conn, "cases", "duties", "TEXT NOT NULL DEFAULT '[]'")?;
            Self::ensure_column(&conn, "cases", "pinned", "INTEGER NOT NULL DEFAULT 0")?;
            Self::ensure_column(&conn, "cases", "pin_order", "INTEGER NOT NULL DEFAULT 0")?;
            Self::ensure_column(&conn, "attachments", "action_id", "TEXT")?;
            conn.execute_batch(
                "CREATE TABLE IF NOT EXISTS payments (
                   id TEXT PRIMARY KEY, case_id TEXT NOT NULL REFERENCES cases(id),
                   amount TEXT NOT NULL, paid_on TEXT, destination TEXT, note TEXT,
                   created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
                   deleted INTEGER NOT NULL DEFAULT 0);
                 CREATE TABLE IF NOT EXISTS templates (
                   id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL,
                   body TEXT NOT NULL, is_default INTEGER NOT NULL DEFAULT 0,
                   created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
                   deleted INTEGER NOT NULL DEFAULT 0);
                 CREATE INDEX IF NOT EXISTS idx_payments_case ON payments(case_id);
                 CREATE INDEX IF NOT EXISTS idx_templates_kind ON templates(kind, is_default);
                 CREATE INDEX IF NOT EXISTS idx_attach_action ON attachments(action_id);
                 CREATE INDEX IF NOT EXISTS idx_cases_status ON cases(status, deleted);
                 CREATE INDEX IF NOT EXISTS idx_cases_archive ON cases(archive_no);
                 CREATE INDEX IF NOT EXISTS idx_cases_branch ON cases(branch);
                 CREATE INDEX IF NOT EXISTS idx_notices_due ON notices(due_on);
                 CREATE TABLE IF NOT EXISTS notes (
                   id TEXT PRIMARY KEY, case_id TEXT, body TEXT NOT NULL,
                   created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
                   deleted INTEGER NOT NULL DEFAULT 0);
                 CREATE TABLE IF NOT EXISTS todos (
                   id TEXT PRIMARY KEY, case_id TEXT, text TEXT NOT NULL,
                   done INTEGER NOT NULL DEFAULT 0,
                   created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
                   deleted INTEGER NOT NULL DEFAULT 0);
                 CREATE INDEX IF NOT EXISTS idx_notes_case ON notes(case_id);
                 CREATE INDEX IF NOT EXISTS idx_todos_case ON todos(case_id);",
            )?;
            Self::ensure_column(&conn, "payments", "destination", "TEXT")?;
        }
        Ok(Self { conn })
    }

    fn ensure_column(conn: &Connection, table: &str, column: &str, ddl: &str) -> Result<()> {
        let mut has = false;
        {
            let mut st = conn.prepare(&format!("PRAGMA table_info({table})"))?;
            let mut rows = st.query([])?;
            while let Some(r) = rows.next()? {
                if r.get::<_, String>(1)? == column {
                    has = true;
                }
            }
        }
        if !has {
            conn.execute_batch(&format!("ALTER TABLE {table} ADD COLUMN {column} {ddl}"))?;
        }
        Ok(())
    }

    fn query(&self, sql: &str, params: Vec<Sql>) -> Result<Vec<Row>> {
        let mut stmt = self.conn.prepare(sql)?;
        let names: Vec<String> = stmt.column_names().iter().map(|s| s.to_string()).collect();
        let mut rows = stmt.query(params_from_iter(params))?;
        let mut out = Vec::new();
        while let Some(r) = rows.next()? {
            let mut m = Row::new();
            for (i, n) in names.iter().enumerate() {
                let v = match r.get_ref(i)? {
                    ValueRef::Null | ValueRef::Blob(_) => Value::Null,
                    ValueRef::Integer(i) => Value::from(i),
                    ValueRef::Real(f) => Value::from(f),
                    ValueRef::Text(t) => Value::String(String::from_utf8_lossy(t).into_owned()),
                };
                m.insert(n.clone(), v);
            }
            out.push(m);
        }
        Ok(out)
    }

    /// Insert (id == None) or update. `id`, `created_at`, `updated_at` in `values` are ignored.
    pub fn save(&self, table: &str, values: &Row, id: Option<&str>) -> Result<String> {
        let cols = columns(table)?;
        let now = time::now_iso();
        let mut pairs: Vec<(&'static str, Sql)> = Vec::new();
        for (k, v) in values {
            if matches!(k.as_str(), "id" | "created_at" | "updated_at") {
                continue;
            }
            if let Some(c) = cols.iter().find(|c| **c == k.as_str()) {
                pairs.push((c, to_sql(v)?));
            }
        }
        match id {
            None => {
                let new_id = uuid::Uuid::new_v4().to_string();
                let mut names = vec!["id", "created_at", "updated_at"];
                let mut vals = vec![Sql::Text(new_id.clone()), Sql::Text(now.clone()), Sql::Text(now)];
                if !pairs.iter().any(|(c, _)| *c == "deleted") {
                    names.push("deleted");
                    vals.push(Sql::Integer(0));
                }
                for (c, v) in pairs {
                    names.push(c);
                    vals.push(v);
                }
                let ph = vec!["?"; names.len()].join(",");
                let sql = format!("INSERT INTO {table} ({}) VALUES ({ph})", names.join(","));
                self.conn.execute(&sql, params_from_iter(vals))?;
                Ok(new_id)
            }
            Some(id) => {
                let mut sets: Vec<String> = pairs.iter().map(|(c, _)| format!("{c}=?")).collect();
                let mut vals: Vec<Sql> = pairs.into_iter().map(|(_, v)| v).collect();
                sets.push("updated_at=?".into());
                vals.push(Sql::Text(now));
                vals.push(Sql::Text(id.to_string()));
                let sql = format!("UPDATE {table} SET {} WHERE id=?", sets.join(","));
                self.conn.execute(&sql, params_from_iter(vals))?;
                Ok(id.to_string())
            }
        }
    }

    pub fn remove(&self, table: &str, id: &str) -> Result<()> {
        let mut v = Row::new();
        v.insert("deleted".into(), Value::from(1));
        self.save(table, &v, Some(id)).map(|_| ())
    }

    /// Soft-deletes a case together with its notices, actions, attachments,
    /// payments, notes and to-dos.
    pub fn remove_case(&self, id: &str) -> Result<()> {
        let now = time::now_iso();
        for t in ["notices", "actions", "attachments", "payments", "notes", "todos"] {
            self.conn.execute(
                &format!("UPDATE {t} SET deleted=1, updated_at=?1 WHERE case_id=?2"),
                rusqlite::params![now, id],
            )?;
        }
        self.remove("cases", id)
    }

    /// Pin/unpin a case. Pinning appends it after the current pinned block
    /// (pin_order = max + 1); unpinning leaves the other pins' order untouched.
    pub fn set_case_pinned(&self, id: &str, pinned: bool) -> Result<()> {
        let now = time::now_iso();
        if pinned {
            let max: i64 =
                self.conn.query_row("SELECT COALESCE(MAX(pin_order), 0) FROM cases WHERE pinned=1 AND deleted=0", [], |r| r.get(0))?;
            self.conn.execute(
                "UPDATE cases SET pinned=1, pin_order=?1, updated_at=?2 WHERE id=?3",
                rusqlite::params![max + 1, now, id],
            )?;
        } else {
            self.conn.execute(
                "UPDATE cases SET pinned=0, pin_order=0, updated_at=?1 WHERE id=?2",
                rusqlite::params![now, id],
            )?;
        }
        Ok(())
    }

    /// Rewrites pin_order following the given display order (pinned cases only).
    pub fn reorder_pinned(&self, ordered_ids: &[String]) -> Result<()> {
        let now = time::now_iso();
        for (i, id) in ordered_ids.iter().enumerate() {
            self.conn.execute(
                "UPDATE cases SET pin_order=?1, updated_at=?2 WHERE id=?3 AND pinned=1",
                rusqlite::params![i as i64 + 1, now, id],
            )?;
        }
        Ok(())
    }

    /// Live cases with counters. `overdue_count` = open notices past `due_on`;
    /// `due_soon` = open notices due within the next 3 days.
    /// `supplementary_count` = 1 when the case is itself a تکمیلی (branch) copy; `payment_count` = live payments.
    pub fn case_rows(&self) -> Result<Vec<Row>> {
        let today = time::today_iso();
        let soon = time::add_days_iso(&today, 3);
        self.query(
            "SELECT c.*,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0) AS notice_count,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0
                  AND n.urgent=1 AND n.done=0) AS urgent_open,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0
                  AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on < ?1) AS overdue_count,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0
                  AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on >= ?1 AND n.due_on <= ?2) AS due_soon,
                (SELECT COUNT(*) FROM actions a WHERE a.case_id=c.id AND a.deleted=0) AS action_count,
                (CASE WHEN (c.branch_of IS NOT NULL AND c.branch_of<>'') OR (c.duties IS NOT NULL AND c.duties<>'' AND c.duties<>'[]') THEN 1 ELSE 0 END) AS supplementary_count,
                (SELECT COUNT(*) FROM payments p WHERE p.case_id=c.id AND p.deleted=0) AS payment_count,
                (SELECT COUNT(*) FROM cases k WHERE k.branch_of=c.id AND k.deleted=0) AS branch_count
              FROM cases c WHERE c.deleted=0
               ORDER BY c.pinned DESC, c.pin_order ASC, urgent_open DESC, overdue_count DESC, c.status ASC, c.notified_on DESC",
            vec![Sql::Text(today), Sql::Text(soon)],
        )
    }

    /// Server-side list query: tab filter + parsed search + pagination in SQL,
    /// so even a million rows stay fast (only one page crosses the IPC bridge).
    /// See `CaseQuery::from_value` for the wire format the frontend sends.
    pub fn case_rows_paged(&self, q: &CaseQuery) -> Result<CasePage> {
        let today = time::today_iso();
        let soon = time::add_days_iso(&today, 3);
        let mut where_parts = vec!["c.deleted=0".to_string()];
        let mut params: Vec<Sql> = vec![];
        // tab filter (whitelisted)
        match q.filter.as_str() {
            "open" => where_parts.push("c.status='open'".into()),
            "urgent" => where_parts.push(
                "c.status='open' AND EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.urgent=1 AND n.done=0)".into()),
            "overdue" => {
                where_parts.push("c.status='open' AND EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0 AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on < ?)".into());
                params.push(Sql::Text(today.clone()));
            }
            "noAction" => where_parts.push(
                "c.status='open' AND NOT EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0)".into()),
            "unpaid" => where_parts.push("c.status='open' AND c.fee_status<>'paid'".into()),
            "done" => where_parts.push("c.status<>'open'".into()),
            "visit" => where_parts.push(
                "c.status='open' AND EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0 AND a.kind='visit')".into()),
            "supplementary" => where_parts.push(
                "((c.branch_of IS NOT NULL AND c.branch_of<>'') OR (c.duties IS NOT NULL AND c.duties<>'' AND c.duties<>'[]'))".into()),
            _ => {}
        }
        // free-text tokens (AND): every token must appear in some field
        for tok in &q.text {
            let (neg, t) = match tok.strip_prefix('-') {
                Some(rest) => (true, rest),
                None => (false, tok.as_str()),
            };
            if t.is_empty() {
                continue;
            }
            let pat = format!("%{}%", escape_like(&fold_digits(t)));
            let mut ors = Vec::new();
            for col in ["archive_no", "branch", "duty", "description", "parties", "location", "phone"] {
                ors.push(format!("{} LIKE ? ESCAPE '\\'", fold_col(col)));
                params.push(Sql::Text(pat.clone()));
            }
            let expr = format!("({})", ors.join(" OR "));
            where_parts.push(if neg { format!("NOT {expr}") } else { expr });
        }
        // structured operators (canonical values come from the frontend parser)
        for op in &q.ops {
            if let Some(pred) = Self::op_predicate(op, &mut params) {
                where_parts.push(pred);
            }
        }
        // same counter columns as case_rows, then filter + order + page
        let select = "SELECT c.*,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0) AS notice_count,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0
                  AND n.urgent=1 AND n.done=0) AS urgent_open,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0
                  AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on < ?) AS overdue_count,
               (SELECT COUNT(*) FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0
                  AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on >= ? AND n.due_on <= ?) AS due_soon,
               (SELECT COUNT(*) FROM actions a WHERE a.case_id=c.id AND a.deleted=0) AS action_count,
               (CASE WHEN (c.branch_of IS NOT NULL AND c.branch_of<>'') OR (c.duties IS NOT NULL AND c.duties<>'' AND c.duties<>'[]') THEN 1 ELSE 0 END) AS supplementary_count,
               (SELECT COUNT(*) FROM payments p WHERE p.case_id=c.id AND p.deleted=0) AS payment_count,
               (SELECT COUNT(*) FROM cases k WHERE k.branch_of=c.id AND k.deleted=0) AS branch_count
             FROM cases c";
        let mut head_params = vec![Sql::Text(today.clone()), Sql::Text(today), Sql::Text(soon)];
        let from_where = format!("FROM cases c WHERE {}", where_parts.join(" AND "));
        let total: i64 = self.conn.query_row(
            &format!("SELECT COUNT(*) {from_where}"),
            params_from_iter(params.clone()),
            |r| r.get(0),
        )?;
        let size = q.page_size.clamp(5, 200) as usize;
        let page = q.page.max(1) as usize;
        let rows = if total == 0 {
            Vec::new()
        } else {
            let sql = format!(
                "{select} WHERE {} ORDER BY c.pinned DESC, c.pin_order ASC, urgent_open DESC, overdue_count DESC, c.status ASC, c.notified_on DESC LIMIT ? OFFSET ?",
                where_parts.join(" AND ")
            );
            head_params.extend(params);
            head_params.push(Sql::Integer(size as i64));
            head_params.push(Sql::Integer(((page - 1) * size) as i64));
            self.query(&sql, head_params)?
        };
        Ok(CasePage { rows, total: total as usize })
    }

    /// Builds one WHERE predicate for a structured operator. Unknown keys or
    /// values are ignored (fail open, like the frontend matcher).
    fn op_predicate(op: &CaseOp, params: &mut Vec<Sql>) -> Option<String> {
        let v = op.value.trim();
        let wrap = |e: String| if op.negate { format!("NOT ({e})") } else { e };
        let like_field = |col: &str, params: &mut Vec<Sql>| {
            params.push(Sql::Text(format!("%{}%", escape_like(&fold_digits(v)))));
            format!("{} LIKE ? ESCAPE '\\'", fold_col(col))
        };
        Some(match op.key.as_str() {
            "branch" => wrap(like_field("branch", params)),
            "place" => wrap(like_field("location", params)),
            "party" => wrap(like_field("parties", params)),
            "duty" => wrap(like_field("duty", params)),
            "status" => match norm_status(v)? {
                s => {
                    params.push(Sql::Text(s.into()));
                    wrap("c.status=?".into())
                }
            },
            "fee" => match norm_fee(v)? {
                s => {
                    params.push(Sql::Text(s.into()));
                    wrap("c.fee_status=?".into())
                }
            },
            "urgent" => match norm_bool(v)? {
                true => wrap("EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.urgent=1 AND n.done=0)".into()),
                false => wrap("NOT EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.urgent=1 AND n.done=0)".into()),
            },
            "overdue" => match norm_bool(v)? {
                true => {
                    params.push(Sql::Text(time::today_iso()));
                    wrap("EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0 AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on < ?)".into())
                }
                false => {
                    params.push(Sql::Text(time::today_iso()));
                    wrap("NOT EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0 AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on < ?)".into())
                }
            },
            "action" => match norm_bool(v)? {
                true => wrap("EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0)".into()),
                false => wrap("NOT EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0)".into()),
            },
            // متن: searches notice texts and action notes/results, not just case fields
            "text" => {
                params.push(Sql::Text(format!("%{}%", escape_like(&fold_digits(v)))));
                params.push(Sql::Text(format!("%{}%", escape_like(&fold_digits(v)))));
                params.push(Sql::Text(format!("%{}%", escape_like(&fold_digits(v)))));
                wrap(format!("(EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND {} LIKE ? ESCAPE '\\')
                   OR EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0 AND ({} LIKE ? ESCAPE '\\' OR {} LIKE ? ESCAPE '\\')))",
                    fold_col("COALESCE(n.text,'')"), fold_col("COALESCE(a.note,'')"), fold_col("COALESCE(a.result,'')")))
            }
            _ => return None,
        })
    }

    /// Counts for the slim filter pills, matching `case_rows_paged` predicates.
    pub fn case_stats(&self) -> Result<Value> {
        let today = time::today_iso();
        // A parameterless count (most pills) vs. one bound to `today` (overdue).
        let count = |sql: &str| -> i64 { self.conn.query_row(sql, [], |r| r.get(0)).unwrap_or(0) };
        let count_today = |sql: &str| -> i64 {
            self.conn.query_row(sql, [today.as_str()], |r| r.get(0)).unwrap_or(0)
        };
        let urgent = "EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.urgent=1 AND n.done=0)";
        Ok(serde_json::json!({
            "total": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0"),
            "open": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status='open'"),
            "urgent": count(&format!("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status='open' AND {urgent}")),
            "overdue": count_today("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status='open' AND EXISTS (SELECT 1 FROM notices n WHERE n.case_id=c.id AND n.deleted=0 AND n.done=0 AND n.due_on IS NOT NULL AND n.due_on<>'' AND n.due_on < ?)"),
            "noAction": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status='open' AND NOT EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0)"),
            "unpaid": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status='open' AND c.fee_status<>'paid'"),
            "done": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status<>'open'"),
            "visit": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND c.status='open' AND EXISTS (SELECT 1 FROM actions a WHERE a.case_id=c.id AND a.deleted=0 AND a.kind='visit')"),
            "supplementary": count("SELECT COUNT(*) FROM cases c WHERE c.deleted=0 AND ((c.branch_of IS NOT NULL AND c.branch_of<>'') OR (c.duties IS NOT NULL AND c.duties<>'' AND c.duties<>'[]'))"),
        }))
    }

    pub fn get_case(&self, id: &str) -> Result<Option<Row>> {
        Ok(self
            .query(
                "SELECT c.*, (SELECT COUNT(*) FROM cases k WHERE k.branch_of=c.id AND k.deleted=0) AS branch_count
                 FROM cases c WHERE c.id=? AND c.deleted=0",
                vec![Sql::Text(id.into())],
            )?
            .into_iter()
            .next())
    }

    pub fn children(&self, table: &str, case_id: &str) -> Result<Vec<Row>> {
        let order = match table {
            "notices" => "received_on DESC",
            "actions" => "done_on DESC",
            "attachments" => "created_at DESC",
            "payments" => "created_at DESC",
            "notes" => "created_at DESC",
            "todos" => "created_at DESC",
            _ => return Err(Error::Msg(format!("not a child table: {table}"))),
        };
        self.query(
            &format!("SELECT * FROM {table} WHERE case_id=? AND deleted=0 ORDER BY {order}"),
            vec![Sql::Text(case_id.into())],
        )
    }

    pub fn export_table(&self, table: &str) -> Result<Vec<Row>> {
        columns(table)?;
        self.query(&format!("SELECT * FROM {table}"), vec![])
    }

    /// Universal rows (`case_id IS NULL`) plus, when a case id is given, that
    /// case's rows. Used for notes and to-dos in both scopes.
    pub fn scoped(&self, table: &str, case_id: Option<&str>) -> Result<Vec<Row>> {
        if !["notes", "todos"].contains(&table) {
            return Err(Error::Msg(format!("not a scoped table: {table}")));
        }
        match case_id {
            Some(c) => self.query(
                &format!("SELECT * FROM {table} WHERE deleted=0 AND (case_id IS NULL OR case_id=?) ORDER BY created_at DESC"),
                vec![Sql::Text(c.into())],
            ),
            None => self.query(
                &format!("SELECT * FROM {table} WHERE deleted=0 AND case_id IS NULL ORDER BY created_at DESC"),
                vec![],
            ),
        }
    }

    /// Owning case id of a child row, if the table has a case_id column.
    pub fn owner_case(&self, table: &str, id: &str) -> Result<Option<String>> {
        if table == "cases" {
            return Ok(Some(id.into()));
        }
        if !["notices", "actions", "attachments", "payments", "notes", "todos"].contains(&table) {
            return Ok(None);
        }
        Ok(self
            .conn
            .query_row(
                &format!("SELECT case_id FROM {table} WHERE id=?"),
                [id],
                |r| r.get::<_, Option<String>>(0),
            )
            .optional()?
            .flatten())
    }

    /// One row by id (any whitelisted table), or `None`.
    pub fn get(&self, table: &str, id: &str) -> Result<Option<Row>> {
        columns(table)?;
        Ok(self
            .query(&format!("SELECT * FROM {table} WHERE id=?"), vec![Sql::Text(id.into())])?
            .into_iter()
            .next())
    }

    /// How many live (non-deleted) attachment rows reference a stored file name.
    pub fn attachment_live_refs(&self, stored_name: &str) -> Result<i64> {
        Ok(self.conn.query_row(
            "SELECT COUNT(*) FROM attachments WHERE stored_name=? AND deleted=0",
            [stored_name],
            |r| r.get(0),
        )?)
    }

    /// Owning case of a stored attachment name, if any live row references it.
    pub fn attachment_case(&self, stored_name: &str) -> Result<Option<String>> {
        Ok(self
            .query(
                "SELECT case_id FROM attachments WHERE stored_name=? AND deleted=0 LIMIT 1",
                vec![Sql::Text(stored_name.into())],
            )?
            .into_iter()
            .next()
            .and_then(|r| r.get("case_id").and_then(Value::as_str).map(|s| s.to_string())))
    }

    /// Makes one template the default for its kind (at most one default per kind),
    /// or clears the default flag when `is_default` is false.
    pub fn set_default_template(&self, id: &str, is_default: bool) -> Result<()> {
        let now = time::now_iso();
        let kind: String = self
            .conn
            .query_row("SELECT kind FROM templates WHERE id=? AND deleted=0", [id], |r| r.get(0))
            .optional()?
            .ok_or_else(|| Error::Msg("template not found".into()))?;
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            "UPDATE templates SET is_default=0, updated_at=? WHERE kind=? AND deleted=0",
            params![now, kind],
        )?;
        if is_default {
            tx.execute("UPDATE templates SET is_default=1, updated_at=? WHERE id=?", params![now, id])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Insert the row, or replace the existing one if the incoming `updated_at` is newer.
    /// Returns whether anything changed.
    pub fn upsert_from_backup(&self, table: &str, row: &Row) -> Result<bool> {
        let cols = columns(table)?;
        let id = row
            .get("id")
            .and_then(Value::as_str)
            .ok_or_else(|| Error::Msg("row without id".into()))?;
        let incoming = row.get("updated_at").and_then(Value::as_str).unwrap_or("");
        let existing: Option<String> = self
            .conn
            .query_row(&format!("SELECT updated_at FROM {table} WHERE id=?"), [id], |r| r.get(0))
            .optional()?;
        if let Some(e) = &existing {
            if incoming <= e.as_str() {
                return Ok(false);
            }
        }
        let mut names = Vec::new();
        let mut vals = Vec::new();
        for c in cols {
            if let Some(v) = row.get(*c) {
                names.push(*c);
                vals.push(to_sql(v)?);
            }
        }
        let ph = vec!["?"; names.len()].join(",");
        self.conn.execute(
            &format!("INSERT OR REPLACE INTO {table} ({}) VALUES ({ph})", names.join(",")),
            params_from_iter(vals),
        )?;
        Ok(true)
    }

    /// Due dates and counts of open notices in open cases (no case details), for reminders.
    pub fn reminder_snapshot(&self) -> Result<crate::reminders::ReminderSnapshot> {
        let rows = self.query(
            "SELECT n.due_on AS due, COUNT(*) AS n FROM notices n JOIN cases c ON c.id=n.case_id
             WHERE n.deleted=0 AND c.deleted=0 AND c.status='open' AND n.done=0
               AND n.due_on IS NOT NULL AND n.due_on<>'' GROUP BY n.due_on ORDER BY n.due_on",
            vec![],
        )?;
        let urgent = self.query(
            "SELECT COUNT(*) AS n FROM notices n JOIN cases c ON c.id=n.case_id
             WHERE n.deleted=0 AND c.deleted=0 AND c.status='open' AND n.done=0 AND n.urgent=1",
            vec![],
        )?;
        Ok(crate::reminders::ReminderSnapshot {
            urgent_open: urgent.first().and_then(|r| r["n"].as_i64()).unwrap_or(0),
            items: rows
                .iter()
                .filter_map(|r| Some((r["due"].as_str()?.to_string(), r["n"].as_i64()?)))
                .collect(),
        })
    }

    /// Every row (including soft-deleted ones) of every synced table.
    pub fn snapshot(&self) -> Result<Value> {
        let mut m = Map::new();
        for t in crate::SYNC_TABLES {
            m.insert(
                t.to_string(),
                Value::Array(self.export_table(t)?.into_iter().map(Value::Object).collect()),
            );
        }
        Ok(Value::Object(m))
    }

    /// Merges a snapshot (newest `updated_at` wins per row) atomically. Returns rows changed.
    pub fn merge_snapshot(&self, data: &Value) -> Result<usize> {
        let mut changed = 0;
        self.begin()?;
        let res: Result<()> = (|| {
            for t in crate::SYNC_TABLES {
                if let Some(rows) = data[t].as_array() {
                    for r in rows {
                        let row = r.as_object().ok_or_else(|| Error::Msg("bad row".into()))?;
                        if self.upsert_from_backup(t, row)? {
                            changed += 1;
                        }
                    }
                }
            }
            Ok(())
        })();
        match res {
            Ok(()) => self.commit()?,
            Err(e) => {
                self.rollback();
                return Err(e);
            }
        }
        Ok(changed)
    }

    pub fn begin(&self) -> Result<()> {
        Ok(self.conn.execute_batch("BEGIN")?)
    }
    pub fn commit(&self) -> Result<()> {
        Ok(self.conn.execute_batch("COMMIT")?)
    }
    pub fn rollback(&self) {
        let _ = self.conn.execute_batch("ROLLBACK");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn obj(v: Value) -> Row {
        v.as_object().unwrap().clone()
    }

    #[test]
    fn urgent_notice_counts_and_soft_delete() {
        let db = Db::open_in_memory().unwrap();
        let case = db
            .save("cases", &obj(json!({"archive_no":"1405-77","branch":"شعبه ۳","notified_on":"2026-10-01"})), None)
            .unwrap();
        db.save("notices", &obj(json!({"case_id":case,"kind":"expedite","received_on":"2026-10-03","urgent":1})), None)
            .unwrap();
        db.save("notices", &obj(json!({"case_id":case,"kind":"reminder","received_on":"2026-10-02"})), None)
            .unwrap();

        let rows = db.case_rows().unwrap();
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0]["notice_count"], 2);
        assert_eq!(rows[0]["urgent_open"], 1);
        assert_eq!(rows[0]["status"], "open");

        // marking the urgent notice done clears the urgent counter
        let n = db.children("notices", &case).unwrap();
        let urgent_id = n.iter().find(|r| r["urgent"] == 1).unwrap()["id"].as_str().unwrap().to_string();
        db.save("notices", &obj(json!({"done":1})), Some(&urgent_id)).unwrap();
        assert_eq!(db.case_rows().unwrap()[0]["urgent_open"], 0);

        db.remove_case(&case).unwrap();
        assert!(db.case_rows().unwrap().is_empty());
        assert!(db.children("notices", &case).unwrap().is_empty());
    }

    #[test]
    fn rejects_unknown_table_and_ignores_unknown_columns() {
        let db = Db::open_in_memory().unwrap();
        assert!(db.save("users; DROP TABLE cases", &Row::new(), None).is_err());
        let id = db
            .save("cases", &obj(json!({"archive_no":"1","branch":"b","notified_on":"2026-01-01","evil":"x"})), None)
            .unwrap();
        assert!(db.get_case(&id).unwrap().is_some());
    }

    fn tmp_dir(tag: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("notices-db-{tag}-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn encrypted_file_is_unreadable_without_key() {
        let dir = tmp_dir("enc");
        let path = dir.join("x.db");
        let key = [7u8; 32];
        {
            let db = Db::open_encrypted(&path, &key).unwrap();
            db.save("cases", &obj(json!({"archive_no":"SECRET-1","branch":"b","notified_on":"2026-01-01"})), None).unwrap();
        }
        let raw = std::fs::read(&path).unwrap();
        assert!(!raw.starts_with(b"SQLite format 3"));
        assert!(!raw.windows(8).any(|w| w == b"SECRET-1"));
        assert!(Db::open_encrypted(&path, &[8u8; 32]).is_err());
        let db = Db::open_encrypted(&path, &key).unwrap();
        assert_eq!(db.case_rows().unwrap().len(), 1);
    }

    #[test]
    fn plaintext_database_is_migrated() {
        let dir = tmp_dir("mig");
        let path = dir.join("old.db");
        {
            let plain = Db::init(Connection::open(&path).unwrap()).unwrap();
            plain.save("cases", &obj(json!({"archive_no":"OLD-9","branch":"b","notified_on":"2026-01-01"})), None).unwrap();
        }
        assert!(std::fs::read(&path).unwrap().starts_with(b"SQLite format 3"));
        let key = [3u8; 32];
        let db = Db::open_encrypted(&path, &key).unwrap();
        assert_eq!(db.case_rows().unwrap()[0]["archive_no"], "OLD-9");
        assert!(!std::fs::read(&path).unwrap().starts_with(b"SQLite format 3"));
    }

    #[test]
    fn overdue_and_due_soon_counters() {
        let db = Db::open_in_memory().unwrap();
        let case = db
            .save("cases", &obj(json!({"archive_no":"1","branch":"b","notified_on":"2026-01-01"})), None)
            .unwrap();
        let today = time::today_iso();
        let mk = |due: Option<String>, done: i64| {
            let mut v = obj(json!({"case_id":case,"kind":"reminder","received_on":"2026-01-02","done":done}));
            v.insert("due_on".into(), due.map(Value::from).unwrap_or(Value::Null));
            db.save("notices", &v, None).unwrap();
        };
        mk(Some(time::add_days_iso(&today, -2)), 0); // overdue
        mk(Some(time::add_days_iso(&today, -2)), 1); // overdue but done -> ignored
        mk(Some(time::add_days_iso(&today, 2)), 0); // due soon
        mk(Some(time::add_days_iso(&today, 30)), 0); // later
        mk(None, 0); // no deadline
        let r = &db.case_rows().unwrap()[0];
        assert_eq!(r["overdue_count"], 1);
        assert_eq!(r["due_soon"], 1);
    }

    #[test]
    fn old_database_gets_due_on_column() {
        let dir = tmp_dir("upg");
        let path = dir.join("old.db");
        {
            let c = Connection::open(&path).unwrap();
            // a database from before due_on (and its index) existed
            c.execute_batch(&SCHEMA
                .replace("  due_on      TEXT,                       -- optional deadline for acting on this notice\n", "")
                .replace("CREATE INDEX idx_notices_due ON notices(due_on);", ""))
                .unwrap();
        }
        let db = Db::open_encrypted(&path, &[5u8; 32]).unwrap(); // also migrates to SQLCipher
        let case = db.save("cases", &obj(json!({"archive_no":"1","branch":"b","notified_on":"2026-01-01"})), None).unwrap();
        db.save("notices", &obj(json!({"case_id":case,"kind":"expedite","received_on":"2026-01-02","due_on":"2026-02-01"})), None).unwrap();
        assert_eq!(db.children("notices", &case).unwrap()[0]["due_on"], "2026-02-01");
    }

    #[test]
    fn reminder_snapshot_counts_only_open_notices_in_open_cases() {
        let db = Db::open_in_memory().unwrap();
        let open = db.save("cases", &obj(json!({"archive_no":"1","branch":"b","notified_on":"2026-01-01"})), None).unwrap();
        let done = db.save("cases", &obj(json!({"archive_no":"2","branch":"b","notified_on":"2026-01-01","status":"done"})), None).unwrap();
        let mk = |case: &str, due: &str, done: i64, urgent: i64| {
            db.save("notices", &obj(json!({"case_id":case,"kind":"reminder","received_on":"2026-01-02","due_on":due,"done":done,"urgent":urgent})), None).unwrap();
        };
        mk(&open, "2026-10-05", 0, 1);
        mk(&open, "2026-10-05", 0, 0);
        mk(&open, "2026-10-09", 0, 0);
        mk(&open, "2026-10-05", 1, 0); // done -> ignored
        mk(&done, "2026-10-05", 0, 0); // closed case -> ignored
        let s = db.reminder_snapshot().unwrap();
        assert_eq!(s.items, vec![("2026-10-05".to_string(), 2), ("2026-10-09".to_string(), 1)]);
        assert_eq!(s.urgent_open, 1);
    }

    fn mk_case(db: &Db, archive: &str, branch: &str, extra: Value) -> String {
        let mut v = obj(json!({"archive_no":archive,"branch":branch,"notified_on":"2026-01-01"}));
        for (k, val) in extra.as_object().unwrap() {
            v.insert(k.clone(), val.clone());
        }
        db.save("cases", &v, None).unwrap()
    }

    #[test]
    fn pinned_cases_come_first_and_reorder_wins() {
        let db = Db::open_in_memory().unwrap();
        let a = mk_case(&db, "1", "x", json!({"notified_on": "2026-05-01"}));
        let b = mk_case(&db, "2", "x", json!({"notified_on": "2026-05-02"}));
        let c = mk_case(&db, "3", "x", json!({"notified_on": "2026-05-03"}));
        let ids = |r: Vec<Row>| -> Vec<String> {
            r.iter().map(|x| x["id"].as_str().unwrap().to_string()).collect()
        };
        // default order: newest notice first
        assert_eq!(ids(db.case_rows().unwrap()), vec![c.clone(), b.clone(), a.clone()]);
        db.set_case_pinned(&a, true).unwrap();
        db.set_case_pinned(&b, true).unwrap();
        // pinned first, in pin order (a then b)
        assert_eq!(ids(db.case_rows().unwrap()), vec![a.clone(), b.clone(), c.clone()]);
        db.reorder_pinned(&[b.clone(), a.clone()]).unwrap();
        assert_eq!(ids(db.case_rows().unwrap()), vec![b.clone(), a.clone(), c.clone()]);
        db.set_case_pinned(&b, false).unwrap();
        assert_eq!(ids(db.case_rows().unwrap()), vec![a.clone(), c.clone(), b.clone()]);
        // paged query sorts the same way
        let p = db.case_rows_paged(&paged("all", vec![], vec![], 1, 20)).unwrap();
        assert_eq!(ids(p.rows), vec![a, c, b]);
    }

    fn paged(filter: &str, text: Vec<&str>, ops: Vec<(&str, &str, bool)>, page: u32, size: u32) -> CaseQuery {
        CaseQuery {
            filter: filter.into(),
            text: text.into_iter().map(|s| s.into()).collect(),
            ops: ops
                .into_iter()
                .map(|(k, v, n)| CaseOp { key: k.into(), value: v.into(), negate: n })
                .collect(),
            page,
            page_size: size,
        }
    }

    #[test]
    fn paged_lists_filters_and_counts_total() {
        let db = Db::open_in_memory().unwrap();
        let a = mk_case(&db, "1", "تهران", json!({}));
        let b = mk_case(&db, "2", "کرج", json!({"status":"done"}));
        for i in 3..9 {
            mk_case(&db, &i.to_string(), "تهران", json!({}));
        }
        db.save("notices", &obj(json!({"case_id":a,"kind":"reminder","received_on":"2026-01-02","urgent":1})), None).unwrap();
        // 7 open cases, 1 done
        let p = db.case_rows_paged(&paged("open", vec![], vec![], 1, 20)).unwrap();
        assert_eq!(p.total, 7);
        assert_eq!(p.rows.len(), 7);
        let p = db.case_rows_paged(&paged("urgent", vec![], vec![], 1, 20)).unwrap();
        assert_eq!(p.total, 1);
        let p = db.case_rows_paged(&paged("done", vec![], vec![], 1, 20)).unwrap();
        assert_eq!(p.total, 1);
        assert_eq!(p.rows[0]["id"], json!(b));
        // page 2 of size 5 over the seven open cases
        let p = db.case_rows_paged(&paged("open", vec![], vec![], 2, 5)).unwrap();
        assert_eq!((p.total, p.rows.len()), (7, 2));
        // out-of-range page clamps to an empty page, total stays honest
        let p = db.case_rows_paged(&paged("open", vec![], vec![], 99, 20)).unwrap();
        assert_eq!((p.total, p.rows.len()), (7, 0));
    }

    #[test]
    fn paged_search_matches_text_ops_and_digits() {
        let db = Db::open_in_memory().unwrap();
        let a = mk_case(&db, "۱۴۰۵-۷۷", "شعبه ۳", json!({"parties":"احمدی"}));
        mk_case(&db, "1405-78", "شعبه ۴", json!({}));
        db.save("notices", &obj(json!({"case_id":a,"kind":"reminder","received_on":"2026-01-02","text":"جلسه دادگاه"})), None).unwrap();
        // latin digits match Persian digits both ways
        let p = db.case_rows_paged(&paged("all", vec!["1405-77"], vec![], 1, 20)).unwrap();
        assert_eq!(p.total, 1);
        let p = db.case_rows_paged(&paged("all", vec!["١٤٠٥-٧٧"], vec![], 1, 20)).unwrap();
        assert_eq!(p.total, 1);
        // field operator + negation
        let p = db.case_rows_paged(&paged("all", vec![], vec![("branch", "کرج", false)], 1, 20)).unwrap();
        assert_eq!(p.total, 0);
        let p = db.case_rows_paged(&paged("all", vec!["شعبه"], vec![("branch", "کرج", true)], 1, 20)).unwrap();
        assert_eq!(p.total, 2);
        // متن: searches inside notice texts
        let p = db.case_rows_paged(&paged("all", vec![], vec![("text", "دادگاه", false)], 1, 20)).unwrap();
        assert_eq!(p.total, 1);
        let p = db.case_rows_paged(&paged("all", vec![], vec![("status", "nope", false)], 1, 20)).unwrap();
        assert_eq!(p.total, 2); // unknown values fail open
    }

    #[test]
    fn payments_crud_and_sync_and_migration() {
        let db = Db::open_in_memory().unwrap();
        let case = mk_case(&db, "9", "b", json!({}));
        db.save("payments", &obj(json!({"case_id":case,"amount":"۵٬۰۰۰٬۰۰۰","paid_on":"2026-02-01"})), None).unwrap();
        db.save("payments", &obj(json!({"case_id":case,"amount":"100","paid_on":"2026-03-01"})), None).unwrap();
        assert_eq!(db.children("payments", &case).unwrap().len(), 2);
        assert_eq!(db.case_rows().unwrap()[0]["payment_count"], 2);
        // an old database without the new columns/tables upgrades cleanly
        let dir = tmp_dir("pay");
        let path = dir.join("old.db");
        {
            let c = Connection::open(&path).unwrap();
            c.execute_batch("CREATE TABLE cases (id TEXT PRIMARY KEY, archive_no TEXT, branch TEXT, notified_on TEXT, status TEXT DEFAULT 'open', created_at TEXT, updated_at TEXT, deleted INTEGER DEFAULT 0);
                CREATE TABLE notices (id TEXT PRIMARY KEY, case_id TEXT, kind TEXT, received_on TEXT, done INTEGER DEFAULT 0, created_at TEXT, updated_at TEXT, deleted INTEGER DEFAULT 0);
                CREATE TABLE actions (id TEXT PRIMARY KEY, case_id TEXT, kind TEXT, done_on TEXT, created_at TEXT, updated_at TEXT, deleted INTEGER DEFAULT 0);
                CREATE TABLE attachments (id TEXT PRIMARY KEY, case_id TEXT, notice_id TEXT, file_name TEXT, stored_name TEXT, created_at TEXT, updated_at TEXT, deleted INTEGER DEFAULT 0);").unwrap();
        }
        let up = Db::open_encrypted(&path, &[9u8; 32]).unwrap();
        let id = up.save("cases", &obj(json!({"archive_no":"1","branch":"b","notified_on":"2026-01-01","phone":"0912","expert_names":"[\"a\"]","branch_of":"x"})), None).unwrap();
        let got = up.get_case(&id).unwrap().unwrap();
        assert_eq!(got["phone"], "0912");
        up.save("payments", &obj(json!({"case_id":id,"amount":"1"})), None).unwrap();
        assert_eq!(up.children("payments", &id).unwrap().len(), 1);
    }

    #[test]
    fn stats_match_filter_totals() {
        let db = Db::open_in_memory().unwrap();
        // open case with an urgent notice
        let a = mk_case(&db, "1", "تهران", json!({}));
        db.save("notices", &obj(json!({"case_id":a,"kind":"reminder","received_on":"2026-01-02","urgent":1})), None).unwrap();
        // open case with an action and unpaid fee
        let b = mk_case(&db, "2", "کرج", json!({"fee_status":"unpaid"}));
        db.save("actions", &obj(json!({"case_id":b,"kind":"visit","done_on":"2026-01-03"})), None).unwrap();
        // a closed case
        let _c = mk_case(&db, "3", "قم", json!({"status":"done"}));
        // a supplementary (branched) case
        let _d = mk_case(&db, "4", "تهران", json!({"branch_of": a}));

        let s = db.case_stats().unwrap();
        for f in ["all", "open", "urgent", "overdue", "noAction", "unpaid", "done", "visit", "supplementary"] {
            let key = if f == "all" { "total" } else { f };
            let expect = db.case_rows_paged(&paged(f, vec![], vec![], 1, 100)).unwrap().total as u64;
            assert_eq!(s[key].as_u64().unwrap(), expect, "stats vs filter mismatch for {f}");
        }
    }
}
