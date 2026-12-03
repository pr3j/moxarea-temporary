//! Backup ZIP: `data.json` + `manifest.yaml` + one `projects/<folder>/project.yaml`
//! per live case + `files/<stored_name>`. Same format as the Flutter app, so a backup
//! made on either side can be imported on the other. Every project folder also carries a
//! plaintext `project.yaml` on disk, kept in sync with the database.

use crate::crypto::Key32;
use crate::{db::Db, storage, time, Error, Result};
use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::io::{Cursor, Read, Write};
use std::path::Path;
use zip::{write::FileOptions, ZipArchive, ZipWriter};

/// The per-project document written into each case folder on disk.
const PROJECT_YAML: &str = "project.yaml";

/// One document per live case: the case row plus its live child rows. Returns
/// `(case_id, zip_path, yaml)` - the case id lets the same document be written
/// into the case's own folder; the zip path is `projects/<folder>/project.yaml`.
fn all_project_docs(data: &Value) -> Vec<(String, String, String)> {
    const CHILD: [&str; 6] = ["notices", "actions", "payments", "notes", "todos", "attachments"];
    let mut docs = Vec::new();
    let mut used = HashSet::new();
    for case in data["cases"].as_array().into_iter().flatten() {
        if case["deleted"].as_i64().unwrap_or(0) != 0 {
            continue;
        }
        let id = case["id"].as_str().unwrap_or("").to_string();
        let archive_no = case["archive_no"].as_str().unwrap_or("");
        let mut folder = crate::yaml::slug(archive_no, &id);
        if !used.insert(folder.clone()) {
            folder = format!("{folder}-{}", &id.chars().take(8).collect::<String>());
            used.insert(folder.clone());
        }
        let mut doc = Map::new();
        doc.insert("project".into(), case.clone());
        for t in CHILD {
            let rows: Vec<Value> = data[t]
                .as_array()
                .into_iter()
                .flatten()
                .filter(|r| r["case_id"].as_str() == Some(id.as_str()) && r["deleted"].as_i64().unwrap_or(0) == 0)
                .cloned()
                .collect();
            doc.insert(t.into(), Value::Array(rows));
        }
        docs.push((id, format!("projects/{folder}/project.yaml"), crate::yaml::to_yaml(&Value::Object(doc))));
    }
    docs
}

/// Human-readable per-project documents for the backup ZIP (`projects/<folder>/project.yaml`).
fn project_docs(data: &Value) -> Vec<(String, String)> {
    all_project_docs(data).into_iter().map(|(_, path, yaml)| (path, yaml)).collect()
}

/// Writes a sealed `project.yaml` into every live case's own folder on disk
/// (created if missing), so each project folder carries its own copy of the data.
/// The copy is encrypted with the vault's file key - opening Explorer reveals
/// nothing about the case.
pub fn write_case_yaml_files(db: &Db, att_dir: &Path, key: &Key32) -> Result<usize> {
    let data = db.snapshot()?;
    let mut n = 0;
    for (case_id, _path, yaml) in all_project_docs(&data) {
        let dir = storage::case_dir(att_dir, &case_id)?;
        std::fs::create_dir_all(&dir)?;
        storage::write_info_file(&dir.join(PROJECT_YAML), key, &yaml)?;
        n += 1;
    }
    Ok(n)
}

/// Refreshes the `project.yaml` of a single case (called after an edit or a child delete).
pub fn write_case_yaml_file(db: &Db, att_dir: &Path, key: &Key32, case_id: &str) -> Result<()> {
    let data = db.snapshot()?;
    if let Some((_, _path, yaml)) = all_project_docs(&data).into_iter().find(|(id, _, _)| id == case_id) {
        let dir = storage::case_dir(att_dir, case_id)?;
        std::fs::create_dir_all(&dir)?;
        storage::write_info_file(&dir.join(PROJECT_YAML), key, &yaml)?;
    }
    Ok(())
}

fn build_manifest(data: &Value) -> String {
    let count = |t: &str| data[t].as_array().map(|a| a.len()).unwrap_or(0);
    let live_cases = data["cases"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|c| c["deleted"].as_i64().unwrap_or(0) == 0)
        .count();
    let manifest = json!({
        "format": "expert-notices-backup",
        "version": 1,
        "exported_at": data["exported_at"].clone(),
        "projects": live_cases,
        "counts": {
            "cases": count("cases"), "notices": count("notices"), "actions": count("actions"),
            "attachments": count("attachments"), "payments": count("payments"),
            "notes": count("notes"), "todos": count("todos"), "templates": count("templates"),
        },
    });
    crate::yaml::to_yaml(&manifest)
}

/// Builds the (plaintext) backup ZIP in memory. Attachments travel in plaintext so the
/// backup is portable between vaults; encrypt the result with `crypto::seal_backup`.
pub fn export_backup_bytes(db: &Db, att_dir: &Path, key: &Key32) -> Result<Vec<u8>> {
    let mut data = db.snapshot()?;
    data["format"] = json!("expert-notices-backup");
    data["version"] = json!(1);
    data["exported_at"] = json!(time::now_iso());

    let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
    let opts = FileOptions::default();
    zip.start_file("data.json", opts)?;
    zip.write_all(&serde_json::to_vec(&data)?)?;
    zip.start_file("manifest.yaml", opts)?;
    zip.write_all(build_manifest(&data).as_bytes())?;
    for (path, yaml) in project_docs(&data) {
        zip.start_file(path, opts)?;
        zip.write_all(yaml.as_bytes())?;
    }

    let mut seen = HashSet::new();
    for a in data["attachments"].as_array().into_iter().flatten() {
        let Some(name) = a["stored_name"].as_str() else { continue };
        if !seen.insert(name.to_string()) || !storage::is_safe_name(name) {
            continue;
        }
        let case_id = a["case_id"].as_str();
        let bytes = match case_id {
            Some(cid) => storage::read_attachment(&att_dir, cid, name, key).ok(),
            None => None,
        }
        .or_else(|| storage::read_attachment_any(&att_dir, None, name, key).ok());
        if let Some(plain) = bytes {
            zip.start_file(format!("files/{name}"), opts)?;
            zip.write_all(&plain)?;
        }
    }
    Ok(zip.finish()?.into_inner())
}

/// Merges a backup into the database (newest `updated_at` wins). Returns rows changed.
pub fn import_backup_bytes(db: &Db, att_dir: &Path, key: &Key32, zip_bytes: &[u8]) -> Result<usize> {
    let mut archive = ZipArchive::new(Cursor::new(zip_bytes))?;
    let mut json_text = String::new();
    archive
        .by_name("data.json")
        .map_err(|_| Error::Msg("data.json not found in backup".into()))?
        .read_to_string(&mut json_text)?;
    let data: Value = serde_json::from_str(&json_text)?;
    if data["format"] != "expert-notices-backup" {
        return Err(Error::Msg("not a Moxarea backup".into()));
    }
    let changed = db.merge_snapshot(&data)?;

    for i in 0..archive.len() {
        let mut f = archive.by_index(i)?;
        if !f.is_file() {
            continue;
        }
        let name = f.name().to_string();
        if let Some(base) = name.strip_prefix("files/") {
            // the owning case row just merged above; fall back to the flat store
            if storage::is_safe_name(base) {
                let mut buf = Vec::new();
                f.read_to_end(&mut buf)?;
                let case_id = db.attachment_case(base).unwrap_or(None);
                storage::write_attachment_any(&att_dir, case_id.as_deref(), base, key, &buf)?;
            }
        }
    }
    Ok(changed)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::{self, KdfParams};
    use serde_json::json;

    const KEY_A: Key32 = [1u8; 32];
    const KEY_B: Key32 = [2u8; 32]; // a different vault
    const FAST: KdfParams = KdfParams { m_kib: 8, t: 1, p: 1 };

    fn tmp(name: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("notices-test-{}-{name}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn roundtrip_across_different_vaults_with_plain_files() {
        let a_dir = tmp("a");
        let b_dir = tmp("b");
        let a = Db::open_in_memory().unwrap();
        let case = a
            .save("cases", json!({"archive_no":"9","branch":"B","notified_on":"2026-10-01"}).as_object().unwrap(), None)
            .unwrap();
        let src = a_dir.join("notice.jpg");
        std::fs::write(&src, b"fake image bytes").unwrap();
        storage::add_attachment(&a, &a_dir.join("att"), &KEY_A, &case, &src, "notice.jpg", None, None).unwrap();

        // stored file is an ordinary openable file, with a readable name, in the case folder
        let stored = a.children("attachments", &case).unwrap()[0]["stored_name"].as_str().unwrap().to_string();
        assert!(stored.starts_with("notice-") && stored.ends_with(".jpg"), "{stored}");
        let on_disk = std::fs::read(a_dir.join("att").join(&case).join(&stored)).unwrap();
        assert!(!on_disk.starts_with(crypto::FILE_MAGIC));
        assert_eq!(on_disk, b"fake image bytes");

        let zip = export_backup_bytes(&a, &a_dir.join("att"), &KEY_A).unwrap();

        // import into a vault with a DIFFERENT key
        let b = Db::open_in_memory().unwrap();
        assert_eq!(import_backup_bytes(&b, &b_dir.join("att"), &KEY_B, &zip).unwrap(), 2);
        assert_eq!(b.case_rows().unwrap().len(), 1);
        assert_eq!(storage::read_attachment(&b_dir.join("att"), &case, &stored, &KEY_B).unwrap(), b"fake image bytes");

        // idempotent, and newest edit wins
        assert_eq!(import_backup_bytes(&b, &b_dir.join("att"), &KEY_B, &zip).unwrap(), 0);
        std::thread::sleep(std::time::Duration::from_millis(5));
        a.save("cases", json!({"branch":"B2"}).as_object().unwrap(), Some(&case)).unwrap();
        let zip2 = export_backup_bytes(&a, &a_dir.join("att"), &KEY_A).unwrap();
        assert_eq!(import_backup_bytes(&b, &b_dir.join("att"), &KEY_B, &zip2).unwrap(), 1);
        assert_eq!(b.get_case(&case).unwrap().unwrap()["branch"], "B2");
    }

    #[test]
    fn encrypted_backup_wrong_passphrase_and_tamper() {
        let d = tmp("e");
        let db = Db::open_in_memory().unwrap();
        db.save("cases", json!({"archive_no":"5","branch":"B","notified_on":"2026-10-01"}).as_object().unwrap(), None).unwrap();
        let zip = export_backup_bytes(&db, &d.join("att"), &KEY_A).unwrap();

        let sealed = crypto::seal_backup("correct horse battery", &zip, FAST).unwrap();
        assert!(crypto::is_encrypted_backup(&sealed));
        assert!(!sealed.windows(5).any(|w| w == b"cases"));
        assert_eq!(crypto::open_backup("correct horse battery", &sealed).unwrap(), zip);
        assert_eq!(crypto::open_backup("wrong", &sealed).unwrap_err().to_string(), "WRONG_PASSPHRASE");

        let mut bad = sealed.clone();
        let last = bad.len() - 1;
        bad[last] ^= 1;
        assert!(crypto::open_backup("correct horse battery", &bad).is_err());
    }

    #[test]
    fn backup_zip_has_yaml_projects_even_when_empty_and_never_duplicates() {
        let d = tmp("y");
        let db = Db::open_in_memory().unwrap();
        // an empty project (no notices/actions/...) and a full one
        db.save("cases", json!({"archive_no":"1405-1","branch":"تهران","notified_on":"2026-10-01"}).as_object().unwrap(), None).unwrap();
        let full = db.save("cases", json!({"archive_no":"1405-2","branch":"قم","notified_on":"2026-10-02"}).as_object().unwrap(), None).unwrap();
        db.save("notices", json!({"case_id":full,"kind":"expedite","received_on":"2026-10-03","urgent":1}).as_object().unwrap(), None).unwrap();
        let src = d.join("scan.pdf");
        std::fs::write(&src, b"pdf-bytes").unwrap();
        storage::add_attachment(&db, &d.join("att"), &KEY_A, &full, &src, "scan.pdf", None, None).unwrap();

        let zip = export_backup_bytes(&db, &d.join("att"), &KEY_A).unwrap();

        let mut archive = ZipArchive::new(Cursor::new(zip.clone())).unwrap();
        let names: Vec<String> = (0..archive.len()).map(|i| archive.by_index(i).unwrap().name().to_string()).collect();
        assert!(names.iter().any(|n| n == "manifest.yaml"), "{names:?}");
        assert!(names.iter().any(|n| n.starts_with("projects/1405-1/")), "{names:?}");
        assert!(names.iter().any(|n| n == "projects/1405-2/project.yaml"), "{names:?}");
        // attachments live once, not duplicated into project folders
        assert_eq!(names.iter().filter(|n| n.starts_with("files/")).count(), 1, "{names:?}");

        // the empty project still documents its own (empty) sections
        let mut s = String::new();
        archive.by_name("projects/1405-1/project.yaml").unwrap().read_to_string(&mut s).unwrap();
        assert!(s.contains("project:"), "{s}");
        assert!(s.contains("notices: []") && s.contains("attachments: []"), "{s}");

        // importing twice changes nothing the second time (no duplication)
        let b = Db::open_in_memory().unwrap();
        assert!(import_backup_bytes(&b, &d.join("b-att"), &KEY_A, &zip).unwrap() > 0);
        assert_eq!(import_backup_bytes(&b, &d.join("b-att"), &KEY_A, &zip).unwrap(), 0);
        assert_eq!(b.case_rows().unwrap().len(), 2);
    }

    #[test]
    fn writes_project_yaml_into_each_case_folder() {
        let d = tmp("folders");
        let db = Db::open_in_memory().unwrap();
        let a = db.save("cases", json!({"archive_no":"1405-9","branch":"تهران","notified_on":"2026-10-01"}).as_object().unwrap(), None).unwrap();
        let b = db.save("cases", json!({"archive_no":"1405-10","branch":"قم","notified_on":"2026-10-02"}).as_object().unwrap(), None).unwrap();
        db.save("notices", json!({"case_id":a,"kind":"expedite","received_on":"2026-10-03"}).as_object().unwrap(), None).unwrap();

        assert_eq!(write_case_yaml_files(&db, &d, &KEY_A).unwrap(), 2);
        // the file on disk is sealed, but reads back as normal YAML with the vault key
        let raw = std::fs::read(d.join(&a).join(PROJECT_YAML)).unwrap();
        assert!(crypto::is_encrypted_info(&raw));
        assert!(!raw.windows(7).any(|w| w == b"project"));
        let ya = storage::read_info_text(&d.join(&a).join(PROJECT_YAML), &KEY_A).unwrap();
        assert!(ya.contains("project:") && ya.contains("notices:"), "{ya}");
        let yb = storage::read_info_text(&d.join(&b).join(PROJECT_YAML), &KEY_A).unwrap();
        assert!(yb.contains("notices: []"), "{yb}");

        // a single refresh keeps the (only) one up to date
        write_case_yaml_file(&db, &d, &KEY_A, &a).unwrap();
        assert!(storage::read_info_text(&d.join(&a).join(PROJECT_YAML), &KEY_A).unwrap().contains("project:"));
    }

    #[test]
    fn rejects_foreign_zip() {
        let d = tmp("c");
        let mut z = ZipWriter::new(Cursor::new(Vec::new()));
        z.start_file("data.json", FileOptions::default()).unwrap();
        z.write_all(br#"{"format":"other"}"#).unwrap();
        let bytes = z.finish().unwrap().into_inner();
        let db = Db::open_in_memory().unwrap();
        assert!(import_backup_bytes(&db, &d.join("att"), &KEY_A, &bytes).is_err());
    }
}
