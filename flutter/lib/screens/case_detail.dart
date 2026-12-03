import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../db.dart';
import '../docx_templates.dart';
import '../history.dart';
import '../history_view.dart';
import '../labels.dart';
import '../settings.dart';
import '../storage.dart';
import '../util.dart';
import '../widgets.dart';
import 'case_form.dart';
import 'notes_todos_screen.dart';
import '../report_export.dart';
import '../i18n.dart';

class CaseDetailScreen extends StatefulWidget {
  final String caseId;
  const CaseDetailScreen({super.key, required this.caseId});
  @override
  State<CaseDetailScreen> createState() => _CaseDetailScreenState();
}

class _CaseDetailScreenState extends State<CaseDetailScreen> {
  final _db = AppDb.instance;
  DbRow? _case;
  List<DbRow> _notices = [], _actions = [], _atts = [], _payments = [], _notes = [], _todos = [];
  List<Map<String, dynamic>> _history = [];
  bool _showHistory = false;

  /// Image attachments, decoded once for the thumbnail of each list row.
  final Map<String, Uint8List> _thumbs = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await _db.getCase(widget.caseId);
    final n = await _db.children('notices', widget.caseId, 'received_on DESC');
    final a = await _db.children('actions', widget.caseId, 'done_on DESC');
    final f = await _db.children('attachments', widget.caseId, 'created_at DESC');
    final pay = await _db.children('payments', widget.caseId, 'created_at DESC');
    final nt = await _db.scoped('notes', widget.caseId);
    final td = await _db.scoped('todos', widget.caseId);
    final h = _showHistory ? await readHistoryEvents(widget.caseId) : const <Map<String, dynamic>>[];
    for (final f in f) {
      final name = f['file_name'] as String? ?? '';
      final stored = f['stored_name'] as String? ?? '';
      if (!_isImage(name) || stored.isEmpty || _thumbs.containsKey(stored)) continue;
      try {
        _thumbs[stored] = await readAttachment(stored);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _case = c;
      _notices = n;
      _actions = a;
      _atts = f;
      _payments = pay;
      _notes = nt;
      _todos = td;
      if (_showHistory) _history = h;
    });
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// A single separated label/value row for the case info panel.
  Widget _kv(String label, {String? value, Widget? child}) {
    final style = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: 13,
      height: 1.6,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 116, child: Text(label, style: style)),
          Expanded(child: child ?? Text(value ?? '', style: const TextStyle(height: 1.6))),
        ],
      ),
    );
  }

  // ---------- notices ----------
  Future<void> _editNotice([DbRow? n]) async {
    var kind = (n?['kind'] as String?) ?? 'reminder';
    var urgent = ((n?['urgent'] as int?) ?? 0) == 1;
    final date = TextEditingController(
        text: isoToJalali(n == null ? todayIso() : n['received_on'] as String?));
    final due = TextEditingController(text: isoToJalali(n?['due_on'] as String?));
    final text = TextEditingController(text: (n?['text'] as String?) ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(n == null ? tr('اخطار / ابلاغ جدید') : tr('ویرایش اخطار')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: kind,
                decoration: InputDecoration(labelText: tr('نوع اخطار')),
                items: [for (final e in noticeKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setS(() => kind = v!),
              ),
              SizedBox(height: 12),
              JalaliField(controller: date, label: tr('تاریخ دریافت'), required: false),
              SizedBox(height: 12),
              JalaliField(controller: due, label: tr('مهلت انجام (اختیاری)'), required: false),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('فوری (دادگاه خواسته زودتر انجام شود)')),
                value: urgent,
                activeColor: Colors.red,
                onChanged: (v) => setS(() => urgent = v),
              ),
              TextField(
                controller: text,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: tr('متن / توضیح'),
                  border: OutlineInputBorder(),
                  suffixIcon: TemplateMenu(kind: 'notice', controller: text),
                ),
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
    final iso = date.text.trim().isEmpty ? '' : jalaliToIso(date.text);
    if (iso == null) return _snack(tr('تاریخ نامعتبر است'));
    final dueText = due.text.trim();
    final dueIso = dueText.isEmpty ? null : jalaliToIso(dueText);
    if (dueText.isNotEmpty && dueIso == null) return _snack(tr('مهلت نامعتبر است'));
    await _db.save(
      'notices',
      {
        'case_id': widget.caseId,
        'kind': kind,
        'received_on': iso,
        'due_on': dueIso,
        'urgent': urgent ? 1 : 0,
        'text': text.text.trim(),
        'done': n?['done'] ?? 0,
      },
      id: n?['id'] as String?,
    );
    _load();
  }

  // ---------- actions ----------
  Future<void> _editAction([DbRow? a]) async {
    var kind = (a?['kind'] as String?) ?? 'visit';
    final date = TextEditingController(
        text: isoToJalali(a == null ? todayIso() : a['done_on'] as String?));
    final note = TextEditingController(text: (a?['note'] as String?) ?? '');
    final result = TextEditingController(text: (a?['result'] as String?) ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(a == null ? tr('اقدام جدید') : tr('ویرایش اقدام')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: kind,
                decoration: InputDecoration(labelText: tr('نوع اقدام')),
                items: [for (final e in actionKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setS(() => kind = v!),
              ),
              SizedBox(height: 12),
              JalaliField(controller: date, label: tr('تاریخ اقدام'), required: false),
              SizedBox(height: 12),
              TextField(
                controller: note,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: tr('یادداشت'),
                  border: OutlineInputBorder(),
                  suffixIcon: TemplateMenu(kind: 'action', controller: note),
                ),
              ),
              SizedBox(height: 12),
              TextField(
                controller: result,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: tr('نتیجه'),
                  border: OutlineInputBorder(),
                  suffixIcon: TemplateMenu(kind: 'result', controller: result),
                ),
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
    final iso = date.text.trim().isEmpty ? '' : jalaliToIso(date.text);
    if (iso == null) return _snack(tr('تاریخ نامعتبر است'));
    await _db.save(
      'actions',
      {
        'case_id': widget.caseId,
        'kind': kind,
        'done_on': iso,
        'note': note.text.trim(),
        'result': result.text.trim(),
      },
      id: a?['id'] as String?,
    );
    _load();
  }

  // ---------- payments ----------
  Future<void> _editPayment([DbRow? pay]) async {
    final amount = TextEditingController(text: (pay?['amount'] as String?) ?? '');
    final date = TextEditingController(text: isoToJalali(pay?['paid_on'] as String?));
    final note = TextEditingController(text: (pay?['note'] as String?) ?? '');
    var destination = (pay?['destination'] as String?) ?? 'kanoon';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(pay == null ? tr('پرداخت جدید') : tr('ویرایش پرداخت')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: amount,
                decoration: InputDecoration(
                    labelText: tr('مبلغ (ریال / تومان)'), border: OutlineInputBorder()),
              ),
              SizedBox(height: 12),
              JalaliField(controller: date, label: tr('تاریخ پرداخت (اختیاری)'), required: false),
              SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: destination,
                decoration: InputDecoration(labelText: tr('مقصد پرداخت'), border: OutlineInputBorder()),
                items: [
                  for (final e in paymentDestinations.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value))
                ],
                onChanged: (v) => setS(() => destination = v!),
              ),
              SizedBox(height: 12),
              TextField(
                controller: note,
                maxLines: 2,
                decoration: InputDecoration(labelText: tr('توضیح'), border: OutlineInputBorder()),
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
    final dateText = date.text.trim();
    final iso = dateText.isEmpty ? null : jalaliToIso(dateText);
    if (dateText.isNotEmpty && iso == null) return _snack(tr('تاریخ نامعتبر است'));
    await _db.save(
      'payments',
      {
        'case_id': widget.caseId,
        'amount': amount.text.trim(),
        'paid_on': iso,
        'destination': destination,
        'note': note.text.trim(),
      },
      id: pay?['id'] as String?,
    );
    _load();
  }

  // ---------- notes / todos ----------
  Future<void> _editNote([DbRow? note]) async {
    if (await showNoteEditor(context, caseId: widget.caseId, existing: note)) _load();
  }

  Future<void> _addTodo() async {
    if (await showTodoEditor(context, caseId: widget.caseId)) _load();
  }

  static String _stamp(DbRow r) {
    final raw = (r['updated_at'] ?? r['created_at']) as String?;
    return raw == null || raw.length < 10 ? '' : isoToJalali(raw.substring(0, 10));
  }

  // ---------- export ----------
  Future<void> _exportCase() async {
    final fmt = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(tr('خروجی این پرونده'), style: Theme.of(ctx).textTheme.titleMedium),
          ),
          ListTile(
            leading: Icon(Icons.picture_as_pdf),
            title: Text('PDF'),
            subtitle: Text(tr('از پنجره چاپ، Print to PDF را انتخاب کنید')),
            onTap: () => Navigator.pop(ctx, 'pdf'),
          ),
          ListTile(
            leading: Icon(Icons.table_chart_outlined),
            title: Text('Excel (xlsx)'),
            subtitle: Text(tr('جدول بخش‌بخش با قاب و راست‌چین')),
            onTap: () => Navigator.pop(ctx, 'xlsx'),
          ),
          ListTile(
            leading: Icon(Icons.description_outlined),
            title: Text('Word (docx)'),
            subtitle: Text(tr('گزارش کامل با فصل‌ها و جدول‌ها')),
            onTap: () => Navigator.pop(ctx, 'docx'),
          ),
          ListTile(
            leading: Icon(Icons.gavel_outlined),
            title: Text(tr('پیش‌نویس نظریه (Word)')),
            subtitle: Text(tr('نظریه طلایی: از نتیجه فوری تا امضا، با جدول‌های آماده')),
            onTap: () => Navigator.pop(ctx, 'opinion'),
          ),
          ListTile(
            leading: Icon(Icons.checklist_rtl),
            title: Text(tr('چک‌لیست بازدید (Word)')),
            subtitle: Text(tr('هشت مورد بازدید محلی، پیش‌پر از اطلاعات پرونده')),
            onTap: () => Navigator.pop(ctx, 'checklist'),
          ),
          ListTile(
            leading: Icon(Icons.article_outlined),
            title: Text('Markdown'),
            subtitle: Text(tr('یادداشت متنی پرونده')),
            onTap: () => Navigator.pop(ctx, 'md'),
          ),
          ListTile(
            leading: Icon(Icons.text_snippet_outlined),
            title: Text(tr('متن ساده')),
            subtitle: Text(tr('هر ردیف در یک خط')),
            onTap: () => Navigator.pop(ctx, 'txt'),
          ),
        ]),
      ),
    );
    if (fmt == null) return;
    try {
      final File f;
      switch (fmt) {
        case 'opinion':
          f = await writeOpinionDraft(widget.caseId);
        case 'checklist':
          f = await writeSiteChecklist(widget.caseId);
        case 'docx':
          f = await writeCaseReportDocx(widget.caseId);
        default:
          f = await writeCaseExport(widget.caseId, fmt);
      }
      await Share.shareXFiles([XFile(f.path)]);
    } catch (e) {
      _snack(tr('خطا: {e}', {'e': e}));
    }
  }

  // ---------- attachments ----------
  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles();
    for (final f in files) {
      if (f.path != null) await addAttachment(widget.caseId, File(f.path!), f.name);
    }
    _load();
  }

  Future<void> _takePhoto() async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera);
    if (x == null) return;
    await addAttachment(widget.caseId, File(x.path), x.name);
    _load();
  }

  static bool _isImage(String name) =>
      ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp'].contains(p.extension(name).toLowerCase());

  /// An overdue notice: not done and past its due date.
  static bool _isOverdue(DbRow n) {
    final due = (n['due_on'] as String?) ?? '';
    return ((n['done'] as int?) ?? 0) != 1 && due.isNotEmpty && due.compareTo(todayIso()) < 0;
  }

  /// Image attachments show a small preview; everything else gets a file icon.
  Widget _attachmentThumb(DbRow f) {
    final name = f['file_name'] as String? ?? '';
    if (!_isImage(name)) return Icon(Icons.insert_drive_file_outlined);
    final bytes = _thumbs[f['stored_name'] as String? ?? ''];
    if (bytes == null) return Icon(Icons.image_outlined);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.memory(bytes, width: 44, height: 44, fit: BoxFit.cover, gaplessPlayback: true),
    );
  }

  Future<void> _openAttachment(DbRow f) async {
    try {
      final tmp = await decryptToTemp(f['stored_name'] as String);
      await appendEvent(widget.caseId, 'download', name: '${f['file_name'] ?? ''}');
      if (_isImage(f['file_name'] as String? ?? '')) {
        if (!mounted) return;
        final no = toFaDigits('${_case?['archive_no'] ?? ''}');
        await showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Text(
                  '${f['file_name']}، ${tr('شماره بایگانی:')} $no',
                  textAlign: TextAlign.center,
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
              ),
              Flexible(child: InteractiveViewer(child: Image.file(tmp))),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton.icon(
                    onPressed: () => Share.shareXFiles([XFile(tmp.path)]),
                    icon: const Icon(Icons.share),
                    label: Text(tr('اشتراک‌گذاری')),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await OpenFilex.open(tmp.path);
                    },
                    icon: const Icon(Icons.open_in_new),
                    label: Text(tr('باز کردن با برنامه دیگر')),
                  ),
                ]),
              ),
            ]),
          ),
        );
      } else {
        await OpenFilex.open(tmp.path);
      }
    } catch (e) {
      _snack(tr('خطا: {e}', {'e': e}));
    }
  }

  Future<void> _shareAttachment(DbRow f) async {
    try {
      final tmp = await decryptToTemp(f['stored_name'] as String);
      await Share.shareXFiles([XFile(tmp.path)], text: f['file_name'] as String? ?? '');
    } catch (e) {
      _snack(tr('خطا: {e}', {'e': e}));
    }
  }

  Future<void> _delete(String table, String id, String what) async {
    if (await confirm(context, tr('حذف {what}؟', {'what': what}))) {
      await _db.remove(table, id);
      _load();
    }
  }

  /// The duty chain of a case: n=0 initial, n>0 supplementary; falls back to the legacy single duty.
  static List<Map<String, String>> _dutiesOf(DbRow c) {
    final out = <Map<String, String>>[];
    try {
      final v = jsonDecode((c['duties'] as String?) ?? '[]');
      if (v is List) {
        for (final x in v) {
          if (x is Map) {
            final t = (x['text'] ?? '').toString().trim();
            if (t.isNotEmpty) {
              out.add({'n': ((x['n'] ?? 0) as Object).toString(), 'text': t});
            }
          }
        }
      }
    } catch (_) {}
    if (out.isEmpty) {
      final d = ((c['duty'] as String?) ?? '').trim();
      if (d.isNotEmpty) out.add({'n': '0', 'text': d});
    }
    return out;
  }

  static bool _hasSupplementary(DbRow c) {
    final duties = (c['duties'] as String?) ?? '';
    return (duties.isNotEmpty && duties != '[]') ||
        ((c['branch_of'] as String?)?.isNotEmpty ?? false);
  }

  String _dutyLabel(String n, {required bool asInitial}) {
    final i = int.tryParse(n) ?? 0;
    if (i > 0) return tr('نظریه تکمیلی {n}:', {'n': toFaDigits('$i')});
    return asInitial ? tr('تکلیف کارشناسی اولیه:') : tr('تکلیف کارشناس:');
  }

  /// Records a supplementary opinion on the *same* case (no new case is created).
  Future<void> _addSupplementary() async {
    final c = _case;
    if (c == null) return;
    final chain = _dutiesOf(c);
    var nextNo = 1;
    for (final d in chain) {
      final i = int.tryParse(d['n'] ?? '0') ?? 0;
      if (i >= nextNo) nextNo = i + 1;
    }
    final body = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('نظریه تکمیلی')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                tr('این متن در همین پرونده ثبت می‌شود و پرونده جدیدی ساخته نمی‌شود.'),
                style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
              ),
            ),
            SizedBox(height: 12),
            for (final d in chain)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: TextEditingController(text: d['text']),
                  enabled: false,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: _dutyLabel(d['n'] ?? '0', asInitial: true),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            TextField(
              controller: body,
              maxLines: 4,
              autofocus: true,
              decoration: InputDecoration(
                labelText: _dutyLabel('$nextNo', asInitial: false),
                border: OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ذخیره'))),
        ],
      ),
    );
    if (ok != true) return;
    final text = body.text.trim();
    if (text.isEmpty) return;
    final next = <Map<String, Object?>>[
      for (final d in chain) {'n': int.tryParse(d['n'] ?? '0') ?? 0, 'text': d['text']},
      {'n': nextNo, 'text': text, 'at': todayIso()},
    ];
    await _db.save(
      'cases',
      {'duties': jsonEncode(next), 'duty': text, 'status': 'open'},
      id: widget.caseId,
    );
    _snack(tr('نظریه تکمیلی ثبت شد'));
    _load();
  }

  // ---------- build ----------
  @override
  Widget build(BuildContext context) {
    final c = _case;
    if (c == null) {
      return Scaffold(appBar: AppBar(), body: Center(child: CircularProgressIndicator()));
    }
    final done = c['status'] == 'done';
    final names = _parseNames(c['expert_names'] as String?);
    final archive = toFaDigits('${c['archive_no']}');
    final chain = _dutiesOf(c);
    final hasSup = _hasSupplementary(c);
    final payer = _contactsOf(c).map((x) => x.key).where((s) => s.isNotEmpty).join('، ');
    final partyText = _contactsOf(c)
        .map((x) => x.key.isEmpty ? x.value : (x.value.isEmpty ? x.key : '${x.key} - ${x.value}'))
        .where((s) => s.isNotEmpty)
        .join('\n');

    return Scaffold(
      appBar: AppBar(
        title: Text(caseTitle(c), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: Icon(Icons.ios_share),
            tooltip: tr('خروجی این پرونده'),
            onPressed: _exportCase,
          ),
          IconButton(
            icon: Icon(Icons.edit),
            onPressed: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => CaseFormScreen(existing: c)));
              _load();
            },
          ),
          // Secondary actions live in an overflow menu so the title still fits
          // on a phone; on the desktop header there is room for them all.
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'notes':
                  await Navigator.push(context,
                      MaterialPageRoute(builder: (_) => NotesTodosScreen(caseId: widget.caseId)));
                  _load();
                case 'sup':
                  await _addSupplementary();
                case 'delete':
                  if (await confirm(context, tr('این پرونده و همه اخطارها و اقدامات آن حذف شود؟'))) {
                    await _db.removeCase(widget.caseId);
                    if (context.mounted) Navigator.pop(context);
                  }
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'notes',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.sticky_note_2_outlined),
                  title: Text(tr('یادداشت و کارهای پرونده')),
                ),
              ),
              PopupMenuItem(
                value: 'sup',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.call_split),
                  title: Text(tr('نظریه تکمیلی')),
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_outline),
                  title: Text(tr('حذف پرونده')),
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(padding: EdgeInsets.all(12), children: [
        Card(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (hasSup)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.teal),
                    ),
                    child: Text(tr('نظریه تکمیلی'),
                        style: TextStyle(color: Colors.teal.shade800, fontSize: 12)),
                  ),
                ),
              _kv(tr('شماره بایگانی:'), value: archive.isEmpty ? '-' : archive),
              _kv(tr('شعبه:'), value: '${c['branch']}'),
              _kv(tr('تاریخ ابلاغ:'),
                  value: [
                    isoToJalali(c['notified_on'] as String?),
                    notifiedAgoLabel(c['notified_on'] as String?),
                  ].where((s) => s.isNotEmpty).join(' · ')),
              _kv(tr('نوع کارشناسی:'), value: expertTypes[c['expert_type']] ?? ''),
              if (names.isNotEmpty) _kv(tr('کارشناسان:'), value: names.join('، ')),
              if ((c['location'] as String?)?.isNotEmpty ?? false) _kv(tr('محل:'), value: c['location'] as String),
              if (partyText.isNotEmpty) _kv(tr('طرفین:'), value: partyText),
              for (final d in chain)
                _kv(_dutyLabel(d['n'] ?? '0', asInitial: hasSup), value: d['text']),
              if ((c['description'] as String?)?.isNotEmpty ?? false) _kv(tr('توضیحات:'), value: c['description'] as String),
              Divider(),
              DropdownButtonFormField<String>(
                value: c['fee_status'] as String?,
                decoration: InputDecoration(labelText: tr('دستمزد کارشناسی')),
                items: [for (final e in feeStatuses.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) async {
                  await _db.save('cases', {'fee_status': v}, id: widget.caseId);
                  _load();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('پرونده تمام شد (نظریه ارسال شد)')),
                value: done,
                onChanged: (v) async {
                  await _db.save('cases', {'status': v ? 'done' : 'open'}, id: widget.caseId);
                  _load();
                },
              ),
            ]),
          ),
        ),
        Section(
          title: tr('اخطارها و ابلاغ‌ها'),
          onAdd: () => _editNotice(),
          children: [
            for (final n in _notices)
              ListTile(
                leading: Icon(
                  ((n['urgent'] as int?) ?? 0) == 1 ? Icons.priority_high : Icons.description_outlined,
                  color: ((n['urgent'] as int?) ?? 0) == 1 ? Colors.red : null,
                ),
                title: Row(children: [
                  Expanded(
                    child: Text(
                      '${noticeKinds[n['kind']] ?? ''}${((n['urgent'] as int?) ?? 0) == 1 ? '  •  ${tr('فوری')}' : ''}',
                      style: TextStyle(
                        color: ((n['urgent'] as int?) ?? 0) == 1 ? Colors.red : null,
                        decoration: ((n['done'] as int?) ?? 0) == 1 ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                  if (_isOverdue(n))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppSettings.instance.color('warn').withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppSettings.instance.color('warn')),
                      ),
                      child: Text(tr('سررسید گذشته'),
                          style: TextStyle(
                              fontSize: 11, color: AppSettings.instance.color('warn'))),
                    ),
                ]),
                subtitle: Text([
                  isoToJalali(n['received_on'] as String?),
                  if ((n['due_on'] as String?)?.isNotEmpty ?? false)
                    tr('مهلت: {v}', {'v': isoToJalali(n['due_on'] as String?)}),
                  if ((n['text'] as String?)?.isNotEmpty ?? false) n['text'] as String,
                ].join('\n')),
                trailing: Checkbox(
                  value: ((n['done'] as int?) ?? 0) == 1,
                  onChanged: (v) async {
                    await _db.save('notices', {'done': v == true ? 1 : 0}, id: n['id'] as String);
                    _load();
                  },
                ),
                onTap: () => _editNotice(n),
                onLongPress: () => _delete('notices', n['id'] as String, tr('این اخطار')),
              ),
          ],
        ),
        Section(
          title: tr('اقدامات (ثبتی، استعلام، بازدید...)'),
          onAdd: () => _editAction(),
          children: [
            for (final a in _actions)
              ListTile(
                leading: Icon(Icons.check_circle_outline, color: Colors.green),
                title: Text(actionKinds[a['kind']] ?? ''),
                subtitle: Text([
                  isoToJalali(a['done_on'] as String?),
                  if ((a['note'] as String?)?.isNotEmpty ?? false) a['note'] as String,
                  if ((a['result'] as String?)?.isNotEmpty ?? false) tr('نتیجه: {v}', {'v': a['result']}),
                ].join('\n')),
                onTap: () => _editAction(a),
                onLongPress: () => _delete('actions', a['id'] as String, tr('این اقدام')),
              ),
          ],
        ),
        if (payer.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              tr('پرداخت‌کننده: {v}', {'v': payer}),
              style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor),
            ),
          ),
        Section(
          title: tr('پرداخت‌ها (دستمزد)'),
          onAdd: () => _editPayment(),
          children: [
            for (final pay in _payments)
              ListTile(
                leading: Icon(Icons.payments_outlined, color: Colors.deepPurple),
                title: Text(pay['amount'] as String? ?? ''),
                subtitle: Text([
                  if ((pay['paid_on'] as String?)?.isNotEmpty ?? false)
                    isoToJalali(pay['paid_on'] as String?),
                  tr('مقصد: {v}', {'v': paymentDestinations[pay['destination']] ?? '-'}),
                  if ((pay['note'] as String?)?.isNotEmpty ?? false) pay['note'] as String,
                ].join('\n')),
                onTap: () => _editPayment(pay),
                onLongPress: () => _delete('payments', pay['id'] as String, tr('این پرداخت')),
              ),
          ],
        ),
        Section(
          title: tr('یادداشت‌ها'),
          onAdd: () => _editNote(),
          children: [
            for (final nt in _notes)
              ListTile(
                leading: Icon(Icons.sticky_note_2_outlined, color: Colors.amber.shade800),
                title: Text((nt['body'] as String?) ?? ''),
                subtitle: Text(_stamp(nt)),
                onTap: () => _editNote(nt),
                onLongPress: () => _delete('notes', nt['id'] as String, tr('این یادداشت')),
              ),
          ],
        ),
        Section(
          title: tr('کارها'),
          onAdd: _addTodo,
          children: [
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
                  style: TextStyle(
                      decoration: ((t['done'] as int?) ?? 0) == 1 ? TextDecoration.lineThrough : null),
                ),
                onLongPress: () => _delete('todos', t['id'] as String, tr('این کار')),
              ),
          ],
        ),
        Section(
          title: tr('پیوست‌ها'),
          onAdd: () => showModalBottomSheet(
            context: context,
            builder: (ctx) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  leading: Icon(Icons.attach_file),
                  title: Text(tr('انتخاب فایل')),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickFiles();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.photo_camera),
                  title: Text(tr('عکس با دوربین')),
                  onTap: () {
                    Navigator.pop(ctx);
                    _takePhoto();
                  },
                ),
              ]),
            ),
          ),
          children: [
            for (final f in _atts)
              ListTile(
                leading: _attachmentThumb(f),
                title: Text(f['file_name'] as String),
                onTap: () => _openAttachment(f),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    icon: Icon(Icons.share_outlined),
                    tooltip: tr('اشتراک‌گذاری'),
                    onPressed: () => _shareAttachment(f),
                  ),
                  IconButton(
                    icon: Icon(Icons.delete_outline),
                    tooltip: tr('حذف'),
                    onPressed: () => _delete('attachments', f['id'] as String, tr('این پیوست')),
                  ),
                ]),
                onLongPress: () => _delete('attachments', f['id'] as String, tr('این پیوست')),
              ),
          ],
        ),
        Card(
          margin: EdgeInsets.only(top: 12),
          child: ExpansionTile(
            title: Text(tr('تاریخچه تغییرات'), style: Theme.of(context).textTheme.titleMedium),
            onExpansionChanged: (open) async {
              if (open) {
                _showHistory = true;
                await _load();
              }
            },
            children: [
              Padding(
                padding: EdgeInsets.all(12),
                child: _history.isEmpty
                    ? Text(tr('موردی ثبت نشده'), style: TextStyle(color: Colors.grey))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final e in _history)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: Text(historyText(e))),
                                  const SizedBox(width: 8),
                                  Text(historyWhen('${e['at'] ?? ''}'),
                                      style: TextStyle(fontSize: 11, color: Colors.grey)),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
        SizedBox(height: 96),
      ]),
    );
  }

  static List<String> _parseNames(String? raw) {
    try {
      final l = jsonDecode(raw ?? '[]');
      if (l is List) return [for (final n in l) if (n is String && n.trim().isNotEmpty) n.trim()];
    } catch (_) {}
    return [];
  }

  /// The structured party list, falling back to the legacy `parties`/`phone` columns.
  static List<MapEntry<String, String>> _contactsOf(DbRow c) {
    try {
      final v = jsonDecode((c['party_contacts'] as String?) ?? '[]');
      if (v is List && v.isNotEmpty) {
        return [
          for (final x in v)
            MapEntry(
              (x is Map ? x['name'] : '')?.toString() ?? '',
              (x is Map ? x['phone'] : '')?.toString() ?? '',
            )
        ];
      }
    } catch (_) {}
    final names = ((c['parties'] as String?) ?? '')
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final ph = ((c['phone'] as String?) ?? '').trim();
    if (names.isNotEmpty) {
      return [for (var i = 0; i < names.length; i++) MapEntry(names[i], i == 0 ? ph : '')];
    }
    return ph.isEmpty ? [] : [MapEntry('', ph)];
  }
}
