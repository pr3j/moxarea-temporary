use notices_core::crypto::{self, Key32};
use notices_core::sync::{self, Peer, SyncReport, SyncServer, SyncService};
use notices_core::vault::Keys;
use notices_core::{storage, Db, Session};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

const DESKTOP_FILES: Key32 = [11u8; 32];
const PHONE_FILES: Key32 = [22u8; 32];
const SECRET: sync::Secret = [7u8; 16];

fn tmp(tag: &str) -> PathBuf {
    let d = std::env::temp_dir().join(format!("sync-e2e-{tag}-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&d).unwrap();
    d
}

fn obj(v: Value) -> notices_core::Row {
    v.as_object().unwrap().clone()
}

struct Rig {
    desktop: Arc<Mutex<Option<Session>>>,
    desktop_att: PathBuf,
    server: SyncServer,
    peer: Peer,
}

fn rig() -> Rig {
    let desktop = Arc::new(Mutex::new(Some(Session {
        db: Db::open_in_memory().unwrap(),
        keys: Keys { db: [0u8; 32], files: DESKTOP_FILES },
    })));
    let desktop_att = tmp("desk-att");
    let svc = Arc::new(SyncService::new(desktop.clone(), desktop_att.clone(), SECRET));
    let server = SyncServer::start(svc, "127.0.0.1:0").unwrap();
    let peer = Peer { addr: server.addr.to_string(), secret: SECRET };
    Rig { desktop, desktop_att, server, peer }
}

#[test]
fn full_round_merges_rows_and_moves_files_both_ways() {
    let r = rig();
    let phone = Db::open_in_memory().unwrap();
    let phone_att = tmp("phone-att");

    // phone: a case + an attachment; desktop: a different case + attachment
    let case_p = phone.save("cases", &obj(json!({"archive_no":"P-1","branch":"B1","notified_on":"2026-10-01"})), None).unwrap();
    let src = tmp("src").join("photo.jpg");
    std::fs::write(&src, b"phone photo bytes").unwrap();
    storage::add_attachment(&phone, &phone_att, &PHONE_FILES, &case_p, &src, "photo.jpg", None, None).unwrap();

    let case_d;
    {
        let g = r.desktop.lock().unwrap();
        let s = g.as_ref().unwrap();
        case_d = s.db.save("cases", &obj(json!({"archive_no":"D-1","branch":"B2","notified_on":"2026-10-02"})), None).unwrap();
        let src2 = tmp("src2").join("letter.pdf");
        std::fs::write(&src2, b"desktop letter bytes").unwrap();
        storage::add_attachment(&s.db, &r.desktop_att, &DESKTOP_FILES, &case_d, &src2, "letter.pdf", None, None).unwrap();
    }

    let report = sync::sync_once(&phone, &phone_att, &PHONE_FILES, &r.peer).unwrap();
    assert_eq!(report.uploaded, 1);
    assert_eq!(report.downloaded, 1);

    // both sides now have both cases
    assert_eq!(phone.case_rows().unwrap().len(), 2);
    {
        let g = r.desktop.lock().unwrap();
        let s = g.as_ref().unwrap();
        assert_eq!(s.db.case_rows().unwrap().len(), 2);
        // desktop can decrypt the phone's photo with ITS key, phone can read the desktop's letter with ITS key
        let photo = s.db.children("attachments", &case_p).unwrap()[0]["stored_name"].as_str().unwrap().to_string();
        assert_eq!(storage::read_attachment(&r.desktop_att, &case_p, &photo, &DESKTOP_FILES).unwrap(), b"phone photo bytes");
    }
    let letter = phone.children("attachments", &case_d).unwrap()[0]["stored_name"].as_str().unwrap().to_string();
    assert_eq!(storage::read_attachment(&phone_att, &case_d, &letter, &PHONE_FILES).unwrap(), b"desktop letter bytes");

    // second round: nothing left to do
    assert_eq!(sync::sync_once(&phone, &phone_att, &PHONE_FILES, &r.peer).unwrap(), SyncReport::default());

    // an edit and a delete on the phone propagate
    std::thread::sleep(std::time::Duration::from_millis(5));
    phone.save("cases", &obj(json!({"branch":"B1-edited"})), Some(&case_p)).unwrap();
    phone.remove_case(&case_d).unwrap();
    sync::sync_once(&phone, &phone_att, &PHONE_FILES, &r.peer).unwrap();
    let g = r.desktop.lock().unwrap();
    let s = g.as_ref().unwrap();
    assert_eq!(s.db.get_case(&case_p).unwrap().unwrap()["branch"], "B1-edited");
    assert!(s.db.get_case(&case_d).unwrap().is_none());
    drop(g);
    r.server.stop();
}

#[test]
fn rejects_wrong_secret_replay_tamper_and_locked() {
    let r = rig();
    let phone = Db::open_in_memory().unwrap();
    let phone_att = tmp("p2");

    // wrong pairing secret
    let evil = Peer { addr: r.peer.addr.clone(), secret: [9u8; 16] };
    let err = sync::sync_once(&phone, &phone_att, &PHONE_FILES, &evil).unwrap_err().to_string();
    assert!(err.contains("401"), "{err}");

    // direct handler checks: replay, tamper, hash poisoning
    let svc = SyncService::new(r.desktop.clone(), r.desktop_att.clone(), SECRET);
    let ts = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs();
    let body = |rid: &str, ts: u64| {
        crypto::encrypt(&sync::request_key(&SECRET), json!({"ts":ts,"rid":rid,"snapshot":{}}).to_string().as_bytes()).unwrap()
    };
    assert!(svc.handle("/v1/sync", &body("aaaa", ts)).is_ok());
    let replay = svc.handle("/v1/sync", &body("aaaa", ts)).unwrap_err();
    assert_eq!(replay.0, 409); // same request id again
    let stale = svc.handle("/v1/sync", &body("bbbb", ts - 10_000)).unwrap_err();
    assert_eq!(stale.0, 403); // timestamp too old
    let mut tampered = body("cccc", ts);
    let last = tampered.len() - 1;
    tampered[last] ^= 1;
    assert_eq!(svc.handle("/v1/sync", &tampered).unwrap_err().0, 401);

    // uploading bytes under a name that is not their hash is refused
    let hdr = json!({"ts":ts,"rid":"dddd","name":"deadbeef.txt"}).to_string().into_bytes();
    let mut plain = (hdr.len() as u32).to_le_bytes().to_vec();
    plain.extend(hdr);
    plain.extend(b"evil");
    let put = crypto::encrypt(&sync::request_key(&SECRET), &plain).unwrap();
    assert_eq!(svc.handle("/v1/file/put", &put).unwrap_err().0, 400);

    // locked desktop answers 423
    *r.desktop.lock().unwrap() = None;
    let err = svc.handle("/v1/sync", &body("eeee", ts)).unwrap_err();
    assert_eq!(err.0, 423);
    r.server.stop();
}

#[test]
fn pairing_secret_is_stable_encrypted_and_resettable() {
    let d = tmp("pair");
    let key = [4u8; 32];
    let a = sync::load_or_create_secret(&d, &key).unwrap();
    assert_eq!(a, sync::load_or_create_secret(&d, &key).unwrap());
    let raw = std::fs::read(d.join("sync_pairing.bin")).unwrap();
    assert!(!raw.windows(16).any(|w| w == a));
    sync::reset_secret(&d).unwrap();
    assert_ne!(a, sync::load_or_create_secret(&d, &key).unwrap());
}
