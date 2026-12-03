import 'package:flutter/material.dart';
import '../db.dart';
import '../labels.dart';
import '../widgets.dart';
import '../i18n.dart';

/// Manage saved text templates («قالب‌های متن») used by the template buttons
/// in case/notice/action forms. One default per kind.
class TemplatesScreen extends StatefulWidget {
  const TemplatesScreen({super.key});
  @override
  State<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends State<TemplatesScreen> {
  final _db = AppDb.instance;
  List<DbRow> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await _db.templates();
    if (!mounted) return;
    setState(() {
      _rows = r;
      _loading = false;
    });
  }

  Future<void> _edit([DbRow? t]) async {
    var kind = (t?['kind'] as String?) ?? 'opinion';
    final name = TextEditingController(text: (t?['name'] as String?) ?? '');
    final body = TextEditingController(text: (t?['body'] as String?) ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(t == null ? tr('قالب جدید') : tr('ویرایش قالب')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: name,
                decoration: InputDecoration(labelText: tr('نام قالب'), border: OutlineInputBorder()),
              ),
              SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: kind,
                decoration: InputDecoration(labelText: tr('کاربرد قالب'), border: OutlineInputBorder()),
                items: [for (final e in templateKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setS(() => kind = v!),
              ),
              SizedBox(height: 12),
              TextField(
                controller: body,
                maxLines: 6,
                decoration: InputDecoration(labelText: tr('متن قالب'), border: OutlineInputBorder()),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ذخیره'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (name.text.trim().isEmpty || body.text.trim().isEmpty) return;
    await _db.save(
      'templates',
      {
        'name': name.text.trim(),
        'kind': kind,
        'body': body.text.trim(),
        'is_default': t?['is_default'] ?? 0,
      },
      id: t?['id'] as String?,
    );
    _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('قالب‌های متن'))),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _edit(),
          icon: Icon(Icons.add),
          label: Text(tr('قالب جدید')),
        ),
        body: _loading
            ? Center(child: CircularProgressIndicator())
            : _rows.isEmpty
                ? Center(child: Text(tr('موردی ثبت نشده')))
                : ListView(
                    padding: EdgeInsets.only(bottom: 88),
                    children: [
                      for (final t in _rows)
                        ListTile(
                          leading: IconButton(
                            icon: Icon(((t['is_default'] as int?) ?? 0) == 1
                                ? Icons.star
                                : Icons.star_border),
                            tooltip: tr('پیش‌فرض این کاربرد'),
                            onPressed: () async {
                              await _db.setDefaultTemplate(
                                  t['id'] as String, ((t['is_default'] as int?) ?? 0) == 0);
                              _load();
                            },
                          ),
                          title: Text(t['name'] as String? ?? ''),
                          subtitle: Text(
                            '${templateKinds[t['kind']] ?? ''}\n${(t['body'] as String? ?? '').split('\n').first}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          isThreeLine: true,
                          onTap: () => _edit(t),
                          onLongPress: () async {
                            if (await confirm(context, tr('حذف {what}؟', {'what': tr('این قالب')}))) {
                              await _db.remove('templates', t['id'] as String);
                              _load();
                            }
                          },
                        ),
                    ],
                  ),
      );
}
