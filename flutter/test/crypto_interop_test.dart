// Cross-language test: Rust (desktop) made these vectors; Dart (phone) must decrypt them.
// Run:  flutter test test/crypto_interop_test.dart
// If ANY test here fails, do not trust encrypted backups / sync between the two apps yet.
import 'dart:convert';
import 'package:moxarea/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _enbakHex = '454e424b310000040000010000000100000096a36127edbef471d79677b0918a438a7b853963e68ca7265d801e4e5db91062f1a65f0f31567416e43fd9335e8920441af379d154984fef8572b0ad02231ac674ae';
const _fileKeyHex = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _fileHex = '454e413114145e33d64a640d88e58928eb76db19ebb77db605f870a065de4a1bcaa3d528883a0eeca8e73445485a9a7aa16eaf2387d29af6';
const _secretHex = '0102030405060708090a0b0c0d0e0f10';
const _requestKeyHex = 'e602aa71ff28e112987118cd774756cfd4c7e953c4b5aef187dfd87b13cca324';
const _responseKeyHex = 'e19db1264d13596db5f2927b71dfeb4a941bdfab6bd71da26a3b34dad241f0d1';
const _sealedResponseHex = 'c201bb58ecf28697ba33330b2da4df920d2897b8220cd72f39d86ba1212c5196fa095838994855dbfbf4cbd109bacfe611e98627ce26';

void main() {
  test('opens an .enbak backup made by Rust (Argon2id + ChaCha20-Poly1305)', () async {
    final plain = await openBackup('interop-pass-123', unhex(_enbakHex));
    expect(utf8.decode(plain), 'hello from rust backup');
  });

  test('wrong passphrase on a Rust-made backup is reported as WRONG_PASSPHRASE', () async {
    expect(
      () => openBackup('not the passphrase', unhex(_enbakHex)),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', 'WRONG_PASSPHRASE')),
    );
  });

  test('opens an attachment file sealed by Rust', () async {
    final plain = await openFile(unhex(_fileKeyHex), unhex(_fileHex));
    expect(utf8.decode(plain), 'file plaintext from rust');
  });

  test('sync keys derive identically to Rust', () {
    final secret = unhex(_secretHex);
    expect(hex(syncRequestKey(secret)), _requestKeyHex);
    expect(hex(syncResponseKey(secret)), _responseKeyHex);
  });

  test('decrypts a sync response sealed by Rust', () async {
    final plain = await decrypt(syncResponseKey(unhex(_secretHex)), unhex(_sealedResponseHex));
    expect(utf8.decode(plain), '{"ok":true,"rid":"abc123"}');
  });

  test('Dart round-trips its own encryption (file and backup)', () async {
    final key = randomBytes(32);
    expect(await openFile(key, await sealFile(key, utf8.encode('x'))), utf8.encode('x'));
    final sealed = await sealBackup('a long passphrase', utf8.encode('zip bytes'), m: 1024, t: 1);
    expect(utf8.decode(await openBackup('a long passphrase', sealed)), 'zip bytes');
  });

  test('legacy plaintext attachments are returned as-is', () async {
    expect(await openFile(randomBytes(32), utf8.encode('plain legacy')), utf8.encode('plain legacy'));
  });
}
