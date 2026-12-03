import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../backup.dart';
import '../db.dart';
import '../labels.dart';
import '../passphrase_dialogs.dart';
import '../report_export.dart';
import '../search.dart';
import '../settings.dart';
import '../util.dart';
import '../widgets.dart';
import 'case_detail.dart';
import 'case_form.dart';
import 'notes_todos_screen.dart';
import 'settings_screen.dart';
import 'sync_screen.dart';
import 'templates_screen.dart';
import '../i18n.dart';

enum CaseFilter { open, urgent, overdue, noAction, unpaid, done, visit, supplementary, all }

/// Expert names of a case as a list (panel cases carry several names).
List<String> _expertNamesOf(DbRow r) {
  try {
    final v = jsonDecode((r['expert_names'] as String?) ?? '[]');
    if (v is List) return [for (final x in v) if (x is String && x.isNotEmpty) x];
  } catch (_) {}
  return [];
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<DbRow> _rows = [];
  String _q = '';
  CaseFilter _f = CaseFilter.open;
  bool _loading = true;
  String? _loadError;
  int _page = 1;
  final _jump = TextEditingController();

  @override
  void dispose() {
    _jump.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await AppDb.instance.caseRows();
      if (!mounted) return;
      setState(() {
        _rows = r;
        _loadError = null;
        _loading = false;
      });
    } catch (e) {
      // Never leave the list blank without saying why: a database that cannot be
      // read (or a row the query chokes on) is shown with the real message.
      if (!mounted) return;
      setState(() {
        _loadError = '$e';
        _loading = false;
      });
    }
  }

  bool _isOpen(DbRow r) => r['status'] == 'open';
  int _n(DbRow r, String k) => (r[k] as int?) ?? 0;

  List<DbRow> get _visible {
    final pq = parseSearch(_q);
    final searching = _q.trim().isNotEmpty;
    return _rows.where((r) {
      final open = _isOpen(r);
      final ok = switch (_f) {
        CaseFilter.all => true,
        CaseFilter.open => open,
        CaseFilter.urgent => open && _n(r, 'urgent_open') > 0,
        CaseFilter.overdue => open && _n(r, 'overdue_count') > 0,
        CaseFilter.noAction => open && _n(r, 'action_count') == 0,
        CaseFilter.unpaid => open && r['fee_status'] != 'paid',
        CaseFilter.done => !open,
        CaseFilter.visit => open && _n(r, 'visit_count') > 0,
        CaseFilter.supplementary => _n(r, 'supplementary_count') > 0,
      };
      if (!ok) return false;
      // live results: free text + x.com-style operators (شعبه:…، وضعیت:…، -…)
      if (!searching) return true;
      return matchCase(r, pq);
    }).toList();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    _load();
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// Shown instead of the list when the database cannot be read, so the real
  /// error is visible (and copyable) instead of a silently empty screen.
  Widget _errorPanel(String error) => Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.error_outline, size: 48, color: Theme.of(context).colorScheme.error),
            SizedBox(height: 12),
            Text(tr('خواندن فهرست پرونده‌ها ناموفق بود'),
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
            SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(error,
                  textDirection: TextDirection.ltr, style: TextStyle(fontSize: 12)),
            ),
            SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              FilledButton.icon(
                onPressed: () {
                  setState(() => _loading = true);
                  _load();
                },
                icon: Icon(Icons.refresh),
                label: Text(tr('تلاش دوباره')),
              ),
              SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: error));
                  _snack(tr('متن خطا کپی شد'));
                },
                icon: Icon(Icons.copy),
                label: Text(tr('کپی خطا')),
              ),
            ]),
          ]),
        ),
      );

  Future<void> _export() async {
    final choice = await chooseExport(context);
    if (choice.cancelled) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 16),
          Expanded(child: Text(tr('در حال ساخت پشتیبان…'))),
        ]),
      ),
    );
    try {
      final f = await Backup.export(passphrase: choice.pass);
      if (mounted) Navigator.pop(context); // close progress
      await Share.shareXFiles([XFile(f.path)]);
    } catch (e) {
      if (mounted) Navigator.pop(context);
      _snack(tr('خطا در پشتیبان‌گیری: {e}', {'e': e}));
    }
  }

  Future<void> _import() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return;
    final path = files.single.path;
    if (path == null) return;
    String? pass;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final n = await Backup.import(File(path), passphrase: pass);
        _snack(tr('{n} مورد وارد یا به‌روزرسانی شد', {'n': n}));
        _load();
        return;
      } on FormatException catch (e) {
        if (e.message == 'NEEDS_PASSPHRASE' || e.message == 'WRONG_PASSPHRASE') {
          if (!mounted) return;
          pass = await askPassphrase(context,
              title: e.message == 'WRONG_PASSPHRASE' ? tr('رمز اشتباه بود؛ دوباره وارد کنید') : tr('رمز عبور پشتیبان'));
          if (pass == null) return;
        } else {
          _snack(tr('فایل پشتیبان معتبر نیست: {e}', {'e': e.message}));
          return;
        }
      } catch (e) {
        _snack(tr('فایل پشتیبان معتبر نیست: {e}', {'e': e}));
        return;
      }
    }
  }

  /// Exports every case matching the current filter + search (not just the page),
  /// in the same formats as the desktop list export.
  Future<void> _exportList() async {
    final rows = _visible;
    final fmt = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(tr('خروجی از فهرست پرونده‌ها'), style: Theme.of(ctx).textTheme.titleMedium),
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
            subtitle: Text(tr('جدول با قاب و راست‌چین')),
            onTap: () => Navigator.pop(ctx, 'xlsx'),
          ),
          ListTile(
            leading: Icon(Icons.grid_on),
            title: Text('CSV'),
            subtitle: Text(tr('ساده برای هر برنامه صفحه‌گسترده')),
            onTap: () => Navigator.pop(ctx, 'csv'),
          ),
          ListTile(
            leading: Icon(Icons.article_outlined),
            title: Text('Markdown'),
            subtitle: Text(tr('جدول متنی برای یادداشت‌ها')),
            onTap: () => Navigator.pop(ctx, 'md'),
          ),
          ListTile(
            leading: Icon(Icons.text_snippet_outlined),
            title: Text(tr('متن ساده')),
            subtitle: Text(tr('هر پرونده در یک خط')),
            onTap: () => Navigator.pop(ctx, 'txt'),
          ),
        ]),
      ),
    );
    if (fmt == null) return;
    final headers = [
      tr('شماره بایگانی'),
      tr('نام شعبه'),
      tr('تاریخ ابلاغ'),
      tr('نوع کارشناسی'),
      tr('طرفین'),
      tr('شماره تماس'),
      tr('محل'),
      tr('دستمزد کارشناسی'),
      tr('وضعیت'),
    ];
    final data = [
      for (final r in rows)
        [
          toFaDigits('${r['archive_no'] ?? ''}'),
          '${r['branch'] ?? ''}',
          isoToJalali(r['notified_on'] as String?),
          [
            tr(expertTypes[r['expert_type']] ?? ''),
            _expertNamesOf(r).join('، '),
          ].where((s) => s.isNotEmpty).join('، '),
          '${r['parties'] ?? ''}',
          '${r['phone'] ?? ''}',
          '${r['location'] ?? ''}',
          tr(feeStatuses[r['fee_status']] ?? ''),
          r['status'] == 'open' ? tr('باز') : tr('تمام‌شده'),
        ]
    ];
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 16),
          Expanded(child: Text(tr('در حال ساخت خروجی…'))),
        ]),
      ),
    );
    try {
      final f = await writeListExport(
        title: tr('فهرست پرونده‌ها'),
        headers: headers,
        rows: data,
        format: fmt,
        stem: 'cases-${todayIso()}',
      );
      if (mounted) Navigator.pop(context);
      await Share.shareXFiles([XFile(f.path)]);
    } catch (e) {
      if (mounted) Navigator.pop(context);
      _snack(tr('خطا: {e}', {'e': e}));
    }
  }

  /// The full x.com-style operator help from the desktop.
  void _searchHelp() {
    final examples = <(String, String)>[
      ('شعبه:تهران', 'جست‌وجو در نام شعبه'),
      ('وضعیت:باز', 'باز / تمام‌شده'),
      ('فوری', 'پرونده‌های با اخطار فوری'),
      ('-فوری', 'بدون اخطار فوری'),
      ('سررسید', 'دارای مهلت گذشته'),
      ('دستمزد:پرداخت‌شده', 'وضعیت دستمزد'),
      ('اقدام:ندارد', 'بدون اقدام ثبت‌شده'),
      ('محل:کرج', 'محل ملک'),
      ('طرف:احمدی', 'نام طرفین'),
      ('تکلیف:نقشه', 'متن تکلیف کارشناس'),
      ('متن:استعلام', 'متن اخطارها و یادداشت اقدام‌ها'),
      ('"احمدی 0912"', 'عبارت دقیق با گیومه'),
    ];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            Text(tr('راهنمای جست‌وجوی پیشرفته'), style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(tr('هر عبارت با فاصله جدا می‌شود؛ همهٔ آن‌ها باید پیدا شوند. با - می‌توانید نفی کنید.'),
                style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 10),
            for (final e in examples)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(e.$1,
                        textDirection: TextDirection.rtl,
                        style: const TextStyle(fontFamily: 'monospace')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(tr(e.$2), style: Theme.of(ctx).textTheme.bodyMedium)),
                ]),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('بستن'))),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = _rows.where(_isOpen).toList();
    // Colourful status cards that double as filter tabs (tap again to show all).
    final st = AppSettings.instance;
    final stats = [
      (CaseFilter.all, tr('همه'), _rows.length, st.color('stAll')),
      (CaseFilter.open, tr('پرونده باز'), open.length, st.color('stOpen')),
      (CaseFilter.urgent, tr('فوری'), open.where((r) => _n(r, 'urgent_open') > 0).length, st.color('stUrgent')),
      (CaseFilter.overdue, tr('سررسید گذشته'), open.where((r) => _n(r, 'overdue_count') > 0).length, st.color('stOverdue')),
      (CaseFilter.noAction, tr('اقدام‌نشده'), open.where((r) => _n(r, 'action_count') == 0).length, st.color('stNoAction')),
      (CaseFilter.unpaid, tr('دستمزد پرداخت‌نشده'), open.where((r) => r['fee_status'] != 'paid').length, st.color('stUnpaid')),
      (CaseFilter.done, tr('تمام‌شده'), _rows.length - open.length, st.color('stDone')),
      (CaseFilter.visit, tr('بازدید'), open.where((r) => _n(r, 'visit_count') > 0).length, st.color('stVisit')),
      (CaseFilter.supplementary, tr('نظریه تکمیلی'), _rows.where((r) => _n(r, 'supplementary_count') > 0).length, st.color('stSupplementary')),
    ];
    final rows = _visible;
    final cs = Theme.of(context).colorScheme;
    final pageSize = AppSettings.instance.pageSize.clamp(5, 200);
    final pageCount = (rows.length / pageSize).ceil().clamp(1, 1 << 30);
    final safePage = _page.clamp(1, pageCount);
    final paged = rows.skip((safePage - 1) * pageSize).take(pageSize).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('پرونده‌های کارشناسی')),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'export':
                  _export();
                case 'exportList':
                  _exportList();
                case 'import':
                  _import();
                case 'sync':
                  _open(SyncScreen());
                case 'templates':
                  _open(TemplatesScreen());
                case 'notes':
                  _open(NotesTodosScreen(initialTab: 0));
                case 'todos':
                  _open(NotesTodosScreen(initialTab: 1));
                case 'settings':
                  _open(SettingsScreen());
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'sync', child: Text(tr('همگام‌سازی با رایانه'))),
              PopupMenuItem(value: 'templates', child: Text(tr('قالب‌های متن'))),
              PopupMenuItem(value: 'notes', child: Text(tr('یادداشت‌ها'))),
              PopupMenuItem(value: 'todos', child: Text(tr('کارها'))),
              PopupMenuItem(value: 'export', child: Text(tr('خروجی پشتیبان'))),
              PopupMenuItem(value: 'exportList', child: Text(tr('خروجی از فهرست پرونده‌ها'))),
              PopupMenuItem(value: 'import', child: Text(tr('بازیابی از پشتیبان'))),
              PopupMenuItem(value: 'settings', child: Text(tr('تنظیمات'))),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(CaseFormScreen()),
        icon: Icon(Icons.add),
        label: Text(tr('پرونده جدید')),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: 0,
        onDestinationSelected: (i) {
          if (i == 1) _open(SyncScreen());
          if (i == 2) _open(SettingsScreen());
        },
        destinations: [
          NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: tr('پرونده‌ها')),
          NavigationDestination(icon: Icon(Icons.sync_outlined), selectedIcon: Icon(Icons.sync), label: tr('همگام‌سازی')),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: tr('تنظیمات')),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator())
          : _loadError != null
              ? _errorPanel(_loadError!)
              : Column(children: [
              SizedBox(
                height: 92,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.all(8),
                  children: [
                    for (final s in stats)
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            _jump.clear();
                            setState(() {
                              _page = 1;
                              _f = _f == s.$1 ? CaseFilter.all : s.$1;
                            });
                          },
                          child: Ink(
                            decoration: BoxDecoration(
                              color: s.$4.withValues(alpha: _f == s.$1 ? 0.22 : 0.12),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _f == s.$1 ? s.$4 : s.$4.withValues(alpha: 0.4),
                                width: _f == s.$1 ? 2.5 : 1,
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                Text(toFaDigits('${s.$3}'),
                                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: s.$4)),
                                Text(s.$2, style: TextStyle(fontSize: 12)),
                              ]),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            icon: Icon(Icons.clear),
                            tooltip: tr('پاک کردن جست‌وجو'),
                            onPressed: () => setState(() => _q = ''),
                          ),
                    hintText: tr('جست‌وجو: شماره بایگانی، شعبه، طرفین، محل...'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(28)),
                    filled: true,
                    isDense: true,
                  ),
                  onChanged: (v) {
                    _page = 1;
                    setState(() => _q = v);
                  },
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _searchHelp,
                  child: Text(tr('راهنمای جست‌وجو'), style: TextStyle(color: cs.primary)),
                ),
              ),
              if (pageCount > 1)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: tr('صفحه قبلی'),
                        onPressed: safePage <= 1
                            ? null
                            : () {
                                _jump.clear();
                                setState(() => _page = safePage - 1);
                              },
                        icon: Icon(Icons.chevron_right),
                      ),
                      Text(tr('صفحه {a} از {b}', {
                        'a': toFaDigits('$safePage'),
                        'b': toFaDigits('$pageCount')
                      })),
                      SizedBox(
                        width: 56,
                        child: TextField(
                          controller: _jump,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          textDirection: TextDirection.ltr,
                          decoration: InputDecoration(
                            hintText: '#',
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
                        ),
                      ),
                      FilledButton(
                        onPressed: () {
                          final n = int.tryParse(_jump.text);
                          _jump.clear();
                          if (n != null) setState(() => _page = n.clamp(1, pageCount));
                        },
                        child: Text(tr('برو')),
                      ),
                      IconButton(
                        tooltip: tr('صفحه بعدی'),
                        onPressed: safePage >= pageCount
                            ? null
                            : () {
                                _jump.clear();
                                setState(() => _page = safePage + 1);
                              },
                        icon: Icon(Icons.chevron_left),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: rows.isEmpty
                    ? Center(child: Text(tr('پرونده‌ای یافت نشد')))
                    : ReorderableListView.builder(
                        padding: EdgeInsets.fromLTRB(8, 0, 8, 88),
                        itemCount: paged.length,
                        buildDefaultDragHandles: false,
                        onReorder: (o, n) => _reorderPinnedOnPage(paged, o, n),
                        itemBuilder: (_, i) {
                          final r = paged[i];
                          // the item key must sit on the widget returned to the list, not
                          // only on the card: ReorderableListView asserts that every item
                          // has a key, and a pinned card is wrapped in a drag listener.
                          final key = ValueKey('case-${r['id']}');
                          final card = _CaseCard(
                            key: key,
                            row: r,
                            onTap: () => _open(CaseDetailScreen(caseId: r['id'] as String)),
                            onTogglePin: () => _togglePin(r),
                          );
                          // only pinned cards are draggable, and they reorder among themselves
                          return _n(r, 'pinned') == 1
                              ? ReorderableDragStartListener(key: key, index: i, child: card)
                              : card;
                        },
                      ),
              ),
            ]),
    );
  }

  Future<void> _togglePin(DbRow r) async {
    try {
      await AppDb.instance.setCasePinned(r['id'] as String, _n(r, 'pinned') != 1);
    } catch (e) {
      _snack(tr('پین نشد: {e}', {'e': e}));
      return;
    }
    _load();
  }

  Future<void> _reorderPinnedOnPage(List<DbRow> pageRows, int oldIndex, int newIndex) async {
    if (_n(pageRows[oldIndex], 'pinned') != 1) return;
    if (newIndex > oldIndex) newIndex--;
    final reordered = [...pageRows];
    final item = reordered.removeAt(oldIndex);
    reordered.insert(newIndex.clamp(0, reordered.length), item);
    List<String> pinnedIdsOf(List<DbRow> l) =>
        l.where((r) => _n(r, 'pinned') == 1).map((r) => r['id'] as String).toList();
    final next = pinnedIdsOf(reordered);
    if (next.join('|') == pinnedIdsOf(pageRows).join('|')) return;
    await AppDb.instance.reorderPinned(next);
    _load();
  }
}

class _RowIcon {
  final IconData icon;
  final Color color;
  final String title;
  const _RowIcon(this.icon, this.color, this.title);
}

class _CaseCard extends StatelessWidget {
  final DbRow row;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  const _CaseCard({super.key, required this.row, required this.onTap, required this.onTogglePin});

  static int _n(DbRow r, String k) => (r[k] as int?) ?? 0;

  /// Colour matching the filter cards (open/urgent/overdue/no-action/unpaid/done/supplementary).
  static Color _statusColor(DbRow r) {
    if (r['status'] != 'open') return AppSettings.instance.color('stDone');
    if (_n(r, 'urgent_open') > 0) return AppSettings.instance.color('stUrgent');
    if (_n(r, 'overdue_count') > 0) return AppSettings.instance.color('stOverdue');
    if (_n(r, 'supplementary_count') > 0) return AppSettings.instance.color('stSupplementary');
    if (_n(r, 'action_count') == 0) return AppSettings.instance.color('stNoAction');
    if (r['fee_status'] != 'paid') return AppSettings.instance.color('stUnpaid');
    return AppSettings.instance.color('stOpen');
  }

  /// Status glyphs shown at the far end of the title: one per status the project
  /// carries (branch/urgent/overdue/due‑soon/fee/no‑action/done) so nothing needs a filter.
  static List<_RowIcon> _statusIcons(DbRow r) {
    final st = AppSettings.instance;
    final paid = r['fee_status'] == 'paid';
    final icons = <_RowIcon>[];
    if (r['status'] != 'open') icons.add(_RowIcon(Icons.check_circle, st.color('stDone'), 'تمام‌شده'));
    if (_n(r, 'supplementary_count') > 0) {
      icons.add(_RowIcon(Icons.call_split, st.color('stSupplementary'), 'نظریه تکمیلی'));
    }
    if (_n(r, 'visit_count') > 0) {
      icons.add(_RowIcon(Icons.directions_walk, st.color('stVisit'), 'بازدید'));
    }
    if (_n(r, 'urgent_open') > 0) icons.add(_RowIcon(Icons.warning_rounded, st.color('stUrgent'), 'فوری'));
    if (_n(r, 'overdue_count') > 0) icons.add(_RowIcon(Icons.schedule, st.color('stOverdue'), 'سررسید گذشته'));
    if (_n(r, 'due_soon') > 0) icons.add(_RowIcon(Icons.hourglass_bottom, st.color('soon'), 'مهلت نزدیک'));
    icons.add(_RowIcon(Icons.paid_outlined, paid ? st.color('stDone') : st.color('stUnpaid'), paid ? 'پرداخت شده' : 'پرداخت‌نشده'));
    if (r['status'] == 'open' && _n(r, 'action_count') == 0) {
      icons.add(_RowIcon(Icons.checklist_rtl, st.color('stNoAction'), 'اقدام‌نشده'));
    }
    if (r['status'] == 'open' && icons.length == 1) {
      icons.add(_RowIcon(Icons.notifications_none, st.color('stOpen'), 'باز'));
    }
    return icons;
  }

  @override
  Widget build(BuildContext context) {
    final done = row['status'] == 'done';
    final pinned = _n(row, 'pinned') == 1;
    final notices = (row['notice_count'] as int?) ?? 0;
    final color = _statusColor(row);
    final icons = _statusIcons(row);
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: pinned
            ? BorderSide(color: AppSettings.instance.color('brand'), width: 2.5)
            : BorderSide(color: color, width: 2),
      ),
      color: AppSettings.instance.color('caseBg'),
      child: ListTile(
        onTap: onTap,
        title: Row(children: [
          Expanded(
            child: Text(caseTitle(row),
                style: TextStyle(decoration: done ? TextDecoration.lineThrough : null)),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            tooltip: pinned ? tr('برداشتن پین') : tr('پین کردن'),
            onPressed: onTogglePin,
            icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined,
                size: 18, color: pinned ? AppSettings.instance.color('brand') : null),
          ),
          for (final ic in icons)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Tooltip(
                message: tr(ic.title),
                child: Icon(ic.icon, size: 17, color: ic.color),
              ),
            ),
        ]),
        subtitle: Text([
          [
            tr('ابلاغ: {v}', {'v': isoToJalali(row['notified_on'] as String?)}),
            notifiedAgoLabel(row['notified_on'] as String?),
          ].where((s) => s.isNotEmpty).join(' · '),
          tr('{n} اخطار · {m} اقدام · {p} پرداخت', {
            'n': toFaDigits('${row['notice_count'] ?? 0}'),
            'm': toFaDigits('${row['action_count'] ?? 0}'),
            'p': toFaDigits('${row['payment_count'] ?? 0}'),
          }),
          if ((row['duty'] as String?)?.isNotEmpty ?? false) row['duty'] as String,
        ].join('\n'), maxLines: 4, overflow: TextOverflow.ellipsis),
        isThreeLine: true,
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (((row['due_soon'] as int?) ?? 0) > 0)
            Text(tr('مهلت نزدیک'), style: TextStyle(fontSize: 10, color: AppSettings.instance.color('soon'))),
          if (((row['payment_count'] as int?) ?? 0) > 0)
            Text(tr('{n} پرداخت', {'n': toFaDigits('${row['payment_count']}')}), style: TextStyle(fontSize: 10, color: AppSettings.instance.color('stUnpaid'))),
          Text(tr('{n} اخطار', {'n': toFaDigits('$notices')}), style: TextStyle(fontSize: 11)),
          Text(feeStatuses[row['fee_status']] ?? '', style: TextStyle(fontSize: 11)),
        ]),
      ),
    );
  }
}
