import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'crypto.dart';
import 'db.dart';
import 'license.dart';
import 'storage.dart';
import 'yaml.dart';

/// Backup = ZIP with data.json (all tables) + files/<stored_name> (decrypted, so it is
/// portable between devices) + human-readable projects/<name>/project.yaml for every
/// project (even empty ones) and a manifest.yaml. With a passphrase the ZIP is sealed as
/// an .enbak file.
class Backup {
  /// One YAML document per live project (empty projects included), plus an index manifest.
  static List<(String, String)> _docs(Map<String, Object?> data) {
    final docs = <(String, String)>[for (final d in projectDocs(data)) (d.$2, d.$3)];
    int count(String t) => (data[t] as List?)?.length ?? 0;
    final live = ((data['cases'] as List?) ?? const [])
        .where((c) => ((c as Map)['deleted'] as int? ?? 0) == 0)
        .length;
    final manifest = yamlEncode({
      'format': 'expert-notices-backup',
      'version': 1,
      'exported_at': data['exported_at'],
      'projects': live,
      'counts': {
        'cases': count('cases'), 'notices': count('notices'), 'actions': count('actions'),
        'attachments': count('attachments'), 'payments': count('payments'),
        'notes': count('notes'), 'todos': count('todos'), 'templates': count('templates'),
      },
    });
    docs.insert(0, ('manifest.yaml', manifest));
    return docs;
  }

  static Future<File> export({String? passphrase}) async {
    final data = <String, Object?>{
      'format': 'expert-notices-backup',
      'version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      ...await AppDb.instance.snapshot(),
    };
    final arc = Archive();
    final jsonBytes = utf8.encode(jsonEncode(data));
    arc.addFile(ArchiveFile('data.json', jsonBytes.length, jsonBytes));
    for (final d in _docs(data)) {
      final bytes = utf8.encode(d.$2);
      arc.addFile(ArchiveFile(d.$1, bytes.length, bytes));
    }

    final added = <String>{};
    for (final a in (data['attachments'] as List).cast<DbRow>()) {
      final stored = a['stored_name'] as String;
      if (!added.add(stored) || !isSafeName(stored)) continue;
      if (await File(await attachmentPath(stored)).exists()) {
        final bytes = await readAttachment(stored);
        arc.addFile(ArchiveFile('files/$stored', bytes.length, bytes));
      }
    }
    var out = ZipEncoder().encode(arc);
    final encrypted = passphrase != null && passphrase.isNotEmpty;
    if (encrypted) out = await sealBackup(passphrase, out);

    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final file = File(p.join(tmp.path, 'expert-notices-$stamp.${encrypted ? 'enbak' : 'zip'}'));
    await file.writeAsBytes(out);
    return file;
  }

  /// Merges a backup (newest updated_at wins). Throws FormatException with message
  /// NEEDS_PASSPHRASE / WRONG_PASSPHRASE for encrypted backups. Returns rows changed.
  static Future<int> import(File f, {String? passphrase}) async {
    var bytes = await f.readAsBytes();
    if (isEncryptedBackup(bytes)) {
      if (passphrase == null || passphrase.isEmpty) {
        throw const FormatException('NEEDS_PASSPHRASE');
      }
      bytes = await openBackup(passphrase, bytes);
    }
    final arc = ZipDecoder().decodeBytes(bytes);
    final dataFile = arc.findFile('data.json');
    if (dataFile == null) throw const FormatException('data.json not found');
    final data = jsonDecode(utf8.decode(dataFile.content as List<int>)) as Map<String, dynamic>;
    if (data['format'] != 'expert-notices-backup') {
      throw const FormatException('Not a Moxarea backup');
    }
    final changed = await AppDb.instance.mergeSnapshot(data);
    for (final f in arc.files) {
      if (!f.isFile || !f.name.startsWith('files/')) continue;
      final base = p.basename(f.name);
      if (isSafeName(base)) await writePlain(base, f.content as List<int>);
    }
    try {
      await writeProjectDocs();
    } catch (_) {}
    return changed;
  }

  /// Sync file = the same tables as a backup, but plain JSON with no attachments
  /// and no encryption. For sneaker-net transfer (same envelope the desktop app
  /// writes). Newest updated_at wins on import - it is NOT a backup.
  static Future<File> exportSyncFile() async {
    String? lic;
    try {
      final lf = await LicenseStore.instance.licenseFile();
      if (await lf.exists()) lic = await lf.readAsString();
    } catch (_) {}
    final data = <String, Object?>{
      'format': 'moxarea-sync',
      'version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'tables': await AppDb.instance.snapshot(),
      if (lic != null) 'license': lic,
    };
    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final file = File(p.join(tmp.path, 'moxarea-sync-$stamp.moxasync'));
    await file.writeAsString(jsonEncode(data));
    return file;
  }

  /// Imports a sync file (or a bare tables object). Returns rows changed.
  static Future<int> importSyncFile(File f) async {
    final data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    final tables = (data['tables'] as Map<String, dynamic>?) ?? data;
    if (data['format'] != null && data['format'] != 'moxarea-sync' && data['tables'] == null) {
      throw const FormatException('BAD_SYNC_FILE');
    }
    final changed = await AppDb.instance.mergeSnapshot(tables);
    final lic = data['license'];
    if (lic is String && lic.isNotEmpty) {
      try {
        final lf = await LicenseStore.instance.licenseFile();
        await lf.writeAsString(lic);
      } catch (_) {}
    }
    return changed;
  }
}
