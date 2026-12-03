use crate::crypto::{self, Key32};
use crate::{db::Db, db::Row, Error, Result};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};

/// A stored name must be a plain file name (no separators, no `..`).
pub fn is_safe_name(s: &str) -> bool {
    !s.is_empty() && !s.contains('/') && !s.contains('\\') && !s.contains("..")
}

/// Directory that owns one case: attachments and the history log live here.
pub fn case_dir(att_dir: &Path, case_id: &str) -> Result<PathBuf> {
    if case_id.is_empty() || case_id.contains('/') || case_id.contains('\\') || case_id.contains("..") {
        return Err(Error::Msg("invalid case id".into()));
    }
    Ok(att_dir.join(case_id))
}

pub fn attachment_path(att_dir: &Path, stored_name: &str) -> Result<PathBuf> {
    if !is_safe_name(stored_name) {
        return Err(Error::Msg("invalid attachment name".into()));
    }
    Ok(att_dir.join(stored_name))
}

/// Attachment bytes: looks in the case folder first, then the legacy flat store.
pub fn find_attachment(att_dir: &Path, case_id: &str, stored_name: &str) -> Result<PathBuf> {
    if !is_safe_name(stored_name) {
        return Err(Error::Msg("invalid attachment name".into()));
    }
    let cased = case_dir(att_dir, case_id)?.join(stored_name);
    if cased.is_file() {
        return Ok(cased);
    }
    let flat = att_dir.join(stored_name);
    if flat.is_file() {
        return Ok(flat);
    }
    Err(Error::Msg("attachment file missing".into()))
}

/// Moves legacy flat attachments into their case folders (by the stored row).
/// Returns how many files were moved.
pub fn organize_case_dirs(db: &Db, att_dir: &Path) -> Result<usize> {
    let mut n = 0;
    for r in db.export_table("attachments")? {
        let (Some(case_id), Some(stored)) = (
            r.get("case_id").and_then(Value::as_str),
            r.get("stored_name").and_then(Value::as_str),
        ) else {
            continue;
        };
        if !is_safe_name(stored) {
            continue;
        }
        let flat = att_dir.join(stored);
        if !flat.is_file() {
            continue;
        }
        let dir = case_dir(att_dir, case_id)?;
        let dest = dir.join(stored);
        if dest.exists() {
            continue;
        }
        std::fs::create_dir_all(&dir)?;
        std::fs::rename(&flat, &dest)?;
        n += 1;
    }
    Ok(n)
}

/// Reads an information file (`project.yaml`, `history.log`). Files written by an
/// older build are plaintext and returned as-is; new files are sealed with `ENI1`.
pub fn read_info_text(path: &Path, key: &Key32) -> Result<String> {
    let raw = std::fs::read(path)?;
    Ok(String::from_utf8_lossy(&crypto::open_info(key, &raw)?).into_owned())
}

/// Atomically writes a sealed information file. Nothing readable about the case
/// is left on disk in the clear.
pub fn write_info_file(path: &Path, key: &Key32, text: &str) -> Result<()> {
    let sealed = crypto::seal_info(key, text.as_bytes())?;
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, sealed)?;
    std::fs::rename(tmp, path)?;
    Ok(())
}

/// Seals `project.yaml` / `history.log` files that an older build left in plaintext.
pub fn migrate_info_files(att_dir: &Path, key: &Key32) -> Result<usize> {
    let mut n = 0;
    if !att_dir.is_dir() {
        return Ok(0);
    }
    for entry in std::fs::read_dir(att_dir)? {
        let path = entry?.path();
        if !path.is_dir() {
            continue;
        }
        for name in ["project.yaml", "history.log"] {
            let p = path.join(name);
            if !p.is_file() {
                continue;
            }
            let raw = std::fs::read(&p)?;
            if crypto::is_encrypted_info(&raw) {
                continue;
            }
            write_info_file(&p, key, &String::from_utf8_lossy(&raw))?;
            n += 1;
        }
    }
    Ok(n)
}

/// Appends one JSON line to the case history notebook (`history.log`). The line
/// is English/technical by design; the UI localises it for display. The file is
/// sealed on disk because it mentions the case's parties and archive number.
pub fn append_history(att_dir: &Path, case_id: &str, key: &Key32, line: &str) -> Result<()> {
    let dir = case_dir(att_dir, case_id)?;
    std::fs::create_dir_all(&dir)?;
    let path = dir.join("history.log");
    let mut text = if path.is_file() { read_info_text(&path, key)? } else { String::new() };
    if !text.is_empty() && !text.ends_with('\n') {
        text.push('\n');
    }
    text.push_str(line);
    text.push('\n');
    write_info_file(&path, key, &text)
}

/// Writes attachment bytes into a case folder as an ordinary file the user can
/// open straight from the folder. No-op if the file is already present.
pub fn write_plain(att_dir: &Path, case_id: &str, stored_name: &str, plain: &[u8]) -> Result<()> {
    if !is_safe_name(stored_name) {
        return Err(Error::Msg("invalid attachment name".into()));
    }
    let dir = case_dir(att_dir, case_id)?;
    std::fs::create_dir_all(&dir)?;
    let dest = dir.join(stored_name);
    if !dest.exists() {
        std::fs::write(dest, plain)?;
    }
    Ok(())
}

/// A friendly, collision-free stored name: `<stem>-<hash8><ext>`, so files in a
/// case folder stay recognisable instead of being a bare hash.
fn readable_stored_name(original_name: &str, hash: &str, ext: &str) -> String {
    let stem = Path::new(original_name).file_stem().and_then(|s| s.to_str()).unwrap_or("file");
    let mut clean: String = stem
        .chars()
        .map(|c| if c.is_control() || "/\\:*?\"<>|".contains(c) { '_' } else { c })
        .collect();
    clean = clean.trim().trim_matches('.').to_string();
    let stem: String = clean.chars().take(70).collect();
    let stem = if stem.is_empty() { "file".to_string() } else { stem };
    format!("{stem}-{}{ext}", &hash[..hash.len().min(8)])
}

/// True when [stored_name] looks like `<stem>-<hash8><ext>` and its embedded
/// hash prefix matches the SHA-256 [digest] of the file's bytes. Used to verify
/// files received over sync, where only the stored name travels on the wire.
pub fn name_matches_digest(stored_name: &str, digest: &str) -> bool {
    if digest.len() < 8 {
        return false;
    }
    let needle = format!("-{}", &digest[..8]);
    let bytes = stored_name.as_bytes();
    let mut from = 0;
    while let Some(rel) = stored_name[from..].find(&needle) {
        let after = from + rel + needle.len();
        if after == bytes.len() || bytes[after] == b'.' {
            return true;
        }
        from = from + rel + 1;
    }
    false
}

/// Reads an attachment. Files are plaintext on disk; older `ENA1` encrypted
/// files are still decrypted transparently so old vaults keep working.
pub fn read_attachment(att_dir: &Path, case_id: &str, stored_name: &str, key: &Key32) -> Result<Vec<u8>> {
    crypto::open_file(key, &std::fs::read(find_attachment(att_dir, case_id, stored_name)?)?)
}

/// Reads by stored name, trying the owning case folder first and the legacy
/// flat store second. Used by sync, where only the name travels on the wire.
pub fn read_attachment_any(
    att_dir: &Path,
    case_id: Option<&str>,
    stored_name: &str,
    key: &Key32,
) -> Result<Vec<u8>> {
    if !is_safe_name(stored_name) {
        return Err(Error::Msg("invalid attachment name".into()));
    }
    if let Some(cid) = case_id {
        if let Ok(dir) = case_dir(att_dir, cid) {
            let f = dir.join(stored_name);
            if f.is_file() {
                return crypto::open_file(key, &std::fs::read(f)?);
            }
        }
    }
    crypto::open_file(key, &std::fs::read(attachment_path(att_dir, stored_name)?)?)
}

/// Writes by stored name into the owning case folder (or the flat store when
/// the case is unknown). No-op if the file is already present anywhere.
pub fn write_attachment_any(
    att_dir: &Path,
    case_id: Option<&str>,
    stored_name: &str,
    key: &Key32,
    plain: &[u8],
) -> Result<()> {
    if !is_safe_name(stored_name) {
        return Err(Error::Msg("invalid attachment name".into()));
    }
    if read_attachment_any(att_dir, case_id, stored_name, key).is_ok() {
        return Ok(()); // already have these exact bytes (content-addressed names)
    }
    match case_id {
        Some(cid) => write_plain(att_dir, cid, stored_name, plain),
        None => {
            std::fs::create_dir_all(att_dir)?;
            let dest = attachment_path(att_dir, stored_name)?;
            std::fs::write(dest, plain)?;
            Ok(())
        }
    }
}

/// Copies the file at `src` into the case folder as a normal openable file
/// (`<stem>-<sha256-prefix><ext>`) and records it.
pub fn add_attachment(
    db: &Db,
    att_dir: &Path,
    _key: &Key32,
    case_id: &str,
    src: &Path,
    original_name: &str,
    notice_id: Option<&str>,
    action_id: Option<&str>,
) -> Result<String> {
    let bytes = std::fs::read(src)?;
    let hash: String = Sha256::digest(&bytes).iter().map(|b| format!("{b:02x}")).collect();
    let ext = Path::new(original_name)
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| format!(".{e}"))
        .unwrap_or_default();
    let stored = readable_stored_name(original_name, &hash, &ext);
    write_plain(att_dir, case_id, &stored, &bytes)?;
    let mut row = Row::new();
    row.insert("case_id".into(), Value::from(case_id));
    row.insert("notice_id".into(), notice_id.map(Value::from).unwrap_or(Value::Null));
    row.insert("action_id".into(), action_id.map(Value::from).unwrap_or(Value::Null));
    row.insert("file_name".into(), Value::from(original_name));
    row.insert("stored_name".into(), Value::from(stored));
    db.save("attachments", &row, None)
}

/// Decrypts any attachment still stored in the old encrypted (`ENA1`) format,
/// in place, so every file on disk is an ordinary, openable file. Looks at the
/// legacy flat store and inside every case folder. Returns how many were converted.
pub fn decrypt_legacy_files(att_dir: &Path, key: &Key32) -> Result<usize> {
    let mut n = 0;
    if !att_dir.is_dir() {
        return Ok(0);
    }
    for entry in std::fs::read_dir(att_dir)? {
        let path = entry?.path();
        if path.is_file() {
            n += decrypt_file_in_place(&path, key)? as usize;
        } else if path.is_dir() {
            for e in std::fs::read_dir(&path)? {
                let p = e?.path();
                if p.is_file() {
                    n += decrypt_file_in_place(&p, key)? as usize;
                }
            }
        }
    }
    Ok(n)
}

/// Rewrites one `ENA1` file with its plaintext content. Anything without the
/// magic (`project.yaml`, `history.log`, ordinary files) is left untouched.
fn decrypt_file_in_place(path: &Path, key: &Key32) -> Result<bool> {
    let data = std::fs::read(path)?;
    if !data.starts_with(crypto::FILE_MAGIC) {
        return Ok(false);
    }
    let plain = crypto::open_file(key, &data)?;
    std::fs::write(path, plain)?;
    Ok(true)
}

/// Stored names referenced by live attachment rows whose file is not present locally
/// (neither in the case folder nor the legacy flat store).
pub fn missing_files(db: &Db, att_dir: &Path) -> Result<Vec<String>> {
    let mut seen = std::collections::HashSet::new();
    let mut out = Vec::new();
    for r in db.export_table("attachments")? {
        if r.get("deleted").and_then(Value::as_i64) == Some(1) {
            continue;
        }
        let (Some(name), Some(case_id)) = (
            r.get("stored_name").and_then(Value::as_str),
            r.get("case_id").and_then(Value::as_str),
        ) else {
            continue;
        };
        let present = is_safe_name(name)
            && (case_dir(att_dir, case_id).map(|d| d.join(name).is_file()).unwrap_or(false)
                || att_dir.join(name).is_file());
        if !present && seen.insert(name.to_string()) {
            out.push(name.to_string());
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stored_name_embeds_and_matches_the_digest_prefix() {
        let digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        assert!(name_matches_digest("notice-01234567.jpg", digest));
        assert!(name_matches_digest("a-b-notice-01234567.pdf", digest));
        assert!(name_matches_digest("scan-01234567", digest));
        // wrong prefix, or the digits not right before the extension
        assert!(!name_matches_digest("notice-89abcdef.jpg", digest));
        assert!(!name_matches_digest("notice-01234567x.jpg", digest));
        assert!(!name_matches_digest("01234567-notice.jpg", digest));
        assert!(!name_matches_digest("notice.jpg", digest));
    }

    #[test]
    fn readable_names_are_safe_and_keep_the_extension() {
        let digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        assert_eq!(readable_stored_name("scan.jpg", digest, ".jpg"), "scan-01234567.jpg");
        assert_eq!(readable_stored_name("a/b:c?.pdf", digest, ".pdf"), "b_c_-01234567.pdf");
        assert_eq!(readable_stored_name("....", digest, ""), "file-01234567");
    }
}
