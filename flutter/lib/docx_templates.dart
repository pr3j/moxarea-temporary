// Word (.docx) documents generated on the phone, ported from the desktop
// `crates/notices-core/src/docx.rs`:
//   • «پیش‌نویس نظریه (Word)» – the expert-opinion draft ("نظریه طلایی" order)
//   • «چک‌لیست بازدید (Word)» – the printable on-site checklist
//   • «گزارش کامل با فصل‌ها و جدول‌ها» – the general per-case report
//
// Hand-built OOXML with the same styles, palette, click-to-fill placeholders,
// clickable checkboxes, running header and "page X of Y" footer as the desktop.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'db.dart';
import 'i18n.dart';
import 'util.dart';

const _navy = '1F3A5F';
const _gold = 'C9A227';
const _pale = 'EEF2F7';
const _amber = 'FFF8E1';
const _grid = 'B8C2D0';
const _textW = 9638; // A4 width 11906 - 2 x 1134 margins

const _ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" '
    'xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" mc:Ignorable="w14"';

// Persian labels printed inside the document, independent of the UI language.
const _expertFa = {'single': 'انفرادی', 'panel': 'هیأتی'};
const _feeFa = {'unpaid': 'پرداخت‌نشده', 'partial': 'بخشی پرداخت شده', 'paid': 'پرداخت شده'};
const _noticeFa = {
  'reminder': 'استحضاری',
  'expedite': 'تسریع انجام کارشناسی',
  'assignment': 'ابلاغ کارشناسی',
  'supplementary': 'نظریه تکمیلی',
  'other': 'سایر',
};
const _actionFa = {
  'registry': 'بررسی پرونده ثبتی',
  'inquiry': 'استعلام',
  'visit': 'بازدید',
  'opinion': 'نظریه',
  'other': 'سایر',
};

String _s(DbRow r, String k) => (r[k] as String?) ?? '';
String _esc(String t) => t.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// Always Persian digits (the document is Persian even when the UI is English).
String _fa(Object? n) {
  var r = '$n';
  const digits = '۰۱۲۳۴۵۶۷۸۹';
  for (var i = 0; i < 10; i++) {
    r = r.replaceAll('$i', digits[i]);
  }
  return r;
}

String _jalali(String iso) => _fa(isoToJalali(iso));

bool _hasChildren(DbRow r) => ((r['branch_count'] as num?)?.toInt() ?? 0) > 0;
bool _hasPartyContacts(DbRow r) {
  final raw = _s(r, 'party_contacts').trim();
  return raw.length > 2 && raw != '[]';
}

List<String> _namesOf(DbRow r) {
  try {
    final v = jsonDecode(_s(r, 'expert_names'));
    if (v is List) return [for (final x in v) if (x is String && x.trim().isNotEmpty) x.trim()];
  } catch (_) {}
  return [];
}

/// Per-document state: unique ids for content controls.
class _Ctx {
  int _next = 1000;
  int id() => ++_next;
}

// ---------- paragraph / run helpers ----------

String _run(String text, [String? style]) {
  final rs = style == null ? '' : '<w:rStyle w:val="$style"/>';
  return '<w:r><w:rPr>$rs<w:rtl/></w:rPr><w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';
}

String _para(String style, String runs) =>
    '<w:p><w:pPr><w:pStyle w:val="$style"/><w:bidi/></w:pPr>$runs</w:p>';

String _p(String style, String text) => _para(style, _run(text));

String _centered(String style, String text) =>
    '<w:p><w:pPr><w:pStyle w:val="$style"/><w:bidi/><w:jc w:val="center"/></w:pPr>${_run(text)}</w:p>';

/// Block-level click-to-fill content control showing grey placeholder text.
String _fill(_Ctx cx, String alias, String hint) =>
    '<w:sdt><w:sdtPr><w:alias w:val="${_esc(alias)}"/><w:tag w:val="${_esc(alias)}"/>'
    '<w:id w:val="${cx.id()}"/><w:showingPlcHdr/><w:text w:multiLine="1"/></w:sdtPr>'
    '<w:sdtContent>${_para('Body', _run(hint, 'Placeholder'))}</w:sdtContent></w:sdt>';

/// Inline click-to-fill control (inside a paragraph).
String _fillInline(_Ctx cx, String alias, String hint) =>
    '<w:sdt><w:sdtPr><w:alias w:val="${_esc(alias)}"/><w:tag w:val="${_esc(alias)}"/>'
    '<w:id w:val="${cx.id()}"/><w:showingPlcHdr/><w:text/></w:sdtPr>'
    '<w:sdtContent>${_run(hint, 'Placeholder')}</w:sdtContent></w:sdt>';

/// Clickable checkbox (Word 2010+); shows ☐/☒.
String _checkbox(_Ctx cx) =>
    '<w:sdt><w:sdtPr><w:id w:val="${cx.id()}"/><w14:checkbox>'
    '<w14:checked w14:val="0"/>'
    '<w14:checkedState w14:val="2612" w14:font="MS Gothic"/>'
    '<w14:uncheckedState w14:val="2610" w14:font="MS Gothic"/></w14:checkbox></w:sdtPr>'
    '<w:sdtContent><w:r><w:rPr><w:rFonts w:ascii="MS Gothic" w:eastAsia="MS Gothic" w:hAnsi="MS Gothic" w:hint="eastAsia"/>'
    '<w:sz w:val="28"/></w:rPr><w:t>\u2610</w:t></w:r></w:sdtContent></w:sdt>';

// ---------- table helpers ----------

class _C {
  final int w;
  final String body;
  String? fill;
  int span = 1;
  String? accentColor;
  int accentSize = 0;
  bool middle = false;

  _C(this.w, this.body);

  _C withFill(String color) {
    fill = color;
    return this;
  }

  _C withSpan(int n) {
    span = n;
    return this;
  }

  _C accent(String color, int size) {
    accentColor = color;
    accentSize = size;
    return this;
  }

  _C mid() {
    middle = true;
    return this;
  }

  String xml() {
    final pr = StringBuffer('<w:tcW w:w="$w" w:type="dxa"/>');
    if (span > 1) pr.write('<w:gridSpan w:val="$span"/>');
    if (accentColor != null) {
      pr.write('<w:tcBorders><w:right w:val="single" w:sz="$accentSize" w:space="0" '
          'w:color="$accentColor"/></w:tcBorders>');
    }
    final f = fill;
    if (f != null) pr.write('<w:shd w:val="clear" w:color="auto" w:fill="$f"/>');
    if (middle) pr.write('<w:vAlign w:val="center"/>');
    return '<w:tc><w:tcPr>$pr</w:tcPr>$body</w:tc>';
  }
}

class _Row {
  final List<_C> cells;
  final bool header;
  final bool noSplit;
  _Row(this.cells, {this.header = false, this.noSplit = false});
}

String _txt(String t) => _p('TableText', t);
String _headTxt(String t) => _p('TableHead', t);
String _headLbl(String t) => _p('TableLabel', t);

/// A bordered RTL table. `grid` = column widths; rows carry their own flags.
String _table(List<int> grid, List<_Row> rows, {bool borders = true}) {
  String b(String n) => borders
      ? '<w:$n w:val="single" w:sz="4" w:space="0" w:color="$_grid"/>'
      : '<w:$n w:val="nil"/>';
  final total = grid.fold<int>(0, (a, x) => a + x);
  final t = StringBuffer('<w:tbl><w:tblPr><w:tblW w:w="$total" w:type="dxa"/><w:bidiVisual/>'
      '<w:tblLayout w:type="fixed"/><w:tblBorders>${b('top')}${b('left')}${b('bottom')}'
      '${b('right')}${b('insideH')}${b('insideV')}</w:tblBorders>'
      '<w:tblCellMar><w:top w:w="50" w:type="dxa"/><w:left w:w="100" w:type="dxa"/>'
      '<w:bottom w:w="50" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar>'
      '</w:tblPr><w:tblGrid>');
  for (final g in grid) {
    t.write('<w:gridCol w:w="$g"/>');
  }
  t.write('</w:tblGrid>');
  for (final r in rows) {
    final trpr = r.header
        ? '<w:trPr><w:tblHeader/></w:trPr>'
        : r.noSplit
            ? '<w:trPr><w:cantSplit/></w:trPr>'
            : '';
    t.write('<w:tr>$trpr${r.cells.map((c) => c.xml()).join()}</w:tr>');
  }
  t.write('</w:tbl>');
  return t.toString();
}

/// Header row in navy with white text.
_Row _headerRow(List<int> grid, List<String> labels) => _Row(
      [
        for (var i = 0; i < grid.length && i < labels.length; i++)
          _C(grid[i], _headTxt(labels[i])).withFill(_navy).mid()
      ],
      header: true,
    );

String _spacer() => _p('Spacer', '');

String _banner(String title, String subtitle) {
  final body = '${_centered('BannerTitle', title)}${_centered('BannerSub', subtitle)}';
  return _table([_textW], [_Row([_C(_textW, body).withFill(_navy)], noSplit: true)], borders: false);
}

String _callout(String label, String inner) {
  final body = '${_p('CalloutLabel', label)}$inner';
  return _table([_textW], [_Row([_C(_textW, body).withFill(_amber).accent(_gold, 36)], noSplit: true)],
      borders: false);
}

String _h1(String t) => _p('Heading1', t);
String _h2(String t) => _p('Heading2', t);

/// Case card: 4-column grid of label/value pairs plus full-width rows.
String _caseCard(List<(String, String, String, String)> rows, List<(String, String)> wide) {
  const g = [1500, 3319, 1500, 3319];
  final out = <_Row>[];
  for (final r in rows) {
    out.add(_Row([
      _C(g[0], _headLbl(r.$1)).withFill(_pale),
      _C(g[1], _txt(r.$2)),
      _C(g[2], _headLbl(r.$3)).withFill(_pale),
      _C(g[3], _txt(r.$4)),
    ], noSplit: true));
  }
  for (final w in wide) {
    out.add(_Row([
      _C(g[0], _headLbl(w.$1)).withFill(_pale),
      _C(g[1] + g[2] + g[3], _txt(w.$2)).withSpan(3),
    ], noSplit: true));
  }
  return _table(g, out);
}

/// Four-tile stats strip.
String _stats(List<(String, String)> items) {
  final w = _textW ~/ items.length;
  final cells = [
    for (final it in items)
      _C(w, '${_centered('StatNum', it.$1)}${_centered('StatLabel', it.$2)}').withFill(_pale).mid()
  ];
  return _table([for (var i = 0; i < items.length; i++) w], [_Row(cells, noSplit: true)]);
}

// ---------- files ----------

String _slug(DbRow c) {
  final no = _s(c, 'archive_no').trim();
  if (no.isEmpty) return 'case';
  return no.replaceAll(RegExp(r'[/\\:*?"<>|\s]+'), '-');
}

Future<File> _saveDocx(Uint8List bytes, String fileName) async {
  final dir = await getTemporaryDirectory();
  final f = File(p.join(dir.path, fileName));
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

/// «پیش‌نویس نظریه (Word)» for one case.
Future<File> writeOpinionDraft(String caseId) async {
  final db = AppDb.instance;
  final c = await db.getCase(caseId);
  if (c == null) throw StateError(tr('پرونده یافت نشد'));
  final notices = await db.children('notices', caseId, 'received_on ASC, created_at ASC');
  final actions = await db.children('actions', caseId, 'done_on ASC, created_at ASC');
  final attachments = await db.children('attachments', caseId, 'created_at ASC');
  final cx = _Ctx();

  final archive = _fa(_s(c, 'archive_no'));
  final branch = _s(c, 'branch');
  final notified = _jalali(_s(c, 'notified_on'));
  final duty = _s(c, 'duty');
  final urgentN = notices.where((n) => ((n['urgent'] as num?)?.toInt() ?? 0) == 1).length;

  final b = StringBuffer();
  b.write(_banner('نظریه کارشناسی', 'پرونده بایگانی $archive، شعبه $branch، پیش‌نویس محرمانه'));
  b.write(_spacer());

  final wide = <(String, String)>[];
  if (_s(c, 'parties').isNotEmpty) wide.add(('طرفین', _s(c, 'parties')));
  if (_s(c, 'location').isNotEmpty) wide.add(('محل', _s(c, 'location')));
  if (duty.isNotEmpty) {
    wide.add((_hasChildren(c) ? 'تکلیف کارشناسی اولیه' : 'تکلیف کارشناس', duty));
  }
  b.write(_caseCard([
    ('شماره بایگانی', archive, 'شعبه', branch),
    ('تاریخ ابلاغ', notified, 'نوع کارشناسی', _expertFa[_s(c, 'expert_type')] ?? ''),
    ('دستمزد', _feeFa[_s(c, 'fee_status')] ?? '', 'تاریخ تنظیم', ''),
  ], wide));
  b.write(_spacer());
  b.write(_stats([
    (_fa(notices.length), 'ابلاغ و اخطار'),
    (_fa(urgentN), 'فوری'),
    (_fa(actions.length), 'اقدام انجام‌شده'),
    (_fa(attachments.length), 'پیوست'),
  ]));
  b.write(_spacer());

  // --- opening ---
  b.write(_para(
    'Body',
    '${_run('اینجانب ')}'
        '${_fillInline(cx, 'نام کارشناس', '[نام و نام خانوادگی کارشناس]')}'
        '${_run('، بر اساس ابلاغیه مورخ $notified شعبه $branch، به‌عنوان کارشناس منتخب تعیین شدم و پس از بررسی‌های لازم، نظر خود را به شرح زیر اعلام می‌دارم.')}',
  ));

  // --- 1 نتیجه فوری ---
  b.write(_h1('۱. نتیجه فوری'));
  b.write(_callout(
    'پاسخ در یک نگاه',
    '${_fill(cx, 'نتیجه فوری', '[پاسخ مستقیم به پرسش قاضی در ۲ تا ۳ جمله؛ نتیجه نباید لابه‌لای متن گم شود]')}'
        '${_p('Hint', 'این بخش را آخر از همه بنویسید، اما همین‌جا و در ابتدا بماند.')}',
  ));

  // --- 2 یافته‌های فنی ---
  b.write(_h1('۲. یافته‌های فنی'));
  b.write(_h2('۲-۱. اقدامات انجام‌شده'));
  const g1 = [500, 1300, 1800, 3838, 2200];
  final rows1 = <_Row>[_headerRow(g1, ['#', 'تاریخ', 'اقدام', 'شرح', 'نتیجه'])];
  for (var i = 0; i < actions.length; i++) {
    final a = actions[i];
    rows1.add(_Row([
      _C(g1[0], _txt(_fa(i + 1))),
      _C(g1[1], _txt(_jalali(_s(a, 'done_on')))),
      _C(g1[2], _txt(_actionFa[_s(a, 'kind')] ?? '')),
      _C(g1[3], _txt(_s(a, 'note'))),
      _C(g1[4], _txt(_s(a, 'result'))),
    ], noSplit: true));
  }
  if (actions.isEmpty) {
    for (var k = 0; k < 2; k++) {
      rows1.add(_Row([for (final w in g1) _C(w, _txt(''))], noSplit: true));
    }
  }
  b.write(_table(g1, rows1));

  b.write(_h2('۲-۲. اندازه‌ها و برداشت‌ها'));
  const g2 = [3638, 3000, 3000];
  final rows2 = <_Row>[_headerRow(g2, ['مورد اندازه‌گیری', 'مقدار / ابعاد', 'محل و ملاحظات'])];
  for (var k = 0; k < 4; k++) {
    rows2.add(_Row([for (final w in g2) _C(w, _txt(''))], noSplit: true));
  }
  b.write(_table(g2, rows2));
  b.write(_spacer());
  b.write(_h2('۲-۳. مشاهدات محلی'));
  b.write(_fill(cx, 'مشاهدات محلی',
      '[وضع موجود، تفاوت با اسناد، عکس‌ها و نقشه‌های برداشت‌شده؛ جزئیات ثبتی و فنی حذف نشوند]'));

  // --- 3 تحلیل و تطبیق ---
  b.write(_h1('۳. تحلیل و تطبیق'));
  const g3 = [1900, 2600, 2600, 2538];
  final rows3 = <_Row>[_headerRow(g3, ['موضوع', 'بر اساس مدارک', 'بر اساس وضع موجود', 'نتیجه تطبیق'])];
  for (var k = 0; k < 3; k++) {
    rows3.add(_Row([for (final w in g3) _C(w, _txt(''))], noSplit: true));
  }
  b.write(_table(g3, rows3));
  b.write(_spacer());
  b.write(_fill(cx, 'تحلیل', '[استدلال فنی: چرا از تطبیق مدارک با وضع موجود این نتیجه به دست می‌آید]'));

  // --- 4 مستندات ---
  b.write(_h1('۴. مستندات'));
  b.write(_h2('۴-۱. ابلاغ‌ها و اخطارها'));
  const g4 = [500, 1300, 1900, 1300, 1000, 3638];
  final rows4 = <_Row>[_headerRow(g4, ['#', 'تاریخ دریافت', 'نوع', 'مهلت', 'فوری', 'متن / توضیح'])];
  for (var i = 0; i < notices.length; i++) {
    final n = notices[i];
    final due = _s(n, 'due_on');
    final urgent = ((n['urgent'] as num?)?.toInt() ?? 0) == 1;
    final urgentCell = _C(g4[4], _txt(urgent ? '● فوری' : ''));
    if (urgent) urgentCell.withFill('FDE8E8');
    rows4.add(_Row([
      _C(g4[0], _txt(_fa(i + 1))),
      _C(g4[1], _txt(_jalali(_s(n, 'received_on')))),
      _C(g4[2], _txt(_noticeFa[_s(n, 'kind')] ?? '')),
      _C(g4[3], _txt(due.isEmpty ? '' : _jalali(due))),
      urgentCell,
      _C(g4[5], _txt(_s(n, 'text'))),
    ], noSplit: true));
  }
  if (notices.isEmpty) {
    rows4.add(_Row([for (final w in g4) _C(w, _txt(''))], noSplit: true));
  }
  b.write(_table(g4, rows4));

  b.write(_h2('۴-۲. مدارک و پیوست‌ها'));
  const g5 = [500, 4500, 4638];
  final rows5 = <_Row>[_headerRow(g5, ['#', 'نام فایل / سند', 'توضیح'])];
  for (var i = 0; i < attachments.length; i++) {
    rows5.add(_Row([
      _C(g5[0], _txt(_fa(i + 1))),
      _C(g5[1], _txt(_s(attachments[i], 'file_name'))),
      _C(g5[2], _txt('')),
    ], noSplit: true));
  }
  for (var k = 0; k < 3; k++) {
    rows5.add(_Row([
      _C(g5[0], _txt(_fa(attachments.length + k + 1))),
      _C(g5[1], _txt('')),
      _C(g5[2], _txt('')),
    ], noSplit: true));
  }
  b.write(_table(g5, rows5));
  b.write(_spacer());
  b.write(_fill(cx, 'سایر مستندات',
      '[سند مالکیت، گردش ثبتی، استعلام‌ها، نقشه‌ها و سایر مدارکی که به آن‌ها استناد شده است]'));

  // --- 5 پاسخ به قرار ---
  b.write(_h1('۵. پاسخ به قرار'));
  const g6 = [3600, 4238, 1800];
  final rows6 = <_Row>[
    _headerRow(g6, ['بند قرار / پرسش', 'پاسخ کارشناس', 'ارجاع به مستند']),
    _Row([
      _C(g6[0], _txt(duty)),
      _C(g6[1], _txt('')),
      _C(g6[2], _txt('')),
    ], noSplit: true),
  ];
  for (var k = 0; k < 2; k++) {
    rows6.add(_Row([for (final w in g6) _C(w, _txt(''))], noSplit: true));
  }
  b.write(_table(g6, rows6));
  b.write(_p('Hint', 'به ازای هر بند قرار یک ردیف؛ هیچ بندی بدون پاسخ نماند.'));

  // --- 6 نتیجه نهایی ---
  b.write(_h1('۶. نتیجه نهایی'));
  b.write(_callout('نظر نهایی کارشناس',
      _fill(cx, 'نتیجه نهایی', '[نظر نهایی، روشن و بدون ابهام، هماهنگ با «نتیجه فوری»]')));
  b.write(_spacer());
  b.write(_p('Body',
      'نظریه فوق بر اساس بررسی‌های فنی انجام‌شده و با رعایت بی‌طرفی ارائه شد و تا پایان رسیدگی قابل تکمیل است.'));

  // signature block
  const g7 = [2800, 2200, 1800, 2838];
  final tall = '${_txt('')}${_txt('')}${_txt('')}';
  b.write(_table(g7, [
    _headerRow(g7, ['نام و نام خانوادگی', 'شماره پروانه / مجوز', 'تاریخ', 'امضا و مهر']),
    _Row([
      _C(g7[0], _fill(cx, 'نام امضاکننده', '[نام کارشناس]')),
      _C(g7[1], _fill(cx, 'شماره پروانه', '[شماره]')),
      _C(g7[2], _fill(cx, 'تاریخ امضا', '[تاریخ]')),
      _C(g7[3], tall),
    ], noSplit: true),
  ]));

  // --- pre-submission checklist (separate page) ---
  b.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
  b.write(_h1('فهرست کنترل پیش از تحویل'));
  b.write(_p('Hint', 'این صفحه برای خود کارشناس است؛ پس از تکمیل، پیش از ارسال به دادگاه آن را حذف کنید.'));
  const items = [
    'پاسخ مستقیم به پرسش قاضی در «نتیجه فوری» آمده و با «نتیجه نهایی» یکسان است.',
    'برای همه بندهای قرار، پاسخ جداگانه نوشته شده است.',
    'اندازه‌ها و برداشت‌های محل با یادداشت‌های بازدید تطبیق داده شد.',
    'مدارک ثبتی، استعلام‌ها و نقشه‌ها پیوست و در بخش مستندات فهرست شده‌اند.',
    'تعداد ابلاغیه‌ها و تاریخ‌ها با پرونده یکی است.',
    'همه [متن‌های داخل کروشه] تکمیل یا حذف شدند.',
    'املا، ارقام و واحدها یک‌بار بازخوانی شد.',
    'مهلت قانونی تحویل رعایت شده یا درخواست تمدید ثبت شده است.',
    'نظریه امضا و مهر شد؛ از پرونده‌ی خود نسخه پشتیبان گرفته شد.',
  ];
  const g8 = [700, _textW - 700];
  b.write(_table(g8, [
    for (final line in items)
      _Row([
        _C(g8[0],
                '<w:p><w:pPr><w:pStyle w:val="TableText"/><w:bidi/><w:jc w:val="center"/></w:pPr>${_checkbox(cx)}</w:p>')
            .mid(),
        _C(g8[1], _txt(line)).mid(),
      ], noSplit: true),
  ]));

  final title = 'نظریه کارشناسی · بایگانی $archive · شعبه $branch';
  return _saveDocx(_writeDocx(b.toString(), title), 'opinion-${_slug(c)}.docx');
}

/// «چک‌لیست بازدید (Word)»: the 8 information items, prefilled from the case.
Future<File> writeSiteChecklist(String caseId) async {
  final db = AppDb.instance;
  final c = await db.getCase(caseId);
  if (c == null) throw StateError(tr('پرونده یافت نشد'));
  final actions = await db.children('actions', caseId, 'done_on ASC, created_at ASC');
  final attachments = await db.children('attachments', caseId, 'created_at ASC');
  final cx = _Ctx();

  final archive = _fa(_s(c, 'archive_no'));
  final branch = _s(c, 'branch');
  final notified = _jalali(_s(c, 'notified_on'));

  var info = 'بایگانی $archive – شعبه $branch – ابلاغ $notified';
  if (_s(c, 'location').isNotEmpty) info += ' – محل: ${_s(c, 'location')}';
  final actionsTxt = [
    for (final a in actions)
      '${_jalali(_s(a, 'done_on'))} ${_actionFa[_s(a, 'kind')] ?? ''}'
          '${_s(a, 'result').isNotEmpty ? ' (${_s(a, 'result')})' : ''}'
  ].join('؛ ');
  final docsTxt = [for (final f in attachments) _s(f, 'file_name')].join('؛ ');

  final rowsIn = <(String, String, int)>[
    ('اطلاعات پرونده', info, 2),
    ('دقیقاً چه چیزی را قاضی خواسته است', _s(c, 'duty'), 3),
    ('ادعای هر یک از طرفین', _s(c, 'parties'), 4),
    ('مدارک موجود', docsTxt, 3),
    ('اقدامات انجام‌شده', actionsTxt, 3),
    ('یافته‌های فنی', '', 5),
    ('نتیجه‌گیری مقدماتی', '', 3),
    ('نقشه‌ها و فایل‌ها', '', 3),
  ];

  const g = [500, 2400, 5738, 1000];
  final rows = <_Row>[_headerRow(g, ['#', 'مورد', 'یادداشت', 'انجام شد'])];
  for (var i = 0; i < rowsIn.length; i++) {
    final r = rowsIn[i];
    final notes = StringBuffer(_txt(r.$2));
    for (var k = 1; k < r.$3; k++) {
      notes.write(_txt(''));
    }
    rows.add(_Row([
      _C(g[0], _txt(_fa(i + 1))).withFill(_pale),
      _C(g[1], _headLbl(r.$1)).withFill(_pale),
      _C(g[2], notes.toString()),
      _C(g[3],
              '<w:p><w:pPr><w:pStyle w:val="TableText"/><w:bidi/><w:jc w:val="center"/></w:pPr>${_checkbox(cx)}</w:p>')
          .mid(),
    ], noSplit: true));
  }

  final b = StringBuffer(_banner('چک‌لیست بازدید محلی', 'پرونده بایگانی $archive، شعبه $branch'));
  b.write(_spacer());
  b.write(_table(g, rows));
  b.write(_spacer());
  const g2 = [3200, 2200, 4238];
  b.write(_table(g2, [
    _Row([
      _C(g2[0], '${_headLbl('تاریخ بازدید')}${_txt('')}'),
      _C(g2[1], '${_headLbl('ساعت')}${_txt('')}'),
      _C(g2[2], '${_headLbl('حاضرین')}${_txt('')}'),
    ], noSplit: true),
  ]));

  final title = 'چک‌لیست بازدید · بایگانی $archive · شعبه $branch';
  return _saveDocx(_writeDocx(b.toString(), title), 'checklist-${_slug(c)}.docx');
}

/// «گزارش کامل با فصل‌ها و جدول‌ها»: case card + notices + actions + payments + attachments.
Future<File> writeCaseReportDocx(String caseId) async {
  final db = AppDb.instance;
  final c = await db.getCase(caseId);
  if (c == null) throw StateError(tr('پرونده یافت نشد'));
  final notices = await db.children('notices', caseId, 'received_on ASC, created_at ASC');
  final actions = await db.children('actions', caseId, 'done_on ASC, created_at ASC');
  final payments = await db.children('payments', caseId, 'paid_on ASC, created_at ASC');
  final attachments = await db.children('attachments', caseId, 'created_at ASC');

  final archive = _fa(_s(c, 'archive_no'));
  final branch = _s(c, 'branch');
  final notified = _jalali(_s(c, 'notified_on'));
  final names = _namesOf(c);
  final expert = [
    _expertFa[_s(c, 'expert_type')] ?? '',
    if (names.isNotEmpty) names.join('، '),
  ].where((s) => s.isNotEmpty).join('، ');

  final wide = <(String, String)>[];
  if (_s(c, 'parties').isNotEmpty) wide.add(('طرفین', _s(c, 'parties')));
  if (_s(c, 'location').isNotEmpty) wide.add(('محل', _s(c, 'location')));
  if (_s(c, 'phone').isNotEmpty && !_hasPartyContacts(c)) wide.add(('شماره تماس', _s(c, 'phone')));
  if (_s(c, 'duty').isNotEmpty) {
    wide.add((_hasChildren(c) ? 'تکلیف کارشناسی اولیه' : 'تکلیف کارشناس', _s(c, 'duty')));
  }
  if (_s(c, 'description').isNotEmpty) wide.add(('توضیحات', _s(c, 'description')));

  final status = _s(c, 'status') == 'open' ? 'باز' : 'تمام‌شده';
  final b = StringBuffer(_banner('گزارش پرونده کارشناسی', 'بایگانی $archive، شعبه $branch، وضعیت: $status'));
  b.write(_spacer());
  b.write(_caseCard([
    ('شماره بایگانی', archive, 'شعبه', branch),
    ('تاریخ ابلاغ', notified, 'نوع کارشناسی', expert),
    ('دستمزد کارشناسی', _feeFa[_s(c, 'fee_status')] ?? '', 'وضعیت پرونده', status),
  ], wide));
  b.write(_spacer());

  b.write(_h2('اخطارها و ابلاغ‌ها'));
  if (notices.isEmpty) {
    b.write(_p('Body', 'موردی ثبت نشده است.'));
  } else {
    const g = [600, 1400, 2100, 900, 4638];
    final rows = <_Row>[_headerRow(g, ['#', 'تاریخ دریافت', 'نوع', 'فوری', 'متن'])];
    for (var i = 0; i < notices.length; i++) {
      final n = notices[i];
      rows.add(_Row([
        _C(g[0], _txt(_fa(i + 1))),
        _C(g[1], _txt(_jalali(_s(n, 'received_on')))),
        _C(g[2], _txt(_noticeFa[_s(n, 'kind')] ?? '')),
        _C(g[3], _txt(((n['urgent'] as num?)?.toInt() ?? 0) == 1 ? 'بله' : '')),
        _C(g[4], _txt(_s(n, 'text'))),
      ], noSplit: true));
    }
    b.write(_table(g, rows));
  }
  b.write(_spacer());

  b.write(_h2('اقدامات انجام‌شده'));
  if (actions.isEmpty) {
    b.write(_p('Body', 'موردی ثبت نشده است.'));
  } else {
    const g = [600, 1300, 1900, 2900, 2938];
    final rows = <_Row>[_headerRow(g, ['#', 'تاریخ', 'اقدام', 'یادداشت', 'نتیجه'])];
    for (var i = 0; i < actions.length; i++) {
      final a = actions[i];
      rows.add(_Row([
        _C(g[0], _txt(_fa(i + 1))),
        _C(g[1], _txt(_jalali(_s(a, 'done_on')))),
        _C(g[2], _txt(_actionFa[_s(a, 'kind')] ?? '')),
        _C(g[3], _txt(_s(a, 'note'))),
        _C(g[4], _txt(_s(a, 'result'))),
      ], noSplit: true));
    }
    b.write(_table(g, rows));
  }
  b.write(_spacer());

  if (payments.isNotEmpty) {
    b.write(_h2('پرداخت‌ها'));
    const g = [600, 2600, 1600, 4838];
    final rows = <_Row>[_headerRow(g, ['#', 'مبلغ', 'تاریخ پرداخت', 'توضیح'])];
    for (var i = 0; i < payments.length; i++) {
      final pay = payments[i];
      rows.add(_Row([
        _C(g[0], _txt(_fa(i + 1))),
        _C(g[1], _txt(_s(pay, 'amount'))),
        _C(g[2], _txt(_jalali(_s(pay, 'paid_on')))),
        _C(g[3], _txt(_s(pay, 'note'))),
      ], noSplit: true));
    }
    b.write(_table(g, rows));
    b.write(_spacer());
  }

  b.write(_h2('پیوست‌ها'));
  if (attachments.isEmpty) {
    b.write(_p('Body', 'پیوستی ثبت نشده است.'));
  } else {
    for (final a in attachments) {
      b.write(_p('Body', '• ${_s(a, 'file_name')}'));
    }
  }

  final title = 'گزارش پرونده · بایگانی $archive · شعبه $branch';
  return _saveDocx(_writeDocx(b.toString(), title), 'report-${_slug(c)}.docx');
}

// ---------- package ----------

String _field(String instr, String sample) =>
    '<w:fldSimple w:instr=" $instr "><w:r><w:rPr><w:rtl/></w:rPr><w:t>$sample</w:t></w:r></w:fldSimple>';

String _stylesXml() {
  const font = '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="B Nazanin"/>';
  String ps(String id, String name, String based, String ppr, String rpr) =>
      '<w:style w:type="paragraph" w:styleId="$id"><w:name w:val="$name"/><w:basedOn w:val="$based"/>'
      '<w:qFormat/><w:pPr>$ppr</w:pPr><w:rPr>$rpr</w:rPr></w:style>';
  String sz(int n) => '<w:sz w:val="$n"/><w:szCs w:val="$n"/>';
  const bold = '<w:b/><w:bCs/>';
  String col(String c) => '<w:color w:val="$c"/>';

  final x = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles $_ns>'
    '<w:docDefaults><w:rPrDefault><w:rPr>$font${sz(26)}<w:lang w:val="en-US" w:bidi="fa-IR"/></w:rPr></w:rPrDefault>'
    '<w:pPrDefault><w:pPr><w:spacing w:after="100" w:line="340" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
    '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/>'
    '<w:pPr><w:bidi/></w:pPr><w:rPr><w:rtl/></w:rPr></w:style>'
    '<w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont">'
    '<w:name w:val="Default Paragraph Font"/><w:uiPriority w:val="1"/><w:semiHidden/></w:style>',
  );
  x.write(ps('Body', 'Body Text', 'Normal', '<w:jc w:val="both"/>', ''));
  x.write(ps(
      'Heading1',
      'heading 1',
      'Normal',
      '<w:keepNext/><w:keepLines/><w:pBdr><w:bottom w:val="single" w:sz="12" w:space="4" w:color="$_gold"/></w:pBdr>'
          '<w:spacing w:before="360" w:after="140"/><w:outlineLvl w:val="0"/>',
      '$bold${col(_navy)}${sz(34)}'));
  x.write(ps(
      'Heading2',
      'heading 2',
      'Normal',
      '<w:keepNext/><w:keepLines/><w:spacing w:before="220" w:after="80"/><w:outlineLvl w:val="1"/>',
      '$bold${col('2E6F8E')}${sz(28)}'));
  x.write(ps('BannerTitle', 'Banner Title', 'Normal', '<w:spacing w:before="220" w:after="40"/>',
      '$bold${col('FFFFFF')}${sz(56)}'));
  x.write(ps('BannerSub', 'Banner Subtitle', 'Normal', '<w:spacing w:after="220"/>',
      '${col('E8D48A')}${sz(24)}'));
  x.write(ps('CalloutLabel', 'Callout Label', 'Normal',
      '<w:keepNext/><w:spacing w:before="60" w:after="40"/>', '$bold${col('8A6D00')}${sz(22)}'));
  x.write(ps('StatNum', 'Stat Number', 'Normal', '<w:spacing w:before="80" w:after="0"/>',
      '$bold${col(_navy)}${sz(44)}'));
  x.write(ps('StatLabel', 'Stat Label', 'Normal', '<w:spacing w:after="80"/>',
      '${col('5A6A7F')}${sz(20)}'));
  x.write(ps('TableText', 'Table Text', 'Normal',
      '<w:spacing w:after="20" w:line="276" w:lineRule="auto"/>', sz(22)));
  x.write(ps('TableHead', 'Table Head', 'Normal',
      '<w:keepNext/><w:spacing w:after="20" w:line="276" w:lineRule="auto"/>',
      '$bold${col('FFFFFF')}${sz(22)}'));
  x.write(ps('TableLabel', 'Table Label', 'Normal',
      '<w:spacing w:after="20" w:line="276" w:lineRule="auto"/>', '$bold${col(_navy)}${sz(21)}'));
  x.write(ps('Hint', 'Hint', 'Normal', '<w:spacing w:before="40" w:after="60"/>',
      '<w:i/><w:iCs/>${col('6B7785')}${sz(19)}'));
  x.write(ps('Spacer', 'Spacer', 'Normal', '<w:spacing w:after="0" w:line="200" w:lineRule="exact"/>', sz(8)));
  x.write(ps(
      'Header',
      'header',
      'Normal',
      '<w:pBdr><w:bottom w:val="single" w:sz="6" w:space="4" w:color="$_grid"/></w:pBdr><w:spacing w:after="0"/>',
      '${col('5A6A7F')}${sz(18)}'));
  x.write(ps(
      'Footer',
      'footer',
      'Normal',
      '<w:pBdr><w:top w:val="single" w:sz="6" w:space="4" w:color="$_grid"/></w:pBdr>'
          '<w:spacing w:after="0"/><w:jc w:val="center"/>',
      '${col('5A6A7F')}${sz(18)}'));
  x.write('<w:style w:type="character" w:styleId="Placeholder"><w:name w:val="Placeholder Text"/><w:qFormat/>'
      '<w:rPr><w:i/><w:iCs/><w:color w:val="7A7A7A"/>'
      '<w:shd w:val="clear" w:color="auto" w:fill="FFF3C4"/></w:rPr></w:style>');
  x.write('</w:styles>');
  return x.toString();
}

/// Wraps body content into a complete RTL A4 .docx package with header/footer.
Uint8List _writeDocx(String body, String runningTitle) {
  final document = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document $_ns><w:body>$body'
      '<w:sectPr><w:headerReference w:type="default" r:id="rId2"/>'
      '<w:footerReference w:type="default" r:id="rId3"/>'
      '<w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1300" w:right="1134" w:bottom="1200" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/>'
      '<w:bidi/></w:sectPr></w:body></w:document>';
  final header = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:hdr $_ns>'
      '${_p('Header', runningTitle)}</w:hdr>';
  final footer = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:ftr $_ns>'
      '${_para('Footer', '${_run('صفحه ')}${_field('PAGE', '1')}${_run(' از ')}${_field('NUMPAGES', '1')}')}'
      '</w:ftr>';
  final core = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
      'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
      '<dc:title>${_esc(runningTitle)}</dc:title><dc:creator>Moxarea</dc:creator></cp:coreProperties>';

  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>'
      '<Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>'
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
      '</Types>';
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
      '</Relationships>';
  const docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>'
      '</Relationships>';

  final parts = <String, String>{
    '[Content_Types].xml': contentTypes,
    '_rels/.rels': rels,
    'docProps/core.xml': core,
    'word/document.xml': document,
    'word/_rels/document.xml.rels': docRels,
    'word/styles.xml': _stylesXml(),
    'word/header1.xml': header,
    'word/footer1.xml': footer,
  };
  final arc = Archive();
  for (final e in parts.entries) {
    final bytes = utf8.encode(e.value);
    arc.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(arc));
}
