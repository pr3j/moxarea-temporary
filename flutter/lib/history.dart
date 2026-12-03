import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'storage.dart';

/// Per-case activity log (`history/<case_id>.log`), mirroring the desktop app.
/// Each line on disk is compact JSON with English keys - the technical log -
/// and the UI turns it into a friendly sentence in the user's language. The
/// file is sealed with the vault key because it mentions the case's parties.
Future<Directory> _historyDir() async {
  final base = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(base.path, 'history'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

bool _safeId(String s) =>
    s.isNotEmpty && !s.contains('/') && !s.contains('\\') && !s.contains('..');

Future<File> _file(String caseId) async =>
    File(p.join((await _historyDir()).path, '$caseId.log'));

/// Appends one structured event; failures are silent (history must never block the app).
Future<void> appendEvent(
  String caseId,
  String kind, {
  String table = '',
  String id = '',
  String label = '',
  String name = '',
}) async {
  if (!_safeId(caseId)) return;
  try {
    final f = await _file(caseId);
    var text = await f.exists() ? await readInfoText(f) : '';
    if (text.isNotEmpty && !text.endsWith('\n')) text += '\n';
    text += jsonEncode({
      'at': DateTime.now().toUtc().toIso8601String(),
      'kind': kind,
      'table': table,
      'id': id,
      'label': label,
      'name': name,
    });
    text += '\n';
    await writeInfoFile(f, text);
  } catch (_) {}
}

/// The whole log as decrypted technical text, newest first, capped at 2000 lines.
Future<String> readHistory(String caseId) async {
  if (!_safeId(caseId)) return '';
  try {
    final f = await _file(caseId);
    if (!await f.exists()) return '';
    final lines = const LineSplitter().convert(await readInfoText(f));
    return lines.reversed.take(2000).join('\n');
  } catch (_) {
    return '';
  }
}

/// The same log as structured events (newest first) for the friendly view.
Future<List<Map<String, dynamic>>> readHistoryEvents(String caseId) async {
  if (!_safeId(caseId)) return const [];
  try {
    final f = await _file(caseId);
    if (!await f.exists()) return const [];
    final lines = const LineSplitter().convert(await readInfoText(f));
    return lines.reversed
        .take(2000)
        .where((l) => l.trim().isNotEmpty)
        .map((l) {
          try {
            final v = jsonDecode(l);
            if (v is Map && v['kind'] != null) return Map<String, dynamic>.from(v);
          } catch (_) {}
          return <String, dynamic>{'kind': 'legacy', 'text': l};
        })
        .toList();
  } catch (_) {
    return const [];
  }
}
