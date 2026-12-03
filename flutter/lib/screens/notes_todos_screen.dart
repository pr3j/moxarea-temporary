import 'package:flutter/material.dart';
import '../db.dart';
import '../util.dart';
import '../widgets.dart';
import '../i18n.dart';

/// Multiline note editor. Saves to `notes` (caseId == null -> universal note).
Future<bool> showNoteEditor(BuildContext context, {String? caseId, DbRow? existing}) async {
  final ctl = TextEditingController(text: (existing?['body'] as String?) ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(existing == null ? tr('یادداشت جدید') : tr('ویرایش یادداشت')),
      content: TextField(
        controller: ctl,
        maxLines: 6,
        autofocus: true,
        decoration: InputDecoration(hintText: tr('یادداشت جدید…'), border: OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ذخیره'))),
      ],
    ),
  );
  if (ok != true) return false;
  final body = ctl.text.trim();
  if (body.isEmpty) return false;
  await AppDb.instance.save(
    'notes',
    {'case_id': existing?['case_id'] ?? caseId, 'body': body},
    id: existing?['id'] as String?,
  );
  return true;
}

/// Single-line to-do editor. Saves to `todos` (caseId == null -> universal to-do).
Future<bool> showTodoEditor(BuildContext context, {String? caseId, DbRow? existing}) async {
  final ctl = TextEditingController(text: (existing?['text'] as String?) ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(existing == null ? tr('کار جدید') : tr('ویرایش کار')),
      content: TextField(
        controller: ctl,
        autofocus: true,
        decoration: InputDecoration(hintText: tr('کار جدید…'), border: OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ذخیره'))),
      ],
    ),
  );
  if (ok != true) return false;
  final text = ctl.text.trim();
  if (text.isEmpty) return false;
  await AppDb.instance.save(
    'todos',
    {'case_id': existing?['case_id'] ?? caseId, 'text': text, 'done': existing?['done'] ?? 0},
    id: existing?['id'] as String?,
  );
  return true;
}

String _stamp(DbRow r) {
  final raw = (r['updated_at'] ?? r['created_at']) as String?;
  return raw == null || raw.length < 10 ? '' : isoToJalali(raw.substring(0, 10));
}

/// Universal (caseId == null) or per-case notes + to-dos.
class NotesTodosScreen extends StatefulWidget {
  final String? caseId;
  final int initialTab;
  const NotesTodosScreen({super.key, this.caseId, this.initialTab = 0});

  @override
  State<NotesTodosScreen> createState() => _NotesTodosScreenState();
}

class _NotesTodosScreenState extends State<NotesTodosScreen> {
  final _db = AppDb.instance;
  List<DbRow> _notes = [], _todos = [];
  final _todoCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _todoCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final n = await _db.scoped('notes', widget.caseId);
    final t = await _db.scoped('todos', widget.caseId);
    if (!mounted) return;
    setState(() {
      _notes = n;
      _todos = t;
    });
  }

  Future<void> _addNote() async {
    if (await showNoteEditor(context, caseId: widget.caseId)) _load();
  }

  Future<void> _addTodo() async {
    final s = _todoCtl.text.trim();
    if (s.isEmpty) return;
    _todoCtl.clear();
    await _db.save('todos', {'case_id': widget.caseId, 'text': s, 'done': 0});
    _load();
  }

  Future<void> _remove(String table, String id, String what) async {
    if (await confirm(context, tr('حذف {what}؟', {'what': what}))) {
      await _db.remove(table, id);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.caseId == null ? tr('یادداشت‌ها و کارها') : tr('یادداشت و کارهای پرونده')),
          bottom: TabBar(tabs: [Tab(text: tr('یادداشت‌ها')), Tab(text: tr('کارها'))]),
        ),
        body: TabBarView(children: [_notesTab(), _todosTab()]),
      ),
    );
  }

  Widget _notesTab() => ListView(
        padding: EdgeInsets.all(8),
        children: [
          Padding(
            padding: EdgeInsets.all(8),
            child: OutlinedButton.icon(
              onPressed: _addNote,
              icon: Icon(Icons.note_add_outlined),
              label: Text(tr('افزودن یادداشت')),
            ),
          ),
          if (_notes.isEmpty)
            Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text(tr('یادداشتی ثبت نشده'), style: TextStyle(color: Colors.grey))),
            ),
          for (final n in _notes)
            Card(
              child: ListTile(
                title: Text((n['body'] as String?) ?? ''),
                subtitle: Text(_stamp(n)),
                onTap: () async {
                  if (await showNoteEditor(context, caseId: widget.caseId, existing: n)) _load();
                },
                onLongPress: () => _remove('notes', n['id'] as String, tr('این یادداشت')),
              ),
            ),
        ],
      );

  Widget _todosTab() {
    final done = _todos.where((t) => ((t['done'] as int?) ?? 0) == 1).length;
    return ListView(
      padding: EdgeInsets.all(8),
      children: [
        Padding(
          padding: EdgeInsets.all(8),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _todoCtl,
                decoration: InputDecoration(hintText: tr('کار جدید…'), border: OutlineInputBorder()),
                onSubmitted: (_) => _addTodo(),
              ),
            ),
            SizedBox(width: 8),
            FilledButton(onPressed: _addTodo, child: Text(tr('افزودن'))),
          ]),
        ),
        if (_todos.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text(tr('{done} از {total} انجام شد', {
              'done': toFaDigits('$done'),
              'total': toFaDigits('${_todos.length}'),
            }), style: TextStyle(color: Colors.grey)),
          ),
        if (_todos.isEmpty)
          Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text(tr('کاری ثبت نشده'), style: TextStyle(color: Colors.grey))),
          ),
        for (final t in _todos)
          ListTile(
            leading: Checkbox(
              value: ((t['done'] as int?) ?? 0) == 1,
              onChanged: (v) async {
                await _db.save('todos', {'done': v == true ? 1 : 0}, id: t['id'] as String);
                _load();
              },
            ),
            title: Text(
              (t['text'] as String?) ?? '',
              style: TextStyle(decoration: ((t['done'] as int?) ?? 0) == 1 ? TextDecoration.lineThrough : null),
            ),
            onTap: () async {
              if (await showTodoEditor(context, caseId: widget.caseId, existing: t)) _load();
            },
            onLongPress: () => _remove('todos', t['id'] as String, tr('این کار')),
            trailing: IconButton(
              icon: Icon(Icons.delete_outline),
              tooltip: tr('حذف'),
              onPressed: () => _remove('todos', t['id'] as String, tr('این کار')),
            ),
          ),
      ],
    );
  }
}
