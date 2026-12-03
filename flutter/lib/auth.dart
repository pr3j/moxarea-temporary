// The login lineup: an ordered set of methods the user must all satisfy, in
// order, to open the app ("gauntlet"). Mirrors the desktop vault. The metadata
// (kinds, prompts, salts and verifier hashes) lives in the OS keystore; the
// actual database key never leaves `flutter_secure_storage`.
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'crypto.dart';

const _storage = FlutterSecureStorage();
const _key = 'auth_methods_v2';
const _hintKey = 'auth_hint_v1';

// Argon2id parameters for the verifier hashes (tuned for phones).
const int authMKib = 8192;
const int authT = 2;
const int authP = 1;

const List<String> authKinds = ['password', 'pin', 'pattern', 'question', 'biometric'];

/// Persian/Arabic normalisation so a typed answer matches regardless of the
/// keyboard's letter/digit variants (identical rules to the Rust side).
String normalizeSecret(String kind, String s) {
  if (kind != 'question') return s;
  final sb = StringBuffer();
  for (final rune in s.runes) {
    var c = rune;
    if (c == 0x064A || c == 0x0649) {
      c = 0x06CC; // ي / ى -> ی
    } else if (c == 0x0643) {
      c = 0x06A9; // ك -> ک
    } else if (c == 0x200C || c == 0x200E || c == 0x200F) {
      c = 0x20; // ZWNJ / marks -> space
    }
    if (c >= 0x06F0 && c <= 0x06F9) {
      c = c - 0x06F0 + 0x30;
    } else if (c >= 0x0660 && c <= 0x0669) {
      c = c - 0x0660 + 0x30;
    }
    sb.writeCharCode(c);
  }
  return sb.toString().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).join(' ').toLowerCase();
}

int patternDots(String secret) => secret.split(',').where((s) => s.trim().isNotEmpty).length;

/// A short, human-readable validation error key, or null when the secret is fine.
String? checkSecret(String kind, String secret) {
  switch (kind) {
    case 'pin':
      if (secret.replaceAll(RegExp(r'[^0-9]'), '').length < 4) return 'PIN_TOO_SHORT';
      return null;
    case 'pattern':
      if (patternDots(secret) < 4) return 'PATTERN_TOO_SHORT';
      return null;
    case 'question':
      if (normalizeSecret(kind, secret).runes.length < 2) return 'ANSWER_TOO_SHORT';
      return null;
    case 'biometric':
      return null;
    default:
      if (secret.runes.length < 8) return 'PASSPHRASE_TOO_SHORT';
      return null;
  }
}

class AuthMethod {
  final String id;
  final String kind;
  final String label;
  final String question;
  final String saltHex;
  final String hashHex;

  const AuthMethod({
    required this.id,
    required this.kind,
    required this.label,
    required this.question,
    required this.saltHex,
    required this.hashHex,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'label': label,
        'question': question,
        'salt': saltHex,
        'hash': hashHex,
      };

  static AuthMethod fromJson(Map<String, dynamic> j) => AuthMethod(
        id: '${j['id'] ?? ''}',
        kind: '${j['kind'] ?? 'password'}',
        label: '${j['label'] ?? ''}',
        question: '${j['question'] ?? ''}',
        saltHex: '${j['salt'] ?? ''}',
        hashHex: '${j['hash'] ?? ''}',
      );

  /// Builds a method and its verifier hash from a plaintext secret.
  static Future<AuthMethod> create({
    required String id,
    required String kind,
    required String label,
    required String question,
    required String secret,
  }) async {
    if (kind == 'biometric') {
      return AuthMethod(id: id, kind: kind, label: label, question: question, saltHex: '', hashHex: '');
    }
    final salt = randomBytes(16);
    final h = await deriveKey(normalizeSecret(kind, secret), salt, authMKib, authT, authP);
    return AuthMethod(
      id: id,
      kind: kind,
      label: label,
      question: question,
      saltHex: hex(salt),
      hashHex: hex(h),
    );
  }

  /// Verifies a typed secret against this method (constant-time).
  Future<bool> verify(String secret) async {
    if (kind == 'biometric') return false; // handled by the biometric prompt
    if (saltHex.isEmpty || hashHex.isEmpty) return false;
    final h = await deriveKey(normalizeSecret(kind, secret), unhex(saltHex), authMKib, authT, authP);
    final want = unhex(hashHex);
    if (h.length != want.length) return false;
    var diff = 0;
    for (var i = 0; i < h.length; i++) {
      diff |= h[i] ^ want[i];
    }
    return diff == 0;
  }
}

class AuthStore extends ChangeNotifier {
  AuthStore._();
  static final AuthStore instance = AuthStore._();

  List<AuthMethod> methods = [];

  /// Optional hint shown on the «forgot password» screen (never the secret itself).
  String hint = '';

  bool get configured => methods.isNotEmpty;

  Future<void> load() async {
    try {
      hint = (await _storage.read(key: _hintKey)) ?? '';
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) {
        methods = [];
        return;
      }
      final list = jsonDecode(raw);
      if (list is List) {
        methods = [
          for (final m in list)
            if (m is Map) AuthMethod.fromJson(Map<String, dynamic>.from(m))
        ];
      }
    } catch (_) {
      methods = [];
    }
  }

  /// Stores the password hint (trimmed, max 200 chars).
  Future<void> saveHint(String value) async {
    final clean = value.trim();
    hint = clean.length > 200 ? clean.substring(0, 200) : clean;
    try {
      await _storage.write(key: _hintKey, value: hint);
    } catch (_) {}
  }

  /// Forgets the whole lineup (used by „delete everything“).
  Future<void> clear() async {
    methods = [];
    hint = '';
    try {
      await _storage.delete(key: _key);
      await _storage.delete(key: _hintKey);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> save(List<AuthMethod> next) async {
    // only fully-formed methods are persisted
    methods = [
      for (final m in next)
        if (m.id.isNotEmpty && (m.kind == 'biometric' || (m.saltHex.isNotEmpty && m.hashHex.isNotEmpty))) m
    ];
    await _storage.write(key: _key, value: jsonEncode([for (final m in methods) m.toJson()]));
    notifyListeners();
  }
}

String newMethodId() => 'm${DateTime.now().microsecondsSinceEpoch}';
