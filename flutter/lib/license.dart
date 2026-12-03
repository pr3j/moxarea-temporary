import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const String licensePublicKeyB64 = '7xyEGDOwMDW/ZK1UJ75HP6XEvwD2cCopPpgPO0uO5n4=';

class License {
  final String licenseId;
  final String accountPublicId;
  final String? customerEmail;
  final String product;
  final String edition;
  final String purchaseDate;
  final String issueDate;
  final int version;
  final int allowedActivations;
  final String? expiresAt;
  final List<String> features;
  final String signature;
  final Map<String, String> protectedPayloads;

  License({
    required this.licenseId,
    required this.accountPublicId,
    required this.customerEmail,
    required this.product,
    required this.edition,
    required this.purchaseDate,
    required this.issueDate,
    required this.version,
    required this.allowedActivations,
    required this.expiresAt,
    required this.features,
    required this.signature,
    this.protectedPayloads = const {},
  });

  factory License.fromJson(Map<String, dynamic> j) => License(
        licenseId: j['license_id'] as String,
        accountPublicId: j['account_public_id'] as String,
        customerEmail: j['customer_email'] as String?,
        product: j['product'] as String,
        edition: j['edition'] as String,
        purchaseDate: j['purchase_date'] as String,
        issueDate: j['issue_date'] as String,
        version: (j['version'] as num).toInt(),
        allowedActivations: (j['allowed_activations'] as num).toInt(),
        expiresAt: j['expires_at'] as String?,
        features: (j['features'] as List).map((e) => e.toString()).toList(),
        signature: (j['signature'] ?? '') as String,
        protectedPayloads: (j['protected_payloads'] as Map?)?.map((k, v) => MapEntry(k.toString(), v.toString())) ?? {},
      );

  String canonicalJson() {
    final m = <String, dynamic>{};
    m['account_public_id'] = accountPublicId;
    m['allowed_activations'] = allowedActivations;
    m['customer_email'] = customerEmail;
    m['edition'] = edition;
    m['expires_at'] = expiresAt;
    m['features'] = features;
    m['issue_date'] = issueDate;
    m['license_id'] = licenseId;
    m['product'] = product;
    m['purchase_date'] = purchaseDate;
    m['version'] = version;
    return jsonEncode(m);
  }

  bool checkNotExpired() {
    final e = expiresAt;
    if (e == null) return true;
    final now = _utcNow();
    return !(now.compareTo(e) > 0);
  }

  String _utcNow() {
    final d = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}T${two(d.hour)}:${two(d.minute)}:${two(d.second)}Z';
  }
}

class LicenseError implements Exception {
  final String message;
  LicenseError(this.message);
  @override
  String toString() => message;
}

class LicenseStore {
  LicenseStore._();
  static final instance = LicenseStore._();

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(p.join(dir.path, 'license.json'));
  }

  Future<File> licenseFile() async => _file();

  Future<bool> isLicensed() async {
    try {
      final f = await _file();
      if (!await f.exists()) return false;
      final txt = await f.readAsString();
      final lic = await verifyLicense(txt, licensePublicKeyB64);
      return lic.checkNotExpired();
    } catch (_) {
      return false;
    }
  }

  Future<License> activateFromFile(String path) async {
    final txt = await File(path).readAsString();
    final lic = await verifyLicense(txt, licensePublicKeyB64);
    if (!lic.checkNotExpired()) throw LicenseError('expired');
    final f = await _file();
    await f.writeAsString(txt);
    return lic;
  }
}

Future<License> verifyLicense(String jsonText, String publicKeyB64) async {
  final map = jsonDecode(jsonText) as Map<String, dynamic>;
  final lic = License.fromJson(map);

  if (lic.signature.isEmpty) throw LicenseError('missing signature');

  final sigBytes = base64.decode(lic.signature);
  if (sigBytes.length != 64) throw LicenseError('invalid signature length');

  final pubBytes = base64.decode(publicKeyB64);
  if (pubBytes.length != 32) throw LicenseError('invalid public key length');

  final message = utf8.encode(lic.canonicalJson());

  final algo = Ed25519();
  final pubKey = SimplePublicKey(pubBytes, type: KeyPairType.ed25519);
  final sig = Signature(sigBytes, publicKey: pubKey);
  final ok = await algo.verify(message, signature: sig);
  if (!ok) throw LicenseError('signature mismatch');
  return lic;
}
