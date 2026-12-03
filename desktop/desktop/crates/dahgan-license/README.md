# dahgan_license — Rust client

This is the piece that gets embedded into each Tauri app. It never talks to
your server except once, to activate. After that it's fully offline.

## Setup for a new product

1. Copy this whole `client-rust/` folder into your product's repo (e.g.
   `src-tauri/dahgan_license/`), or publish it as a private git repo and
   depend on it via git URL — either works, pick whichever fits your workflow
   across many products.

2. In your product's `src-tauri/Cargo.toml`:
   ```toml
   [dependencies]
   dahgan_license = { path = "./dahgan_license" }
   ```

3. Open `src/license.rs` and replace `PUBLIC_KEY_PLACEHOLDER`'s value with
   the real public key from `generate_keypair.py`. This is the same key for
   every product — one keypair, many products, per the spec.

4. Run `cargo test` — three of the four tests use a real license signed by
   the actual Python server code, so this proves the Rust verifier agrees
   with the server before you wire it into anything.

## Using it from a Tauri command

```rust
use dahgan_license::{verify_license_file, activation};
use std::path::Path;

#[tauri::command]
fn check_license(license_path: String) -> Result<bool, String> {
    let license = verify_license_file(Path::new(&license_path))
        .map_err(|e| e.to_string())?;
    license.check_not_expired().map_err(|e| e.to_string())?;
    Ok(true)
}

#[tauri::command]
async fn activate_license(
    app_handle: tauri::AppHandle,
    license_id: String,
) -> Result<(), String> {
    let data_dir = app_handle.path_resolver().app_data_dir().unwrap();
    let installation_id = activation::get_or_create_installation_id(&data_dir)
        .map_err(|e| e.to_string())?;

    activation::activate(
        "https://license.dahgan.com",  // your deployed server URL
        &license_id,
        &installation_id,
        &whoami::devicename(),          // or any label you like, or ""
    )
    .await
    .map_err(|e| e.to_string())?;

    // Store a local "activated" flag however you like (a file, your app's
    // own settings store, etc.) so you don't call activate() again.
    Ok(())
}
```

React never decides whether the app is licensed — it calls `check_license`
and gets back a bool. All the actual verification logic stays in Rust, per
the spec.

## Anti-tampering modules

- `protected.rs` — decrypts payloads keyed to the license's own signature.
  This is the single highest-value protection in the whole system; see
  `../HARDENING.md` for why.
- `obfuscation.rs` — hides strings (server URLs, internal labels) from a
  casual `strings` binary scan.
- `anti_debug.rs` — best-effort debugger detection (Linux fully implemented
  and tested against the real `/proc/self/status` format; Windows via
  `IsDebuggerPresent`; macOS intentionally left unimplemented rather than
  shipping unverified `unsafe` FFI — see the file for why).

Read `../HARDENING.md` before deciding how to use these — the short version
is: bind real functionality to `protected.rs`, not just a boolean check, and
don't put all your verification in one place.

## A note on the hand-rolled date math

`license.rs` computes "now" as UTC without pulling in `chrono` or the `time`
crate, using a well-known public-domain calendar algorithm. It's tested
against real dates including leap-year edge cases (see the test module). If
you'd rather have one line calling `chrono::Utc::now()` at the cost of one
more dependency, that's a totally reasonable simplification — this was
written dependency-light on purpose so this crate has almost nothing that
could go wrong at the crypto layer, not because a date crate is a bad idea.
