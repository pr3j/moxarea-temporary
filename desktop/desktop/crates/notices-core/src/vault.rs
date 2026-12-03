//! The vault: a random 64-byte master key stored in `vault.json`.
//!
//! The master is protected by an *ordered chain* of login methods. Every method
//! must be satisfied, in order - a "gauntlet". Each method derives a key from its
//! secret (Argon2id) and seals the previous layer with it:
//!
//!   W0 = master
//!   Wi = seal(KEK_i, W_{i-1})          # i = 1..N, in the user's chosen order
//!   stored `chain` = W_N
//!
//! Unlocking derives every KEK from the entered secrets and peels the chain from
//! the outside in. One wrong secret anywhere makes the AEAD check fail, so the
//! whole attempt fails and the user starts over from the first method.
//!
//! A single-method vault (the classic case) is exactly a chain of length 1, so
//! old vaults load unchanged.
//!
//! master[0..32]  -> SQLCipher database key
//! master[32..64] -> attachment file key

use crate::crypto::{self, KdfParams, Key32};
use crate::{Error, Result};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

pub const MIN_PASSPHRASE_CHARS: usize = 8;
pub const MIN_PIN_DIGITS: usize = 4;
pub const MIN_PATTERN_DOTS: usize = 4;

pub struct Keys {
    pub db: Key32,
    pub files: Key32,
}

/// One method supplied by the UI, parsed from the JSON the frontend sends.
pub struct Spec {
    pub id: String,
    pub kind: String,
    pub label: String,
    pub question: String,
    pub secret: String,
}

impl Spec {
    pub fn from_value(v: &Value) -> Spec {
        Spec {
            id: v["id"].as_str().unwrap_or("").to_string(),
            kind: v["kind"].as_str().unwrap_or("password").to_string(),
            label: v["label"].as_str().unwrap_or("").to_string(),
            question: v["question"].as_str().unwrap_or("").to_string(),
            secret: v["secret"].as_str().unwrap_or("").to_string(),
        }
    }
}

struct Stored {
    id: String,
    kind: String,
    label: String,
    question: String,
    kp: KdfParams,
    salt: Vec<u8>,
}

fn file(dir: &Path) -> PathBuf {
    dir.join("vault.json")
}

pub fn exists(dir: &Path) -> bool {
    file(dir).is_file()
}

fn split(master: &[u8]) -> Keys {
    let mut db = [0u8; 32];
    let mut files = [0u8; 32];
    db.copy_from_slice(&master[..32]);
    files.copy_from_slice(&master[32..64]);
    Keys { db, files }
}

/// Joins the two data keys back into the 64-byte master.
pub fn join(keys: &Keys) -> Vec<u8> {
    let mut m = Vec::with_capacity(64);
    m.extend_from_slice(&keys.db);
    m.extend_from_slice(&keys.files);
    m
}

fn doc(dir: &Path) -> Result<Value> {
    Ok(serde_json::from_slice(&std::fs::read(file(dir))?)?)
}

fn write_doc(dir: &Path, doc: &Value) -> Result<()> {
    let tmp = dir.join("vault.json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(doc)?)?;
    std::fs::rename(&tmp, file(dir))?; // atomic replace
    Ok(())
}

/// Persian/Arabic text normalisation so a typed answer matches regardless of the
/// keyboard's letter/digit variants. Secrets of other kinds are used verbatim.
pub fn normalize_secret(kind: &str, s: &str) -> String {
    if kind != "question" {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        let c = match c {
            '\u{064A}' | '\u{0649}' => '\u{06CC}', // ي / ى -> ی
            '\u{0643}' => '\u{06A9}',              // ك -> ک
            '\u{200C}' | '\u{200E}' | '\u{200F}' => ' ', // ZWNJ / marks -> space
            _ => c,
        };
        let c = match c {
            '\u{06F0}'..='\u{06F9}' => char::from_u32(c as u32 - 0x06F0 + 0x30).unwrap_or(c),
            '\u{0660}'..='\u{0669}' => char::from_u32(c as u32 - 0x0660 + 0x30).unwrap_or(c),
            _ => c,
        };
        out.push(c);
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}

fn pattern_dots(secret: &str) -> usize {
    secret.split(',').filter(|s| !s.trim().is_empty()).count()
}

pub fn check_secret(kind: &str, secret: &str) -> Result<()> {
    match kind {
        "pin" => {
            if secret.chars().filter(char::is_ascii_digit).count() < MIN_PIN_DIGITS {
                return Err(Error::Msg("PIN_TOO_SHORT".into()));
            }
        }
        "pattern" => {
            if pattern_dots(secret) < MIN_PATTERN_DOTS {
                return Err(Error::Msg("PATTERN_TOO_SHORT".into()));
            }
        }
        "question" => {
            if normalize_secret(kind, secret).chars().count() < 2 {
                return Err(Error::Msg("ANSWER_TOO_SHORT".into()));
            }
        }
        _ => {
            if secret.chars().count() < MIN_PASSPHRASE_CHARS {
                return Err(Error::Msg("PASSPHRASE_TOO_SHORT".into()));
            }
        }
    }
    Ok(())
}

fn stored_from_doc(d: &Value) -> Result<Vec<Stored>> {
    let num = |v: &Value, k: &str| -> Result<u32> {
        v[k].as_u64().ok_or_else(|| Error::Msg("corrupt vault".into())).map(|n| n as u32)
    };
    let mut out = Vec::new();
    if let Some(arr) = d["methods"].as_array() {
        for m in arr {
            out.push(Stored {
                id: m["id"].as_str().unwrap_or("").to_string(),
                kind: m["kind"].as_str().unwrap_or("password").to_string(),
                label: m["label"].as_str().unwrap_or("").to_string(),
                question: m["question"].as_str().unwrap_or("").to_string(),
                kp: KdfParams { m_kib: num(m, "m")?, t: num(m, "t")?, p: num(m, "p")? },
                salt: crypto::unhex(m["salt"].as_str().unwrap_or(""))?,
            });
        }
    }
    if out.is_empty() {
        // v1 vault: a single passphrase held at the top level
        out.push(Stored {
            id: "primary".to_string(),
            kind: "password".to_string(),
            label: String::new(),
            question: String::new(),
            kp: KdfParams { m_kib: num(d, "m")?, t: num(d, "t")?, p: num(d, "p")? },
            salt: crypto::unhex(d["salt"].as_str().unwrap_or(""))?,
        });
    }
    Ok(out)
}

fn chain_bytes(d: &Value) -> Result<Vec<u8>> {
    let hex = d["chain"].as_str().or_else(|| d["wrapped"].as_str()).unwrap_or("");
    crypto::unhex(hex)
}

fn kek(st: &Stored, secret: &str) -> Result<Key32> {
    crypto::derive_key(&normalize_secret(&st.kind, secret), &st.salt, st.kp)
}

/// The list of methods, in order, with no secrets (safe to send to the UI).
pub fn methods(dir: &Path) -> Result<Vec<Value>> {
    Ok(stored_from_doc(&doc(dir)?)?
        .into_iter()
        .map(|s| {
            json!({ "id": s.id, "kind": s.kind, "label": s.label, "question": s.question })
        })
        .collect())
}

/// A plaintext reminder the user may set (shown by the "forgot" screen).
/// It is not a secret: never put a password in it.
pub fn hint(dir: &Path) -> String {
    doc(dir).ok().and_then(|d| d["hint"].as_str().map(str::to_string)).unwrap_or_default()
}

pub fn set_hint(dir: &Path, hint: &str) -> Result<()> {
    if !exists(dir) {
        return Err(Error::Msg("uninitialized".into()));
    }
    if hint.chars().count() > 140 {
        return Err(Error::Msg("HINT_TOO_LONG".into()));
    }
    let mut d = doc(dir)?;
    d["hint"] = Value::from(hint);
    write_doc(dir, &d)
}

/// Rewrites the whole chain from `master` using `specs` in order.
fn rewrap(dir: &Path, master: &[u8], specs: &[Spec], kp: KdfParams, keep_hint: &str) -> Result<()> {
    if specs.is_empty() {
        return Err(Error::Msg("NO_METHODS".into()));
    }
    let mut arr = Vec::with_capacity(specs.len());
    let mut cur = master.to_vec();
    for s in specs {
        check_secret(&s.kind, &s.secret)?;
        let salt = crypto::random::<16>()?;
        let k = crypto::derive_key(&normalize_secret(&s.kind, &s.secret), &salt, kp)?;
        cur = crypto::encrypt(&k, &cur)?;
        let id = if s.id.is_empty() { uuid::Uuid::new_v4().to_string() } else { s.id.clone() };
        arr.push(json!({
            "id": id, "kind": s.kind, "label": s.label, "question": s.question,
            "m": kp.m_kib, "t": kp.t, "p": kp.p, "salt": crypto::hex(&salt),
        }));
    }
    let chain = crypto::hex(&cur);
    let first_salt = arr[0]["salt"].clone();
    let d = json!({
        "v": 2, "kdf": "argon2id", "hint": keep_hint,
        "methods": arr,
        "chain": chain,
        // legacy mirror (first method + chain) so a single-method vault reads as v1
        "m": kp.m_kib, "t": kp.t, "p": kp.p,
        "salt": first_salt, "wrapped": chain,
    });
    write_doc(dir, &d)
}

/// Unlocks by walking the whole gauntlet: every secret, in order.
pub fn unlock_chain(dir: &Path, secrets: &[String]) -> Result<Keys> {
    let d = doc(dir)?;
    let stored = stored_from_doc(&d)?;
    if stored.len() != secrets.len() {
        return Err(Error::Msg("WRONG_PASSPHRASE".into()));
    }
    let mut cur = chain_bytes(&d)?;
    for i in (0..stored.len()).rev() {
        let k = kek(&stored[i], &secrets[i])?;
        cur = crypto::decrypt(&k, &cur).map_err(|_| Error::Msg("WRONG_PASSPHRASE".into()))?;
    }
    if cur.len() != 64 {
        return Err(Error::Msg("corrupt vault".into()));
    }
    Ok(split(&cur))
}

/// Creates a brand-new vault with the given ordered lineup.
pub fn create(dir: &Path, specs: &[Spec]) -> Result<Keys> {
    create_kp(dir, specs, KdfParams::STRONG)
}

pub fn create_kp(dir: &Path, specs: &[Spec], kp: KdfParams) -> Result<Keys> {
    if exists(dir) {
        return Err(Error::Msg("vault already exists".into()));
    }
    std::fs::create_dir_all(dir)?;
    let master = crypto::random::<64>()?;
    rewrap(dir, &master, specs, kp, "")?;
    Ok(split(&master))
}

/// Replaces the entire lineup. The caller must supply every current secret, in
/// order, so we can recover the master before re-sealing it.
pub fn update_lineup(dir: &Path, old_secrets: &[String], specs: &[Spec]) -> Result<()> {
    update_lineup_kp(dir, old_secrets, specs, KdfParams::STRONG)
}

pub fn update_lineup_kp(dir: &Path, old_secrets: &[String], specs: &[Spec], kp: KdfParams) -> Result<()> {
    let master = join(&unlock_chain(dir, old_secrets)?);
    let keep_hint = hint(dir);
    rewrap(dir, &master, specs, kp, &keep_hint)
}

// ----- single-method compatibility -------------------------------------------

fn spec_password(pass: &str) -> Spec {
    Spec { id: String::new(), kind: "password".into(), label: String::new(), question: String::new(), secret: pass.to_string() }
}

pub fn create_with(dir: &Path, pass: &str, kp: KdfParams) -> Result<Keys> {
    create_kp(dir, &[spec_password(pass)], kp)
}

pub fn unlock(dir: &Path, pass: &str) -> Result<Keys> {
    unlock_chain(dir, &[pass.to_string()])
}

pub fn change_passphrase(dir: &Path, old: &str, new: &str) -> Result<()> {
    update_lineup(dir, &[old.to_string()], &[spec_password(new)])
}

#[cfg(test)]
mod tests {
    use super::*;

    const FAST: KdfParams = KdfParams { m_kib: 8, t: 1, p: 1 };

    fn tmp() -> PathBuf {
        let d = std::env::temp_dir().join(format!("vault-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn spec(kind: &str, secret: &str) -> Spec {
        Spec::from_value(&json!({ "kind": kind, "secret": secret }))
    }

    fn with_question(kind: &str, secret: &str, q: &str) -> Spec {
        Spec::from_value(&json!({ "kind": kind, "secret": secret, "question": q }))
    }

    #[test]
    fn create_unlock_change_passphrase() {
        let d = tmp();
        assert!(!exists(&d));
        assert_eq!(create_with(&d, "short", FAST).err().unwrap().to_string(), "PASSPHRASE_TOO_SHORT");
        let k1 = create_with(&d, "first passphrase", FAST).unwrap();
        assert!(exists(&d));
        assert!(create_with(&d, "another one 123", FAST).is_err()); // never overwrite

        let k2 = unlock(&d, "first passphrase").unwrap();
        assert_eq!(k1.db, k2.db);
        assert_eq!(k1.files, k2.files);
        assert_ne!(k1.db, k1.files);
        assert_eq!(unlock(&d, "nope nope nope").err().unwrap().to_string(), "WRONG_PASSPHRASE");

        change_passphrase(&d, "first passphrase", "second passphrase").unwrap();
        assert!(unlock(&d, "first passphrase").is_err());
        let k3 = unlock(&d, "second passphrase").unwrap();
        assert_eq!(k1.db, k3.db); // data keys unchanged -> nothing to re-encrypt
        assert!(change_passphrase(&d, "wrong old one", "third passphrase").is_err());
    }

    #[test]
    fn chained_lineup_requires_every_method_in_order() {
        let d = tmp();
        let specs = [spec("password", "first passphrase"), spec("pin", "1357"), spec("pattern", "0,1,2,5,8")];
        let k1 = create_kp(&d, &specs, FAST).unwrap();

        let listed = methods(&d).unwrap();
        assert_eq!(listed.len(), 3);
        assert_eq!(listed[1]["kind"], "pin");
        assert!(listed.iter().all(|m| !m["id"].as_str().unwrap().is_empty()));

        let good = ["first passphrase".to_string(), "1357".to_string(), "0,1,2,5,8".to_string()];
        let k2 = unlock_chain(&d, &good).unwrap();
        assert_eq!(k1.db, k2.db);
        assert_eq!(k1.files, k2.files);

        // a single wrong method fails the whole attempt
        let bad = ["first passphrase".to_string(), "1358".to_string(), "0,1,2,5,8".to_string()];
        assert_eq!(unlock_chain(&d, &bad).err().unwrap().to_string(), "WRONG_PASSPHRASE");
        // out of order fails too
        let shuffled = ["1357".to_string(), "first passphrase".to_string(), "0,1,2,5,8".to_string()];
        assert!(unlock_chain(&d, &shuffled).is_err());
        // too few fails
        assert!(unlock_chain(&d, &good[..2]).is_err());
    }

    #[test]
    fn question_answers_are_normalised() {
        let d = tmp();
        // stored with an Arabic yeh and Persian digits; typed with a Persian yeh and Latin digits
        let specs = [spec("password", "first passphrase"), with_question("question", "مدرسه علي ۱۲", "نام اولین مدرسه؟")];
        let k1 = create_kp(&d, &specs, FAST).unwrap();
        let typed = ["first passphrase".to_string(), "مدرسه علی 12".to_string()];
        assert_eq!(unlock_chain(&d, &typed).unwrap().db, k1.db);
    }

    #[test]
    fn update_lineup_reorders_and_edits_with_current_secrets() {
        let d = tmp();
        let specs = [spec("password", "first passphrase"), spec("pin", "1357")];
        let k1 = create_kp(&d, &specs, FAST).unwrap();

        // swap the two, and change the password
        let old = ["first passphrase".to_string(), "1357".to_string()];
        let next = [spec("pin", "1357"), spec("password", "brand new phrase")];
        update_lineup_kp(&d, &old, &next, FAST).unwrap();

        let listed = methods(&d).unwrap();
        assert_eq!(listed[0]["kind"], "pin");
        assert_eq!(listed[1]["kind"], "password");
        let good = ["1357".to_string(), "brand new phrase".to_string()];
        assert_eq!(unlock_chain(&d, &good).unwrap().db, k1.db);
        // the old password no longer works
        assert!(unlock_chain(&d, &["1357".to_string(), "first passphrase".to_string()]).is_err());
        // and a wrong lineup is rejected outright
        assert_eq!(
            update_lineup_kp(&d, &["1357".to_string(), "nope".to_string()], &next, FAST).err().unwrap().to_string(),
            "WRONG_PASSPHRASE"
        );
    }

    #[test]
    fn rejects_weak_secrets_and_empty_lineup() {
        let d = tmp();
        assert_eq!(create_kp(&d, &[spec("pin", "12")], FAST).err().unwrap().to_string(), "PIN_TOO_SHORT");
        assert_eq!(create_kp(&d, &[spec("pattern", "0,1")], FAST).err().unwrap().to_string(), "PATTERN_TOO_SHORT");
        assert_eq!(create_kp(&d, &[], FAST).err().unwrap().to_string(), "NO_METHODS");
        assert_eq!(create_kp(&d, &[spec("question", " ")], FAST).err().unwrap().to_string(), "ANSWER_TOO_SHORT");
    }

    #[test]
    fn legacy_encrypted_attachments_get_decrypted() {
        let d = tmp();
        let key = [9u8; 32];
        let sealed = crate::crypto::seal_file(&key, b"hello").unwrap();
        std::fs::write(d.join("a.txt"), sealed).unwrap();
        // an encrypted case-folder file is converted too
        std::fs::create_dir_all(d.join("case1")).unwrap();
        std::fs::write(d.join("case1").join("b.txt"), crate::crypto::seal_file(&key, b"world").unwrap()).unwrap();
        assert_eq!(crate::storage::decrypt_legacy_files(&d, &key).unwrap(), 2);
        assert_eq!(crate::storage::decrypt_legacy_files(&d, &key).unwrap(), 0);
        assert_eq!(std::fs::read(d.join("a.txt")).unwrap(), b"hello");
        assert_eq!(std::fs::read(d.join("case1").join("b.txt")).unwrap(), b"world");
        assert_eq!(crate::storage::read_attachment_any(&d, None, "a.txt", &key).unwrap(), b"hello");
    }

    #[test]
    fn hint_roundtrip_survives_passphrase_change() {
        let d = tmp();
        assert_eq!(hint(&d), "");
        assert!(set_hint(&d, "x").is_err()); // no vault yet
        create_with(&d, "first passphrase", FAST).unwrap();
        assert_eq!(hint(&d), "");
        set_hint(&d, "اسم مدرسه‌ام").unwrap();
        assert_eq!(hint(&d), "اسم مدرسه‌ام");
        assert!(set_hint(&d, &"x".repeat(141)).is_err());
        change_passphrase(&d, "first passphrase", "second passphrase").unwrap();
        assert_eq!(hint(&d), "اسم مدرسه‌ام"); // preserved
        unlock(&d, "second passphrase").unwrap();
    }
}
