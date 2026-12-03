// Crypto shared with the desktop app (Rust). Formats must stay byte-for-byte identical;
// run `flutter test test/crypto_interop_test.dart` to verify against Rust-made vectors.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

final _aead = Chacha20.poly1305Aead();

const fileMagic = [0x45, 0x4e, 0x41, 0x31]; // "ENA1"
// Per-project information files (project.yaml, history.log): a separate magic so
// the legacy-attachment migration never treats them as attachments.
const infoMagic = [0x45, 0x4e, 0x49, 0x31]; // "ENI1"
const backupMagic = [0x45, 0x4e, 0x42, 0x4b, 0x31, 0x00]; // "ENBK1\0"

Uint8List randomBytes(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
}

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Uint8List unhex(String s) {
  if (s.length.isOdd) throw const FormatException('bad hex');
  return Uint8List.fromList(
      [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
}

bool _startsWith(List<int> data, List<int> prefix) {
  if (data.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (data[i] != prefix[i]) return false;
  }
  return true;
}

/// Returns nonce(12) || ciphertext || tag(16).
Future<Uint8List> encrypt(List<int> key, List<int> plain) async {
  final box = await _aead.encrypt(plain, secretKey: SecretKey(key));
  return Uint8List.fromList(box.concatenation());
}

Future<Uint8List> decrypt(List<int> key, List<int> data) async {
  if (data.length < 28) throw const FormatException('DECRYPT_FAILED');
  try {
    final box = SecretBox.fromConcatenation(data, nonceLength: 12, macLength: 16);
    return Uint8List.fromList(await _aead.decrypt(box, secretKey: SecretKey(key)));
  } on SecretBoxAuthenticationError {
    throw const FormatException('DECRYPT_FAILED');
  }
}

/// Attachment file format: "ENA1" || nonce || ciphertext.
Future<Uint8List> sealFile(List<int> key, List<int> plain) async =>
    Uint8List.fromList([...fileMagic, ...await encrypt(key, plain)]);

/// Decrypts an attachment; files without the magic are legacy plaintext and returned as-is.
Future<Uint8List> openFile(List<int> key, List<int> data) async => _startsWith(data, fileMagic)
    ? await decrypt(key, data.sublist(fileMagic.length))
    : Uint8List.fromList(data);

/// Information file format: "ENI1" || nonce || ciphertext.
Future<Uint8List> sealInfo(List<int> key, List<int> plain) async =>
    Uint8List.fromList([...infoMagic, ...await encrypt(key, plain)]);

/// Reads an information file; files without the magic are legacy plaintext.
Future<Uint8List> openInfo(List<int> key, List<int> data) async => _startsWith(data, infoMagic)
    ? await decrypt(key, data.sublist(infoMagic.length))
    : Uint8List.fromList(data);

bool isEncryptedInfo(List<int> data) => _startsWith(data, infoMagic);

Future<List<int>> deriveKey(String pass, List<int> salt, int mKib, int t, int p) async {
  final kdf = Argon2id(parallelism: p, memory: mKib, iterations: t, hashLength: 32);
  final key = await kdf.deriveKeyFromPassword(password: pass, nonce: salt);
  return key.extractBytes();
}

bool isEncryptedBackup(List<int> data) => _startsWith(data, backupMagic);

Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);

/// ENBK1\0 | m,t,p (u32 LE) | salt(16) | nonce(12) | ChaCha20-Poly1305(zip)
/// Default 64 MiB / 3 passes: slow on a phone (many seconds) - show a progress indicator.
Future<Uint8List> sealBackup(String pass, List<int> plain,
    {int m = 65536, int t = 3, int p = 1}) async {
  final salt = randomBytes(16);
  final key = await deriveKey(pass, salt, m, t, p);
  final b = BytesBuilder()
    ..add(backupMagic)
    ..add(_u32(m))
    ..add(_u32(t))
    ..add(_u32(p))
    ..add(salt)
    ..add(await encrypt(key, plain));
  return b.toBytes();
}

Future<Uint8List> openBackup(String pass, List<int> data) async {
  if (!isEncryptedBackup(data)) throw const FormatException('not an encrypted backup');
  final body = Uint8List.fromList(data.sublist(backupMagic.length));
  if (body.length < 12 + 16 + 12 + 16) throw const FormatException('DECRYPT_FAILED');
  final bd = ByteData.sublistView(body);
  final m = bd.getUint32(0, Endian.little);
  final t = bd.getUint32(4, Endian.little);
  final p = bd.getUint32(8, Endian.little);
  if (m > (1 << 20) || t > 10 || p > 8 || m < 8 || t == 0 || p == 0) {
    throw const FormatException('unsupported backup parameters');
  }
  final key = await deriveKey(pass, body.sublist(12, 28), m, t, p);
  try {
    return await decrypt(key, body.sublist(28));
  } on FormatException {
    throw const FormatException('WRONG_PASSPHRASE');
  }
}

// ---- sync keys (see docs/SYNC.md)

Uint8List _derive(String label, List<int> secret) =>
    Uint8List.fromList(hash.sha256.convert([...utf8.encode(label), ...secret]).bytes);

Uint8List syncRequestKey(List<int> secret) => _derive('expert-notices/sync/v1/request', secret);
Uint8List syncResponseKey(List<int> secret) => _derive('expert-notices/sync/v1/response', secret);
