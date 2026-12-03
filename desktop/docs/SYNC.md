# Local-network sync protocol (v1)

Phone = client, desktop = server (only while the Sync dialog is open and the app is unlocked).
Reference implementations: `desktop/crates/notices-core/src/sync.rs` (Rust, tested end to end) and
`mobile/lib/sync_client.dart` (Dart). Cross-language vectors: `mobile/test/crypto_interop_test.dart`.

## Pairing
Desktop shows a QR code with `moxarea://sync?h=<ip>&p=<port>&k=<32 hex chars>`; `k` is a random 16-byte
pairing secret stored (encrypted) on the desktop. The secret is reused across sessions, so a phone pairs
once; "New code" rotates it and invalidates every paired phone.

## Rediscovery
The scanned address can go stale (new Wi-Fi, hotspot, or the desktop falls back to another HTTP port).
While the sync server runs it also answers UDP probes on port 47801: send `MOXAREA-DISCOVER-1` to the
subnet broadcast (or 255.255.255.255) and the desktop replies `MOXAREA <http_port>` from its own address.
The phone keeps the secret, adopts the reply's source address and HTTP port, and saves the updated
pairing. Discovery carries no secret and grants no access on its own.

## Keys and envelope
```
request_key  = SHA-256("expert-notices/sync/v1/request"  || secret)
response_key = SHA-256("expert-notices/sync/v1/response" || secret)
envelope     = nonce(12) || ChaCha20-Poly1305(key, plaintext)   (tag appended)
```
Transport is plain HTTP on the LAN; confidentiality and integrity come from the envelope.
Separate keys per direction prevent reflecting a message back.

## Requests (all `POST`, body = request envelope)
Every JSON header has `ts` (unix seconds, +-300 s allowed) and `rid` (random hex). The server remembers recent
`rid`s and rejects repeats (409), stale timestamps (403), bad envelopes (401), and answers 423 while locked.

| Path | Request plaintext | Response (response envelope) |
|---|---|---|
| `/v1/sync` | JSON `{ts, rid, snapshot}` | JSON `{rid, snapshot, need:[stored names the desktop lacks]}` |
| `/v1/file/get` | JSON `{ts, rid, name}` | raw file bytes (client checks `name` starts with SHA-256 of them) |
| `/v1/file/put` | `u32 LE header_len \|\| JSON {ts, rid, name} \|\| file bytes` | JSON `{rid, ok:true}` |

`/v1/file/put` is refused unless `name` starts with the SHA-256 (hex) of the bytes.

## Merge
`snapshot` = `{cases, notices, actions, attachments}` arrays with every row including soft-deleted ones.
Per row: insert if unknown, otherwise replace only if the incoming `updated_at` is newer (last write wins).
Both sides send/receive everything each round (the data set is small), so the merge is idempotent.
Clocks on the two devices should be roughly right; a badly wrong clock can make older edits win.

## Client round
1. `/v1/sync` with own snapshot -> merge the reply.
2. Upload each name in `need` that exists locally (`/v1/file/put`).
3. Download every attachment referenced by live rows but missing locally (`/v1/file/get`).

## Not covered
No forward secrecy (the pairing secret is long-lived), no protection against someone who has the QR code.
Keep the Sync dialog closed when not syncing.
