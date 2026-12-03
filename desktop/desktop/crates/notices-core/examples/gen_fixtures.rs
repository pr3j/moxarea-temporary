//! Prints cross-language test vectors (Rust -> Dart). Run: cargo run --example gen_fixtures
use notices_core::crypto::{self, KdfParams};
use notices_core::sync;
use serde_json::json;

fn main() {
    let pass = "interop-pass-123";
    let kp = KdfParams { m_kib: 1024, t: 1, p: 1 };
    let enbak = crypto::seal_backup(pass, b"hello from rust backup", kp).unwrap();

    let file_key: [u8; 32] = core::array::from_fn(|i| i as u8);
    let sealed_file = crypto::seal_file(&file_key, b"file plaintext from rust").unwrap();

    let secret: sync::Secret = core::array::from_fn(|i| (i + 1) as u8);
    let resp_plain = json!({"rid":"abc123","ok":true}).to_string();
    let sealed_resp = crypto::encrypt(&sync::response_key(&secret), resp_plain.as_bytes()).unwrap();

    println!(
        "{}",
        serde_json::to_string_pretty(&json!({
            "enbak": { "passphrase": pass, "hex": crypto::hex(&enbak), "plain": "hello from rust backup" },
            "file": { "key_hex": crypto::hex(&file_key), "hex": crypto::hex(&sealed_file), "plain": "file plaintext from rust" },
            "sync": {
                "secret_hex": crypto::hex(&secret),
                "request_key_hex": crypto::hex(&sync::request_key(&secret)),
                "response_key_hex": crypto::hex(&sync::response_key(&secret)),
                "sealed_response_hex": crypto::hex(&sealed_resp),
                "response_plain": resp_plain
            }
        }))
        .unwrap()
    );
}
