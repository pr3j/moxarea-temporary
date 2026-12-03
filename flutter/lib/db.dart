import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'history.dart';
import 'storage.dart';

typedef DbRow = Map<String, Object?>;

const syncTables = ['cases', 'notices', 'actions', 'attachments', 'payments', 'templates', 'notes', 'todos'];

/// Column whitelist per table (also filters rows arriving from backups or the desktop).
const tableColumns = <String, List<String>>{
  'cases': [
    'id', 'archive_no', 'branch', 'notified_on', 'duty', 'description', 'expert_type',
    'expert_names', 'parties', 'party_contacts', 'phone', 'location', 'fee_status', 'status',
    'branch_of', 'duties', 'pinned', 'pin_order', 'created_at', 'updated_at', 'deleted'
  ],
  'notices': [
    'id', 'case_id', 'kind', 'received_on', 'due_on', 'urgent', 'text', 'done',
    'created_at', 'updated_at', 'deleted'
  ],
  'actions': [
    'id', 'case_id', 'kind', 'done_on', 'note', 'result', 'created_at', 'updated_at', 'deleted'
  ],
  'attachments': [
    'id', 'case_id', 'notice_id', 'action_id', 'file_name', 'stored_name',
    'created_at', 'updated_at', 'deleted'
  ],
  'payments': [
    'id', 'case_id', 'amount', 'paid_on', 'destination', 'note', 'created_at', 'updated_at', 'deleted'
  ],
  'templates': [
    'id', 'name', 'kind', 'body', 'is_default', 'created_at', 'updated_at', 'deleted'
  ],
  'notes': [
    'id', 'case_id', 'body', 'created_at', 'updated_at', 'deleted'
  ],
  'todos': [
    'id', 'case_id', 'text', 'done', 'created_at', 'updated_at', 'deleted'
  ],
};

// Keep in sync with docs/schema.sql
const _schema = <String>[
  '''CREATE TABLE cases (
    id TEXT PRIMARY KEY, archive_no TEXT NOT NULL, branch TEXT NOT NULL,
    notified_on TEXT NOT NULL, duty TEXT, description TEXT,
    expert_type TEXT NOT NULL DEFAULT 'single',
    expert_names TEXT NOT NULL DEFAULT '[]',
    parties TEXT, party_contacts TEXT NOT NULL DEFAULT '[]', phone TEXT, location TEXT,
    fee_status TEXT NOT NULL DEFAULT 'unpaid', status TEXT NOT NULL DEFAULT 'open',
    branch_of TEXT, duties TEXT NOT NULL DEFAULT '[]',
    pinned INTEGER NOT NULL DEFAULT 0, pin_order INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE notices (
    id TEXT PRIMARY KEY, case_id TEXT NOT NULL, kind TEXT NOT NULL,
    received_on TEXT NOT NULL, due_on TEXT, urgent INTEGER NOT NULL DEFAULT 0, text TEXT,
    done INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE actions (
    id TEXT PRIMARY KEY, case_id TEXT NOT NULL, kind TEXT NOT NULL,
    done_on TEXT NOT NULL, note TEXT, result TEXT,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE attachments (
    id TEXT PRIMARY KEY, case_id TEXT NOT NULL, notice_id TEXT, action_id TEXT,
    file_name TEXT NOT NULL, stored_name TEXT NOT NULL,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE payments (
    id TEXT PRIMARY KEY, case_id TEXT NOT NULL,
    amount TEXT NOT NULL, paid_on TEXT, destination TEXT, note TEXT,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE templates (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, body TEXT NOT NULL,
    is_default INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE notes (
    id TEXT PRIMARY KEY, case_id TEXT, body TEXT NOT NULL,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE todos (
    id TEXT PRIMARY KEY, case_id TEXT, text TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''',
  'CREATE INDEX idx_notices_case ON notices(case_id)',
  'CREATE INDEX idx_actions_case ON actions(case_id)',
  'CREATE INDEX idx_attach_case ON attachments(case_id)',
  'CREATE INDEX idx_attach_action ON attachments(action_id)',
  'CREATE INDEX idx_payments_case ON payments(case_id)',
  'CREATE INDEX idx_templates_kind ON templates(kind, is_default)',
  'CREATE INDEX idx_notes_case ON notes(case_id)',
  'CREATE INDEX idx_todos_case ON todos(case_id)',
];

String _isoDate(DateTime d) => d.toIso8601String().substring(0, 10);

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();
  Database? _db;

  Future<Database> get db async => _db ??= await _open();

  /// Random 256-bit database key, generated once and kept in the Android Keystore /
  /// iOS Keychain (never written to the database folder or to backups).
  Future<String> _dbKey() async {
    const storage = FlutterSecureStorage();
    var key = await storage.read(key: 'db_key');
    if (key == null) {
      final r = Random.secure();
      key = base64UrlEncode(List<int>.generate(32, (_) => r.nextInt(256)));
      await storage.write(key: 'db_key', value: key);
    }
    return key;
  }

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    return openDatabase(
      p.join(dir, 'expert_notices.db'),
      password: await _dbKey(),
      version: 7,
      onCreate: (d, _) async {
        for (final s in _schema) {
          await d.execute(s);
        }
      },
      onUpgrade: (d, oldVersion, _) async {
        if (oldVersion < 2) await d.execute('ALTER TABLE notices ADD COLUMN due_on TEXT');
        if (oldVersion < 3) {
          await d.execute("ALTER TABLE cases ADD COLUMN expert_names TEXT NOT NULL DEFAULT '[]'");
          await d.execute('ALTER TABLE cases ADD COLUMN phone TEXT');
          await d.execute('ALTER TABLE cases ADD COLUMN branch_of TEXT');
          await d.execute('ALTER TABLE attachments ADD COLUMN action_id TEXT');
          await d.execute('''CREATE TABLE payments (
            id TEXT PRIMARY KEY, case_id TEXT NOT NULL,
            amount TEXT NOT NULL, paid_on TEXT, note TEXT,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''');
          await d.execute('''CREATE TABLE templates (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, body TEXT NOT NULL,
            is_default INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''');
          await d.execute('CREATE INDEX idx_attach_action ON attachments(action_id)');
          await d.execute('CREATE INDEX idx_payments_case ON payments(case_id)');
          await d.execute('CREATE INDEX idx_templates_kind ON templates(kind, is_default)');
        }
        if (oldVersion < 4) {
          await d.execute('''CREATE TABLE notes (
            id TEXT PRIMARY KEY, case_id TEXT, body TEXT NOT NULL,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''');
          await d.execute('''CREATE TABLE todos (
            id TEXT PRIMARY KEY, case_id TEXT, text TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''');
          await d.execute('CREATE INDEX idx_notes_case ON notes(case_id)');
          await d.execute('CREATE INDEX idx_todos_case ON todos(case_id)');
        }
        if (oldVersion < 5) {
          await d.execute("ALTER TABLE cases ADD COLUMN party_contacts TEXT NOT NULL DEFAULT '[]'");
        }
        if (oldVersion < 6) {
          await d.execute("ALTER TABLE cases ADD COLUMN duties TEXT NOT NULL DEFAULT '[]'");
          await d.execute('ALTER TABLE payments ADD COLUMN destination TEXT');
        }
        if (oldVersion < 7) {
          await d.execute('ALTER TABLE cases ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0');
          await d.execute('ALTER TABLE cases ADD COLUMN pin_order INTEGER NOT NULL DEFAULT 0');
        }
      },
    );
  }

  String _now() => DateTime.now().toUtc().toIso8601String();

  /// Which case a row belongs to (for the history log), mirroring the desktop.
  Future<String?> _ownerCase(String table, String id) async {
    if (table == 'cases') return id;
    if (!['notices', 'actions', 'attachments', 'payments', 'notes', 'todos'].contains(table)) return null;
    final d = await db;
    final r = await d.query(table, columns: ['case_id'], where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : r.first['case_id'] as String?;
  }

  /// Insert (id == null) or update. Returns the row id.
  Future<String> save(String table, DbRow values, {String? id}) async {
    final d = await db;
    final now = _now();
    if (id == null) {
      final newId = const Uuid().v4();
      await d.insert(table, {
        ...values,
        'id': newId,
        'created_at': now,
        'updated_at': now,
        'deleted': 0,
      });
      final owner = await _ownerCase(table, newId);
      if (owner != null) {
        final kind = table == 'attachments'
            ? 'attach'
            : table == 'cases' && (values.containsKey('branch_of') || values.containsKey('duties'))
                ? 'supplement'
                : 'create';
        await appendEvent(owner, kind,
            table: table,
            id: newId,
            label: '${values['archive_no'] ?? ''}',
            name: '${values['file_name'] ?? ''}');
        await _writeDocs(owner);
      }
      return newId;
    }
    await d.update(table, {...values, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    final owner = await _ownerCase(table, id);
    if (owner != null) {
      await appendEvent(owner, 'save',
          table: table,
          id: id,
          label: '${values['archive_no'] ?? ''}',
          name: '${values['file_name'] ?? ''}');
      await _writeDocs(owner);
    }
    return id;
  }

  /// Keeps the case's own folder document (`project.yaml`) in sync, best-effort.
  Future<void> _writeDocs(String caseId) async {
    try {
      await writeProjectDocs(forCase: caseId);
    } catch (_) {}
  }

  Future<void> remove(String table, String id) async {
    final d = await db;
    await d.update(table, {'deleted': 1, 'updated_at': _now()}, where: 'id = ?', whereArgs: [id]);
    final owner = await _ownerCase(table, id);
    if (owner != null) {
      await appendEvent(owner, 'remove', table: table, id: id);
      await _writeDocs(owner);
    }
  }

  Future<void> removeCase(String id) async {
    final d = await db;
    for (final t in ['notices', 'actions', 'attachments', 'payments', 'notes', 'todos']) {
      await d.update(t, {'deleted': 1, 'updated_at': _now()},
          where: 'case_id = ?', whereArgs: [id]);
    }
    await d.update('cases', {'deleted': 1, 'updated_at': _now()}, where: 'id = ?', whereArgs: [id]);
    await appendEvent(id, 'remove', table: 'cases', id: id);
    try {
      await writeProjectDocs();
    } catch (_) {}
  }

  /// Live cases with counters. overdue_count = open notices past due_on;
  /// due_soon = open notices due within 3 days.
  Future<List<DbRow>> caseRows() async {
    final d = await db;
    final today = _isoDate(DateTime.now());
    final soon = _isoDate(DateTime.now().add(const Duration(days: 3)));
    return d.rawQuery('''
      SELECT c.*,
        (SELECT COUNT(*) FROM notices n WHERE n.case_id = c.id AND n.deleted = 0) AS notice_count,
        (SELECT COUNT(*) FROM notices n WHERE n.case_id = c.id AND n.deleted = 0
            AND n.urgent = 1 AND n.done = 0) AS urgent_open,
        (SELECT COUNT(*) FROM notices n WHERE n.case_id = c.id AND n.deleted = 0 AND n.done = 0
            AND n.due_on IS NOT NULL AND n.due_on <> '' AND n.due_on < ?) AS overdue_count,
        (SELECT COUNT(*) FROM notices n WHERE n.case_id = c.id AND n.deleted = 0 AND n.done = 0
            AND n.due_on IS NOT NULL AND n.due_on <> '' AND n.due_on >= ? AND n.due_on <= ?) AS due_soon,
        (SELECT COUNT(*) FROM actions a WHERE a.case_id = c.id AND a.deleted = 0) AS action_count,
        (SELECT COUNT(*) FROM actions a WHERE a.case_id = c.id AND a.deleted = 0
            AND a.kind = 'visit') AS visit_count,
        (CASE WHEN (c.branch_of IS NOT NULL AND c.branch_of <> '')
            OR (c.duties IS NOT NULL AND c.duties <> '' AND c.duties <> '[]')
            THEN 1 ELSE 0 END) AS supplementary_count,
        (SELECT COUNT(*) FROM payments p WHERE p.case_id = c.id AND p.deleted = 0) AS payment_count,
        (SELECT COUNT(*) FROM cases k WHERE k.branch_of = c.id AND k.deleted = 0) AS branch_count,
        ((SELECT COALESCE(GROUP_CONCAT(COALESCE(n.text, ''), ' '), '') FROM notices n
            WHERE n.case_id = c.id AND n.deleted = 0)
          || ' ' ||
         (SELECT COALESCE(GROUP_CONCAT(COALESCE(a.note, '') || ' ' || COALESCE(a.result, ''), ' '), '')
            FROM actions a WHERE a.case_id = c.id AND a.deleted = 0)) AS search_text
      FROM cases c WHERE c.deleted = 0
      ORDER BY c.pinned DESC, c.pin_order ASC, urgent_open DESC, overdue_count DESC, c.status ASC, c.notified_on DESC
    ''', [today, today, soon]);
  }

  /// Pin/unpin a case. Pinning appends it after the current pinned block
  /// (pin_order = max + 1), like the desktop.
  Future<void> setCasePinned(String id, bool pinned) async {
    final d = await db;
    if (pinned) {
      final r = await d
          .rawQuery('SELECT COALESCE(MAX(pin_order), 0) FROM cases WHERE pinned = 1 AND deleted = 0');
      final max = (r.first.values.first as num?)?.toInt() ?? 0;
      await d.update('cases', {'pinned': 1, 'pin_order': max + 1, 'updated_at': _now()},
          where: 'id = ?', whereArgs: [id]);
    } else {
      await d.update('cases', {'pinned': 0, 'pin_order': 0, 'updated_at': _now()},
          where: 'id = ?', whereArgs: [id]);
    }
  }

  /// Persists a manual drag order for the pinned block (ids in display order).
  Future<void> reorderPinned(List<String> orderedIds) async {
    final d = await db;
    final now = _now();
    final batch = d.batch();
    for (var i = 0; i < orderedIds.length; i++) {
      batch.update('cases', {'pin_order': i + 1, 'updated_at': now},
          where: 'id = ? AND pinned = 1', whereArgs: [orderedIds[i]]);
    }
    await batch.commit(noResult: true);
  }

  Future<DbRow?> getCase(String id) async {
    final d = await db;
    final r = await d.rawQuery(
      '''SELECT c.*,
        (SELECT COUNT(*) FROM cases k WHERE k.branch_of = c.id AND k.deleted = 0) AS branch_count
      FROM cases c WHERE c.id = ? AND c.deleted = 0''',
      [id],
    );
    return r.isEmpty ? null : r.first;
  }

  Future<List<DbRow>> children(String table, String caseId, String orderBy) async {
    final d = await db;
    return d.query(table,
        where: 'case_id = ? AND deleted = 0', whereArgs: [caseId], orderBy: orderBy);
  }

  /// Universal rows (`case_id IS NULL`) plus, when a case id is given, that
  /// case's rows. Used for notes and to-dos in both scopes.
  Future<List<DbRow>> scoped(String table, String? caseId) async {
    final d = await db;
    if (caseId == null) {
      return d.query(table, where: 'deleted = 0 AND case_id IS NULL', orderBy: 'created_at DESC');
    }
    return d.query(table,
        where: 'deleted = 0 AND (case_id IS NULL OR case_id = ?)',
        whereArgs: [caseId],
        orderBy: 'created_at DESC');
  }

  /// Text templates (all kinds, or one kind), default first.
  Future<List<DbRow>> templates({String? kind}) async {
    final d = await db;
    return d.query('templates',
        where: kind == null ? 'deleted = 0' : 'kind = ? AND deleted = 0',
        whereArgs: kind == null ? null : [kind],
        orderBy: 'is_default DESC, name ASC');
  }

  /// Makes one template the default for its kind (at most one default per kind).
  Future<void> setDefaultTemplate(String id, bool isDefault) async {
    final d = await db;
    final now = _now();
    final r = await d.query('templates',
        columns: ['kind'], where: 'id = ? AND deleted = 0', whereArgs: [id]);
    if (r.isEmpty) return;
    final kind = r.first['kind'] as String;
    await d.transaction((txn) async {
      await txn.update('templates', {'is_default': 0, 'updated_at': now},
          where: 'kind = ? AND deleted = 0', whereArgs: [kind]);
      if (isDefault) {
        await txn.update('templates', {'is_default': 1, 'updated_at': now},
            where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  /// Every row (including soft-deleted) of every synced table.
  Future<Map<String, Object?>> snapshot() async {
    final d = await db;
    final out = <String, Object?>{};
    for (final t in syncTables) {
      out[t] = await d.query(t);
    }
    return out;
  }

  /// Deletes the encrypted database, every attachment, the generated project
  /// documents, imported fonts and all secrets in the Keystore/Keychain.
  /// Mirrors the desktop's «حذف همه‌چیز».
  Future<void> deleteEverything() async {
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
    try {
      final dbPath = p.join(await getDatabasesPath(), 'expert_notices.db');
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        final f = File('$dbPath$suffix');
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    try {
      final base = await getApplicationDocumentsDirectory();
      for (final name in ['attachments', 'projects', 'history', 'fonts']) {
        final dir = Directory(p.join(base.path, name));
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    } catch (_) {}
    const secure = FlutterSecureStorage();
    for (final key in ['db_key', 'file_key', 'auth_methods_v2']) {
      try {
        await secure.delete(key: key);
      } catch (_) {}
    }
    try {
      await wipeViewDir();
    } catch (_) {}
  }

  /// Merges a snapshot atomically: newest updated_at wins per row. Returns rows changed.
  Future<int> mergeSnapshot(Map<String, dynamic> data) async {
    final d = await db;
    var changed = 0;
    await d.transaction((txn) async {
      for (final t in syncTables) {
        final cols = tableColumns[t]!;
        for (final raw in (data[t] as List? ?? const [])) {
          final src = Map<String, Object?>.from(raw as Map);
          final id = src['id'] as String?;
          if (id == null) throw const FormatException('row without id');
          final row = <String, Object?>{
            for (final c in cols)
              if (src.containsKey(c)) c: src[c]
          };
          final existing =
              await txn.query(t, columns: ['updated_at'], where: 'id = ?', whereArgs: [id]);
          final incoming = (src['updated_at'] as String?) ?? '';
          if (existing.isEmpty) {
            await txn.insert(t, row);
            changed++;
          } else if (incoming.compareTo(existing.first['updated_at'] as String) > 0) {
            await txn.update(t, row, where: 'id = ?', whereArgs: [id]);
            changed++;
          }
        }
      }
    });
    return changed;
  }
}
