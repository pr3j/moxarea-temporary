import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'crypto.dart';
import 'db.dart';
import 'yaml.dart';

Future<Directory> attachmentsDir() async {
  final base = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(base.path, 'attachments'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

bool isSafeName(String s) =>
    s.isNotEmpty && !s.contains('/') && !s.contains('\\') && !s.contains('..');

Future<String> attachmentPath(String storedName) async {
  if (!isSafeName(storedName)) throw const FormatException('invalid attachment name');
  return p.join((await attachmentsDir()).path, storedName);
}

/// 256-bit attachment key, generated once, kept in the Keystore / Keychain.
Future<Uint8List> fileKey() async {
  const storage = FlutterSecureStorage();
  var k = await storage.read(key: 'file_key');
  if (k == null) {
    k = base64UrlEncode(randomBytes(32));
    await storage.write(key: 'file_key', value: k);
  }
  return Uint8List.fromList(base64Url.decode(k));
}

/// Writes attachment bytes as an ordinary file the user can open from any file
/// manager or gallery. No-op if the file is already present.
Future<void> writePlain(String storedName, List<int> plain) async {
  if (!isSafeName(storedName)) throw const FormatException('invalid attachment name');
  final dest = File(await attachmentPath(storedName));
  if (!await dest.exists()) await dest.writeAsBytes(plain);
}

/// Reads a sealed information file (`project.yaml`, `history.log`). Files written
/// by an older build are plaintext and returned as-is.
Future<String> readInfoText(File f) async =>
    utf8.decode(await openInfo(await fileKey(), await f.readAsBytes()), allowMalformed: true);

/// Writes an information file sealed with the vault key, atomically. Nothing
/// readable about the case is left in the clear on the device.
Future<void> writeInfoFile(File f, String text) async {
  final tmp = File('${f.path}.tmp');
  await tmp.writeAsBytes(await sealInfo(await fileKey(), utf8.encode(text)), flush: true);
  if (await f.exists()) await f.delete();
  await tmp.rename(f.path);
}

/// Seals any `project.yaml` / `*.log` an older build left in plaintext.
Future<int> migrateInfoFiles() async {
  final base = await getApplicationDocumentsDirectory();
  var n = 0;
  for (final root in ['projects', 'history']) {
    final dir = Directory(p.join(base.path, root));
    if (!await dir.exists()) continue;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final name = p.basename(e.path);
      if (name != 'project.yaml' && !name.endsWith('.log')) continue;
      final data = await e.readAsBytes();
      if (isEncryptedInfo(data)) continue;
      await writeInfoFile(e, utf8.decode(data, allowMalformed: true));
      n++;
    }
  }
  return n;
}

/// A friendly, collision-free stored name: `<stem>-<hash8><ext>`, so files stay
/// recognisable in the attachments folder instead of being a bare hash.
String readableStoredName(String originalName, String hash, String ext) {
  final dot = originalName.lastIndexOf('.');
  final rawStem = dot > 0 ? originalName.substring(0, dot) : originalName;
  final clean = rawStem
      .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '_')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '');
  final cut = clean.length > 70 ? clean.substring(0, 70) : clean;
  final stem = cut.isEmpty ? 'file' : cut;
  final h = hash.length > 8 ? hash.substring(0, 8) : hash;
  return '$stem-$h$ext';
}

/// True when [storedName] looks like `<stem>-<hash8><ext>` and its embedded
/// hash prefix matches [digest] (the SHA-256 of the file's bytes, lowercase hex).
bool nameMatchesDigest(String storedName, String digest) {
  if (digest.length < 8) return false;
  final needle = '-${digest.substring(0, 8)}';
  var from = 0;
  while (true) {
    final rel = storedName.indexOf(needle, from);
    if (rel < 0) return false;
    final after = rel + needle.length;
    if (after == storedName.length || storedName[after] == '.') return true;
    from = rel + 1;
  }
}

/// Reads an attachment. Files are plaintext on disk; older `ENA1` encrypted
/// files are still decrypted transparently so old installs keep working.
Future<Uint8List> readAttachment(String storedName) async =>
    openFile(await fileKey(), await File(await attachmentPath(storedName)).readAsBytes());

/// Copies [src] into app storage under a friendly name and records it.
Future<void> addAttachment(String caseId, File src, String originalName, {String? noticeId}) async {
  final bytes = await src.readAsBytes();
  final stored = readableStoredName(originalName, sha256.convert(bytes).toString(), p.extension(originalName));
  await writePlain(stored, bytes);
  await AppDb.instance.save('attachments', {
    'case_id': caseId,
    'notice_id': noticeId,
    'file_name': originalName,
    'stored_name': stored,
  });
}

/// Decrypts any attachment still stored in the old encrypted (`ENA1`) format,
/// in place, so every file on disk is an ordinary, openable file. Returns how
/// many were converted.
Future<int> decryptLegacyFiles() async {
  final dir = await attachmentsDir();
  if (!await dir.exists()) return 0;
  final key = await fileKey();
  var n = 0;
  bool sealed(List<int> d) {
    if (d.length < fileMagic.length) return false;
    for (var i = 0; i < fileMagic.length; i++) {
      if (d[i] != fileMagic[i]) return false;
    }
    return true;
  }

  await for (final e in dir.list(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final data = await e.readAsBytes();
    if (!sealed(data)) continue;
    await e.writeAsBytes(await openFile(key, data));
    n++;
  }
  return n;
}

/// Writes each live project's `project.yaml` into `documents/projects/<folder>/`, so
/// every project has its own human-readable folder on the device (empty ones included).
/// Pass [forCase] to refresh just one project; a full pass also purges stale folders.
Future<int> writeProjectDocs({String? forCase}) async {
  final data = await AppDb.instance.snapshot();
  final base = await getApplicationDocumentsDirectory();
  final docs = projectDocs(data);
  var n = 0;
  for (final d in docs) {
    if (forCase != null && d.$1 != forCase) continue;
    final f = File(p.join(base.path, d.$2));
    await f.parent.create(recursive: true);
    await writeInfoFile(f, d.$3);
    n++;
  }
  if (forCase == null) {
    final root = Directory(p.join(base.path, 'projects'));
    final live = {for (final d in docs) p.dirname(d.$2)};
    if (await root.exists()) {
      await for (final e in root.list()) {
        if (!live.contains(p.relative(e.path, from: base.path))) {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
  }
  return n;
}

/// Stored names referenced by live attachment rows whose file is not on this device.
Future<List<String>> missingFiles() async {
  final d = await AppDb.instance.db;
  final rows = await d.query('attachments', columns: ['stored_name'], where: 'deleted = 0');
  final out = <String>{};
  for (final r in rows) {
    final name = r['stored_name'] as String;
    if (isSafeName(name) && !await File(await attachmentPath(name)).exists()) out.add(name);
  }
  return out.toList();
}

// ---- temporary decrypted copies for viewing (wiped on lock and on start)

Future<Directory> _viewDir() async {
  final base = await getTemporaryDirectory();
  return Directory(p.join(base.path, 'view'));
}

Future<File> decryptToTemp(String storedName) async {
  final dir = await _viewDir();
  await dir.create(recursive: true);
  final f = File(p.join(dir.path, storedName));
  await f.writeAsBytes(await readAttachment(storedName));
  return f;
}

Future<void> wipeViewDir() async {
  final dir = await _viewDir();
  if (await dir.exists()) await dir.delete(recursive: true);
}

