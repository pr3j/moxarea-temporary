//! Small crypto toolbox: Argon2id key derivation + ChaCha20-Poly1305 encryption.

use crate::{Error, Result};
use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::{
    aead::{Aead, KeyInit},
    ChaCha20Poly1305, Key, Nonce,
};

pub type Key32 = [u8; 32];

pub const FILE_MAGIC: &[u8; 4] = b"ENA1";
/// Per-case information files (`project.yaml`, `history.log`). A distinct magic
/// keeps `decrypt_legacy_files` from "opening" them as attachments.
pub const INFO_MAGIC: &[u8; 4] = b"ENI1";
pub const BACKUP_MAGIC: &[u8; 6] = b"ENBK1\0";

#[derive(Clone, Copy, Debug)]
pub struct KdfParams {
    pub m_kib: u32,
    pub t: u32,
    pub p: u32,
}

impl KdfParams {
    /// 64 MiB, 3 passes: strong but still ~1 s on a normal laptop.
    pub const STRONG: KdfParams = KdfParams { m_kib: 65_536, t: 3, p: 1 };
}

pub fn random<const N: usize>() -> Result<[u8; N]> {
    let mut b = [0u8; N];
    getrandom::getrandom(&mut b).map_err(|e| Error::Msg(format!("random: {e}")))?;
    Ok(b)
}

pub fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

pub fn unhex(s: &str) -> Result<Vec<u8>> {
    if s.len() % 2 != 0 {
        return Err(Error::Msg("bad hex".into()));
    }
    (0..s.len() / 2)
        .map(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).map_err(|_| Error::Msg("bad hex".into())))
        .collect()
}

pub fn derive_key(pass: &str, salt: &[u8], kp: KdfParams) -> Result<Key32> {
    let params = Params::new(kp.m_kib, kp.t, kp.p, Some(32)).map_err(|e| Error::Msg(e.to_string()))?;
    let mut out = [0u8; 32];
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(pass.as_bytes(), salt, &mut out)
        .map_err(|e| Error::Msg(e.to_string()))?;
    Ok(out)
}

/// Returns `nonce(12) || ciphertext+tag`.
pub fn encrypt(key: &Key32, plain: &[u8]) -> Result<Vec<u8>> {
    let nonce = random::<12>()?;
    let ct = ChaCha20Poly1305::new(Key::from_slice(key))
        .encrypt(Nonce::from_slice(&nonce), plain)
        .map_err(|_| Error::Msg("encryption failed".into()))?;
    let mut out = nonce.to_vec();
    out.extend(ct);
    Ok(out)
}

pub fn decrypt(key: &Key32, data: &[u8]) -> Result<Vec<u8>> {
    if data.len() < 12 + 16 {
        return Err(Error::Msg("DECRYPT_FAILED".into()));
    }
    let (nonce, ct) = data.split_at(12);
    ChaCha20Poly1305::new(Key::from_slice(key))
        .decrypt(Nonce::from_slice(nonce), ct)
        .map_err(|_| Error::Msg("DECRYPT_FAILED".into()))
}

/// Attachment file format: `ENA1 || nonce || ciphertext`.
pub fn seal_file(key: &Key32, plain: &[u8]) -> Result<Vec<u8>> {
    let mut out = FILE_MAGIC.to_vec();
    out.extend(encrypt(key, plain)?);
    Ok(out)
}

/// Decrypts an attachment; files without the magic are legacy plaintext and returned as-is.
pub fn open_file(key: &Key32, data: &[u8]) -> Result<Vec<u8>> {
    match data.strip_prefix(FILE_MAGIC.as_slice()) {
        Some(rest) => decrypt(key, rest),
        None => Ok(data.to_vec()),
    }
}

/// Info file format: `ENI1 || nonce || ciphertext`.
pub fn seal_info(key: &Key32, plain: &[u8]) -> Result<Vec<u8>> {
    let mut out = INFO_MAGIC.to_vec();
    out.extend(encrypt(key, plain)?);
    Ok(out)
}

/// Reads an info file; files without the magic are legacy plaintext and returned as-is.
pub fn open_info(key: &Key32, data: &[u8]) -> Result<Vec<u8>> {
    match data.strip_prefix(INFO_MAGIC.as_slice()) {
        Some(rest) => decrypt(key, rest),
        None => Ok(data.to_vec()),
    }
}

pub fn is_encrypted_info(data: &[u8]) -> bool {
    data.starts_with(INFO_MAGIC)
}

pub fn is_encrypted_backup(data: &[u8]) -> bool {
    data.starts_with(BACKUP_MAGIC)
}

/// Backup format: `ENBK1\0 || m(u32 LE) || t(u32) || p(u32) || salt(16) || nonce(12) || ciphertext`.
pub fn seal_backup(pass: &str, plain: &[u8], kp: KdfParams) -> Result<Vec<u8>> {
    let salt = random::<16>()?;
    let key = derive_key(pass, &salt, kp)?;
    let mut out = BACKUP_MAGIC.to_vec();
    for v in [kp.m_kib, kp.t, kp.p] {
        out.extend(v.to_le_bytes());
    }
    out.extend(salt);
    out.extend(encrypt(&key, plain)?);
    Ok(out)
}

pub fn open_backup(pass: &str, data: &[u8]) -> Result<Vec<u8>> {
    let body = data
        .strip_prefix(BACKUP_MAGIC.as_slice())
        .ok_or_else(|| Error::Msg("not an encrypted backup".into()))?;
    if body.len() < 12 + 16 + 12 + 16 {
        return Err(Error::Msg("DECRYPT_FAILED".into()));
    }
    let u = |i: usize| u32::from_le_bytes([body[i], body[i + 1], body[i + 2], body[i + 3]]);
    let kp = KdfParams { m_kib: u(0), t: u(4), p: u(8) };
    // refuse absurd parameters from a hostile file
    if kp.m_kib > 1 << 20 || kp.t > 10 || kp.p > 8 || kp.m_kib < 8 || kp.t == 0 || kp.p == 0 {
        return Err(Error::Msg("unsupported backup parameters".into()));
    }
    let key = derive_key(pass, &body[12..28], kp)?;
    decrypt(&key, &body[28..]).map_err(|_| Error::Msg("WRONG_PASSPHRASE".into()))
}
