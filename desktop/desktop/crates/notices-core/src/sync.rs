//! Local-network sync between the phone (client) and the desktop (server).
//! Wire format is documented in docs/SYNC.md. Every message is encrypted and
//! authenticated with a key derived from a pairing secret shown as a QR code.

use crate::crypto::{self, Key32};
use crate::{storage, Error, Result, Session};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::VecDeque;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream, UdpSocket};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

pub const MAX_SKEW_SECS: i64 = 300;
const MAX_BODY: u64 = 256 * 1024 * 1024;

/// UDP port the phone broadcasts to when its saved address no longer answers.
/// Replies carry the current HTTP port; the reply's source address is the
/// desktop's address on the network the phone is actually using.
pub const DISCOVERY_PORT: u16 = 47801;
const DISCOVERY_PROBE: &[u8] = b"MOXAREA-DISCOVER-1";

pub type Secret = [u8; 16];

fn derive(label: &str, secret: &Secret) -> Key32 {
    let mut h = Sha256::new();
    h.update(label.as_bytes());
    h.update(secret);
    h.finalize().into()
}

pub fn request_key(secret: &Secret) -> Key32 {
    derive("expert-notices/sync/v1/request", secret)
}

pub fn response_key(secret: &Secret) -> Key32 {
    derive("expert-notices/sync/v1/response", secret)
}

fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn new_rid() -> Result<String> {
    Ok(crypto::hex(&crypto::random::<16>()?))
}

/// The pairing secret lives in `sync_pairing.bin`, encrypted with the vault's file key.
pub fn load_or_create_secret(dir: &Path, key: &Key32) -> Result<Secret> {
    let path = dir.join("sync_pairing.bin");
    if let Ok(data) = std::fs::read(&path) {
        if let Ok(plain) = crypto::decrypt(key, &data) {
            if let Ok(s) = <Secret>::try_from(plain.as_slice()) {
                return Ok(s);
            }
        }
    }
    let s = crypto::random::<16>()?;
    std::fs::write(&path, crypto::encrypt(key, &s)?)?;
    Ok(s)
}

/// A fresh, never-persisted pairing secret. `sync_start` uses this so every
/// sync session shows a different QR code: old codes die when the server stops.
pub fn new_secret() -> Result<Secret> {
    crypto::random::<16>()
}

/// Forgets the current pairing; the next call to `load_or_create_secret` makes a new one.
pub fn reset_secret(dir: &Path) -> Result<()> {
    match std::fs::remove_file(dir.join("sync_pairing.bin")) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e.into()),
    }
}

/// Primary LAN address of this machine (no packets are sent).
pub fn local_ip() -> Option<String> {
    let s = UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("8.8.8.8:80").ok()?;
    Some(s.local_addr().ok()?.ip().to_string())
}

// ------------------------------------------------------------------ server side

type HttpError = (u16, String);

fn bad(code: u16, msg: &str) -> HttpError {
    (code, msg.to_string())
}

pub struct SyncService {
    session: Arc<Mutex<Option<Session>>>,
    att_dir: PathBuf,
    dir: PathBuf,
    secret: Secret,
    seen: Mutex<VecDeque<(i64, String)>>,
}

impl SyncService {
    pub fn new(session: Arc<Mutex<Option<Session>>>, att_dir: PathBuf, dir: PathBuf, secret: Secret) -> Self {
        Self { session, att_dir, dir, secret, seen: Mutex::new(VecDeque::new()) }
    }

    /// Checks timestamp and request id (replay protection); returns the request id.
    fn check_header(&self, h: &Value) -> std::result::Result<String, HttpError> {
        let ts = h["ts"].as_i64().ok_or_else(|| bad(400, "missing ts"))?;
        let rid = h["rid"].as_str().ok_or_else(|| bad(400, "missing rid"))?.to_string();
        let now = now_secs();
        if (now - ts).abs() > MAX_SKEW_SECS {
            return Err(bad(403, "clock skew too large"));
        }
        let mut seen = self.seen.lock().map_err(|_| bad(500, "lock"))?;
        while seen.front().map_or(false, |(t, _)| now - *t > 2 * MAX_SKEW_SECS) {
            seen.pop_front();
        }
        if seen.iter().any(|(_, r)| *r == rid) {
            return Err(bad(409, "replayed request"));
        }
        seen.push_back((now, rid.clone()));
        Ok(rid)
    }

    fn seal_json(&self, v: &Value) -> std::result::Result<Vec<u8>, HttpError> {
        crypto::encrypt(&response_key(&self.secret), &serde_json::to_vec(v).map_err(|_| bad(500, "json"))?)
            .map_err(|_| bad(500, "encrypt"))
    }

    pub fn handle(&self, path: &str, body: &[u8]) -> std::result::Result<Vec<u8>, HttpError> {
        let plain = crypto::decrypt(&request_key(&self.secret), body).map_err(|_| bad(401, "unauthorized"))?;
        match path {
            "/v1/sync" => {
                let req: Value = serde_json::from_slice(&plain).map_err(|_| bad(400, "bad json"))?;
                let rid = self.check_header(&req)?;
                // propagate license (best-effort; invalid content simply won't activate)
                if let Some(lic) = req.get("license").and_then(Value::as_str) {
                    let _ = std::fs::write(self.dir.join("license.json"), lic);
                }
                let guard = self.session.lock().map_err(|_| bad(500, "lock"))?;
                let s = guard.as_ref().ok_or_else(|| bad(423, "locked"))?;
                s.db.merge_snapshot(&req["snapshot"]).map_err(|e| bad(400, &e.to_string()))?;
                let snapshot = s.db.snapshot().map_err(|e| bad(500, &e.to_string()))?;
                let need = storage::missing_files(&s.db, &self.att_dir).map_err(|e| bad(500, &e.to_string()))?;
                let mut resp = json!({ "rid": rid, "snapshot": snapshot, "need": need });
                if let Ok(contents) = std::fs::read_to_string(self.dir.join("license.json")) {
                    resp["license"] = Value::String(contents);
                }
                self.seal_json(&resp)
            }
            "/v1/file/get" => {
                let req: Value = serde_json::from_slice(&plain).map_err(|_| bad(400, "bad json"))?;
                self.check_header(&req)?;
                let name = req["name"].as_str().ok_or_else(|| bad(400, "missing name"))?;
                let guard = self.session.lock().map_err(|_| bad(500, "lock"))?;
                let s = guard.as_ref().ok_or_else(|| bad(423, "locked"))?;
                let case_id = s.db.attachment_case(name).unwrap_or(None);
                let bytes = storage::read_attachment_any(&self.att_dir, case_id.as_deref(), name, &s.keys.files)
                    .map_err(|_| bad(404, "no such file"))?;
                crypto::encrypt(&response_key(&self.secret), &bytes).map_err(|_| bad(500, "encrypt"))
            }
            "/v1/file/put" => {
                if plain.len() < 4 {
                    return Err(bad(400, "short body"));
                }
                let hlen = u32::from_le_bytes([plain[0], plain[1], plain[2], plain[3]]) as usize;
                if plain.len() < 4 + hlen {
                    return Err(bad(400, "short body"));
                }
                let hdr: Value = serde_json::from_slice(&plain[4..4 + hlen]).map_err(|_| bad(400, "bad json"))?;
                let rid = self.check_header(&hdr)?;
                let bytes = &plain[4 + hlen..];
                let name = hdr["name"].as_str().ok_or_else(|| bad(400, "missing name"))?;
                // content-addressed: the name embeds the SHA-256 prefix of the bytes
                let digest: String = Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect();
                if !storage::is_safe_name(name) || !storage::name_matches_digest(name, &digest) {
                    return Err(bad(400, "hash mismatch"));
                }
                let guard = self.session.lock().map_err(|_| bad(500, "lock"))?;
                let s = guard.as_ref().ok_or_else(|| bad(423, "locked"))?;
                let case_id = s.db.attachment_case(name).unwrap_or(None);
                storage::write_attachment_any(&self.att_dir, case_id.as_deref(), name, &s.keys.files, bytes)
                    .map_err(|e| bad(500, &e.to_string()))?;
                self.seal_json(&json!({ "rid": rid, "ok": true }))
            }
            _ => Err(bad(404, "not found")),
        }
    }
}

pub struct SyncServer {
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
    discovery: Option<Discovery>,
    pub addr: SocketAddr,
}

/// Answers LAN discovery probes while a sync server runs. Optional: if the UDP
/// port is taken (another instance), sync still works with a scanned address.
pub struct Discovery {
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
    pub port: u16,
}

impl Discovery {
    pub fn start(http_port: u16, bind_port: u16) -> Result<Self> {
        let sock = UdpSocket::bind(("0.0.0.0", bind_port))
            .map_err(|e| Error::Msg(format!("cannot listen for discovery: {e}")))?;
        sock.set_read_timeout(Some(Duration::from_millis(200)))?;
        let port = sock.local_addr()?.port();
        let stop = Arc::new(AtomicBool::new(false));
        let flag = stop.clone();
        let thread = std::thread::spawn(move || {
            let reply = format!("MOXAREA {http_port}");
            let mut buf = [0u8; 128];
            while !flag.load(Ordering::Relaxed) {
                match sock.recv_from(&mut buf) {
                    Ok((n, from)) if &buf[..n] == DISCOVERY_PROBE => {
                        let _ = sock.send_to(reply.as_bytes(), from);
                    }
                    _ => {}
                }
            }
        });
        Ok(Self { stop, thread: Some(thread), port })
    }

    pub fn stop(mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

impl Drop for Discovery {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
    }
}

impl SyncServer {
    /// `bind` like "0.0.0.0:47800" (or "127.0.0.1:0" in tests).
    pub fn start(service: Arc<SyncService>, bind: &str) -> Result<Self> {
        let server = tiny_http::Server::http(bind).map_err(|e| Error::Msg(format!("cannot listen: {e}")))?;
        let addr = server
            .server_addr()
            .to_ip()
            .ok_or_else(|| Error::Msg("no ip address".into()))?;
        let discovery = Discovery::start(addr.port(), DISCOVERY_PORT).ok();
        let stop = Arc::new(AtomicBool::new(false));
        let flag = stop.clone();
        let thread = std::thread::spawn(move || {
            while !flag.load(Ordering::Relaxed) {
                let Ok(Some(mut req)) = server.recv_timeout(Duration::from_millis(200)) else { continue };
                let url = req.url().split('?').next().unwrap_or("").to_string();
                let mut body = Vec::new();
                let read = req.as_reader().take(MAX_BODY + 1).read_to_end(&mut body);
                let outcome = match read {
                    Ok(_) if (body.len() as u64) <= MAX_BODY => service.handle(&url, &body),
                    _ => Err(bad(413, "body too large")),
                };
                let _ = match outcome {
                    Ok(bytes) => req.respond(tiny_http::Response::from_data(bytes)),
                    Err((code, msg)) => req.respond(tiny_http::Response::from_string(msg).with_status_code(code)),
                };
            }
        });
        Ok(Self { stop, thread: Some(thread), discovery, addr })
    }

    pub fn stop(mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
        if let Some(d) = self.discovery.take() {
            d.stop();
        }
    }
}

impl Drop for SyncServer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
    }
}

// ------------------------------------------------------------------ reference client
// The phone app implements the same steps in Dart; this version is used by the tests.

pub struct Peer {
    pub addr: String, // "192.168.1.20:47800"
    pub secret: Secret,
}

#[derive(Debug, Default, PartialEq)]
pub struct SyncReport {
    pub changed: usize,
    pub uploaded: usize,
    pub downloaded: usize,
}

fn http_post(addr: &str, path: &str, body: &[u8]) -> Result<(u16, Vec<u8>)> {
    let mut s = TcpStream::connect(addr)?;
    s.set_read_timeout(Some(Duration::from_secs(60)))?;
    write!(
        s,
        "POST {path} HTTP/1.1\r\nHost: {addr}\r\nContent-Type: application/octet-stream\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    )?;
    s.write_all(body)?;
    let mut raw = Vec::new();
    s.read_to_end(&mut raw)?;
    let split = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .ok_or_else(|| Error::Msg("bad http response".into()))?;
    let head = String::from_utf8_lossy(&raw[..split]).to_string();
    let code: u16 = head
        .split_whitespace()
        .nth(1)
        .and_then(|c| c.parse().ok())
        .ok_or_else(|| Error::Msg("bad status line".into()))?;
    Ok((code, raw[split + 4..].to_vec()))
}

fn call(peer: &Peer, path: &str, plain: &[u8]) -> Result<Vec<u8>> {
    let (code, body) = http_post(&peer.addr, path, &crypto::encrypt(&request_key(&peer.secret), plain)?)?;
    if code != 200 {
        return Err(Error::Msg(format!("HTTP {code}: {}", String::from_utf8_lossy(&body))));
    }
    crypto::decrypt(&response_key(&peer.secret), &body)
}

fn header(extra: Value) -> Result<Value> {
    let mut h = json!({ "ts": now_secs(), "rid": new_rid()? });
    if let (Some(h), Some(e)) = (h.as_object_mut(), extra.as_object()) {
        h.extend(e.clone());
    }
    Ok(h)
}

/// One full round: exchange rows, upload files the desktop lacks, download files we lack.
pub fn sync_once(db: &crate::Db, att_dir: &Path, files_key: &Key32, peer: &Peer) -> Result<SyncReport> {
    let mut report = SyncReport::default();

    let req = header(json!({ "snapshot": db.snapshot()? }))?;
    let res: Value = serde_json::from_slice(&call(peer, "/v1/sync", &serde_json::to_vec(&req)?)?)?;
    if res["rid"] != req["rid"] {
        return Err(Error::Msg("response does not match request".into()));
    }
    report.changed = db.merge_snapshot(&res["snapshot"])?;

    for name in res["need"].as_array().into_iter().flatten().filter_map(Value::as_str) {
        if !storage::is_safe_name(name) {
            continue;
        }
        let case_id = db.attachment_case(name).unwrap_or(None);
        let Ok(bytes) = storage::read_attachment_any(att_dir, case_id.as_deref(), name, files_key) else {
            continue;
        };
        let hdr = serde_json::to_vec(&header(json!({ "name": name }))?)?;
        let mut plain = (hdr.len() as u32).to_le_bytes().to_vec();
        plain.extend(hdr);
        plain.extend(bytes);
        call(peer, "/v1/file/put", &plain)?;
        report.uploaded += 1;
    }

    for name in storage::missing_files(db, att_dir)? {
        let hdr = serde_json::to_vec(&header(json!({ "name": name }))?)?;
        let bytes = call(peer, "/v1/file/get", &hdr)?;
        let digest: String = Sha256::digest(&bytes).iter().map(|b| format!("{b:02x}")).collect();
        if !storage::name_matches_digest(&name, &digest) {
            return Err(Error::Msg("downloaded file failed integrity check".into()));
        }
        let case_id = db.attachment_case(&name).unwrap_or(None);
        storage::write_attachment_any(att_dir, case_id.as_deref(), &name, files_key, &bytes)?;
        report.downloaded += 1;
    }
    Ok(report)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn discovery_replies_with_the_http_port() {
        let d = Discovery::start(47800, 0).unwrap();
        let c = UdpSocket::bind("127.0.0.1:0").unwrap();
        c.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        c.send_to(DISCOVERY_PROBE, ("127.0.0.1", d.port)).unwrap();
        let mut buf = [0u8; 64];
        let (n, _) = c.recv_from(&mut buf).unwrap();
        assert_eq!(&buf[..n], b"MOXAREA 47800");
        d.stop();
    }

    #[test]
    fn discovery_ignores_other_packets() {
        let d = Discovery::start(47800, 0).unwrap();
        let c = UdpSocket::bind("127.0.0.1:0").unwrap();
        c.send_to(b"hello", ("127.0.0.1", d.port)).unwrap();
        c.set_read_timeout(Some(Duration::from_millis(400))).unwrap();
        let mut buf = [0u8; 64];
        assert!(c.recv_from(&mut buf).is_err());
        d.stop();
    }
}

