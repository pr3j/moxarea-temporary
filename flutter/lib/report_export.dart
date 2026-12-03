import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'db.dart';
import 'i18n.dart';
import 'labels.dart';
import 'util.dart';

/// A plain table (title + headers + rows) shared by every export format. Both a
/// single case and the whole filtered case list are exported through this.
class TableReport {
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  const TableReport({required this.title, required this.headers, required this.rows});
}

/// Section / item / detail rows for a single case.
class CaseReport extends TableReport {
  final String archiveNo;
  final String branch;
  const CaseReport({
    required this.archiveNo,
    required this.branch,
    required super.title,
    required super.headers,
    required super.rows,
  });

  String get slug => 'case-${archiveNo.isEmpty ? 'report' : archiveNo}';
}

/// The duty chain of a case (n=0 initial, n>0 supplementary), falling back to
/// the legacy single `duty` column.
List<(int, String)> dutiesOf(DbRow c) {
  final out = <(int, String)>[];
  try {
    final v = jsonDecode((c['duties'] as String?) ?? '[]');
    if (v is List) {
      for (final x in v) {
        if (x is Map) {
          final text = (x['text'] ?? '').toString().trim();
          if (text.isNotEmpty) out.add(((x['n'] as num?)?.toInt() ?? 0, text));
        }
      }
    }
  } catch (_) {}
  if (out.isEmpty) {
    final d = ((c['duty'] as String?) ?? '').trim();
    if (d.isNotEmpty) out.add((0, d));
  }
  return out;
}

bool hasSupplementary(DbRow c) {
  final duties = (c['duties'] as String?) ?? '';
  return (duties.isNotEmpty && duties != '[]') || ((c['branch_of'] as String?)?.isNotEmpty ?? false);
}

List<String> _namesOf(Object? raw) {
  try {
    final l = jsonDecode((raw as String?) ?? '[]');
    if (l is List) return [for (final n in l) if (n is String && n.trim().isNotEmpty) n.trim()];
  } catch (_) {}
  return [];
}

/// Loads a case + its children and flattens them into a report table (mirrors the desktop).
Future<CaseReport> buildCaseReport(String caseId) async {
  final db = AppDb.instance;
  final c = await db.getCase(caseId);
  if (c == null) throw StateError(tr('پرونده یافت نشد'));
  final notices = await db.children('notices', caseId, 'received_on DESC');
  final actions = await db.children('actions', caseId, 'done_on DESC');
  final payments = await db.children('payments', caseId, 'created_at DESC');
  final atts = await db.children('attachments', caseId, 'created_at DESC');
  final notes = await db.scoped('notes', caseId);
  final todos = await db.scoped('todos', caseId);

  final rows = <List<String>>[];
  final archiveNo = '${c['archive_no']}';
  final branch = '${c['branch']}';

  final info = <List<String>>[
    [tr('شعبه:'), branch],
    [tr('تاریخ ابلاغ:'), isoToJalali(c['notified_on'] as String?)],
    [
      tr('نوع کارشناسی:'),
      [tr(expertTypes[c['expert_type']] ?? ''), _namesOf(c['expert_names']).join('، ')]
          .where((e) => e.isNotEmpty)
          .join('، '),
    ],
    [tr('دستمزد کارشناسی'), tr(feeStatuses[c['fee_status']] ?? '')],
    [tr('وضعیت'), c['status'] == 'done' ? tr('تمام‌شده') : tr('باز')],
  ];
  if ((c['location'] as String?)?.isNotEmpty ?? false) info.add([tr('محل:'), c['location'] as String]);
  if ((c['parties'] as String?)?.isNotEmpty ?? false) info.add([tr('طرفین:'), c['parties'] as String]);
  if ((c['phone'] as String?)?.isNotEmpty ?? false) info.add([tr('شماره تماس'), c['phone'] as String]);
  final sup = hasSupplementary(c);
  for (final d in dutiesOf(c)) {
    final label = d.$1 > 0
        ? tr('نظریه تکمیلی {n}:', {'n': toFaDigits('${d.$1}')})
        : sup
            ? tr('تکلیف کارشناسی اولیه:')
            : tr('تکلیف کارشناس:');
    info.add([label, d.$2]);
  }
  if ((c['description'] as String?)?.isNotEmpty ?? false) info.add([tr('توضیحات:'), c['description'] as String]);
  for (final r in info) {
    rows.add([tr('اطلاعات پرونده'), r[0].replaceAll(RegExp(r':$'), ''), r[1]]);
  }

  for (final n in notices) {
    rows.add([
      tr('اخطارها و ابلاغ‌ها'),
      isoToJalali(n['received_on'] as String?),
      [
        tr(noticeKinds[n['kind']] ?? ''),
        (n['urgent'] as int?) == 1 ? '(${tr('فوری')})' : '',
        (n['text'] as String?) ?? '',
      ].where((e) => e.isNotEmpty).join(' '),
    ]);
  }
  for (final a in actions) {
    rows.add([
      tr('اقدامات (ثبتی، استعلام، بازدید...)'),
      isoToJalali(a['done_on'] as String?),
      [
        tr(actionKinds[a['kind']] ?? ''),
        (a['note'] as String?) ?? '',
        (a['result'] as String?)?.isNotEmpty == true ? '→ ${a['result']}' : '',
      ].where((e) => e.isNotEmpty).join('، '),
    ]);
  }
  for (final pay in payments) {
    rows.add([
      tr('پرداخت‌ها'),
      isoToJalali(pay['paid_on'] as String?),
      [
        pay['amount'] ?? '',
        tr(paymentDestinations[pay['destination']] ?? ''),
        pay['note'] ?? '',
      ].where((e) => '$e'.isNotEmpty).join('، '),
    ]);
  }
  for (final nt in notes) {
    rows.add([tr('یادداشت‌ها'), isoToJalali(_dateOf(nt)), (nt['body'] as String?) ?? '']);
  }
  for (final t in todos) {
    rows.add([
      tr('کارها'),
      (t['done'] as int?) == 1 ? tr('انجام شد') : '',
      (t['text'] as String?) ?? '',
    ]);
  }
  for (final f in atts) {
    rows.add([tr('پیوست‌ها'), (f['file_name'] as String?) ?? '', '']);
  }

  return CaseReport(
    archiveNo: archiveNo,
    branch: branch,
    title: '${tr('پرونده بایگانی')} $archiveNo، $branch',
    headers: [tr('بخش'), tr('مورد'), tr('توضیح')],
    rows: rows,
  );
}

String _dateOf(DbRow r) {
  final raw = (r['updated_at'] ?? r['created_at']) as String?;
  return raw == null || raw.length < 10 ? '' : raw.substring(0, 10);
}

String _xml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

// ---------------------------------------------------------------- plain / markdown / csv
String buildPlainText(TableReport r) =>
    [r.title, '', ...[for (final row in r.rows) row.join('  |  ')]].join('\r\n');

/// RFC-4180 CSV with a BOM-friendly BOM added by the caller.
String buildCsv(TableReport r) => [
      r.headers,
      ...r.rows,
    ].map((row) => row.map((c) => '"${c.replaceAll('"', '""')}"').join(',')).join('\r\n');

String buildMarkdown(TableReport r) => [
      '# ${r.title}',
      '',
      '| ${r.headers.join(' | ')} |',
      '| ${r.headers.map((_) => '---').join(' | ')} |',
      for (final row in r.rows)
        '| ${row.map((c) => c.replaceAll('|', '\\|').replaceAll('\n', ' ')).join(' | ')} |',
    ].join('\n');

// ---------------------------------------------------------------- docx (OOXML)
Uint8List buildDocxBytes(TableReport r) {
  final b = StringBuffer();
  b.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
  b.write('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>');

  b.write('<w:p><w:pPr><w:bidi/><w:jc w:val="right"/><w:rPr><w:rtl/><w:b/><w:sz w:val="32"/></w:rPr></w:pPr>'
      '<w:r><w:rPr><w:rtl/><w:b/><w:sz w:val="32"/></w:rPr><w:t xml:space="preserve">${_xml(r.title)}</w:t></w:r></w:p>');

  const widths = [2400, 2600, 4400];
  b.write('<w:tbl><w:tblPr><w:bidiVisual/><w:tblW w:w="9400" w:type="dxa"/><w:tblBorders>'
      '<w:top w:val="single" w:sz="4" w:color="808080"/><w:left w:val="single" w:sz="4" w:color="808080"/>'
      '<w:bottom w:val="single" w:sz="4" w:color="808080"/><w:right w:val="single" w:sz="4" w:color="808080"/>'
      '<w:insideH w:val="single" w:sz="4" w:color="808080"/><w:insideV w:val="single" w:sz="4" w:color="808080"/>'
      '</w:tblBorders></w:tblPr><w:tblGrid>${widths.map((w) => '<w:gridCol w:w="$w"/>').join()}</w:tblGrid>');

  String cell(String text, int i, {bool header = false}) =>
      '<w:tc><w:tcPr><w:tcW w:w="${widths[i]}" w:type="dxa"/></w:tcPr>'
      '<w:p><w:pPr><w:bidi/><w:jc w:val="right"/>${header ? '<w:rPr><w:rtl/><w:b/></w:rPr>' : '<w:rPr><w:rtl/></w:rPr>'}</w:pPr>'
      '<w:r><w:rPr><w:rtl/>${header ? '<w:b/>' : ''}</w:rPr><w:t xml:space="preserve">${_xml(text)}</w:t></w:r></w:p></w:tc>';

  b.write('<w:tr>${[for (var i = 0; i < r.headers.length; i++) cell(r.headers[i], i, header: true)].join()}</w:tr>');
  for (final row in r.rows) {
    b.write('<w:tr>${[for (var i = 0; i < 3; i++) cell(i < row.length ? row[i] : '', i)].join()}</w:tr>');
  }
  b.write('</w:tbl>');
  b.write('<w:sectPr><w:bidi/></w:sectPr>');
  b.write('</w:body></w:document>');

  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '</Types>';
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';
  const docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';
  const styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>'
      '<w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr></w:rPrDefault></w:docDefaults></w:styles>';

  return _zip({
    '[Content_Types].xml': contentTypes,
    '_rels/.rels': rels,
    'word/document.xml': b.toString(),
    'word/_rels/document.xml.rels': docRels,
    'word/styles.xml': styles,
  });
}

// ---------------------------------------------------------------- xlsx (OOXML)
Uint8List buildXlsxBytes(TableReport r, {String? sheetName}) {
  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '</Types>';
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';
  final workbook = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="${_xml(sheetName ?? tr('پرونده'))}" sheetId="1" r:id="rId1"/></sheets></workbook>';
  const wbRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '</Relationships>';

  String cell(int col, int row, String v, {bool bold = false}) {
    final ref = '${String.fromCharCode(65 + col)}$row';
    final s = bold ? ' s="1"' : '';
    return '<c r="$ref"$s t="inlineStr"><is><t xml:space="preserve">${_xml(v)}</t></is></c>';
  }

  final sb = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews>'
      '<cols><col min="1" max="1" width="20"/><col min="2" max="2" width="24"/><col min="3" max="3" width="70"/></cols>'
      '<sheetData>');
  sb.write('<row r="1">${[for (var i = 0; i < r.headers.length; i++) cell(i, 1, r.headers[i], bold: true)].join()}</row>');
  var n = 2;
  for (final row in r.rows) {
    sb.write('<row r="$n">${[for (var i = 0; i < 3; i++) cell(i, n, i < row.length ? row[i] : '')].join()}</row>');
    n++;
  }
  sb.write('</sheetData></worksheet>');

  const styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
      '<fills count="1"><fill><patternFill patternType="none"/></fill></fills>'
      '<borders count="1"><border/></borders>'
      '<cellStyleXfs count="1"><xf/></cellStyleXfs>'
      '<cellXfs count="2"><xf/><xf fontId="1" applyFont="1"/></cellXfs></styleSheet>';

  return _zip({
    '[Content_Types].xml': contentTypes,
    '_rels/.rels': rels,
    'xl/workbook.xml': workbook,
    'xl/_rels/workbook.xml.rels': wbRels,
    'xl/worksheets/sheet1.xml': sb.toString(),
    'xl/styles.xml': styles,
  });
}

Uint8List _zip(Map<String, String> parts) {
  final arc = Archive();
  for (final e in parts.entries) {
    final bytes = utf8.encode(e.value);
    arc.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(arc));
}

// ---------------------------------------------------------------- pdf
/// Typographic glyphs the bundled Dana font lacks; mapped to supported equivalents.
const _pdfGlyphFixes = {
  '\u2014': '-',
  '\u2013': '-',
  '\u2011': '-',
  '\u2192': '>',
  '\u2190': '<',
  '\u2022': '.',
  '\u2026': '...',
  '\u2205': '-',
};

String _pdfReady(String s) {
  var out = s;
  for (final e in _pdfGlyphFixes.entries) {
    out = out.replaceAll(e.key, e.value);
  }
  return out;
}

Future<Uint8List> buildPdfBytes(TableReport r, {Uint8List? fontBytes}) async {
  final Uint8List data;
  if (fontBytes != null) {
    data = fontBytes;
  } else {
    final bd = await rootBundle.load('assets/fonts/Dana2_Variable.ttf');
    data = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
  }
  final base = pw.Font.ttf(ByteData.view(data.buffer, data.offsetInBytes, data.lengthInBytes));
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: base, bold: base, italic: base, boldItalic: base));
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    margin: const pw.EdgeInsets.all(24),
    build: (ctx) => [
      pw.Header(level: 0, text: _pdfReady(r.title)),
      pw.SizedBox(height: 8),
      pw.TableHelper.fromTextArray(
        headers: [for (final h in r.headers) _pdfReady(h)],
        data: [for (final row in r.rows) [for (final c in row) _pdfReady(c)]],
        border: pw.TableBorder.all(color: PdfColors.grey500, width: .5),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        headerStyle: pw.TextStyle(font: base, fontWeight: pw.FontWeight.bold, fontSize: 10),
        cellStyle: pw.TextStyle(font: base, fontSize: 9),
        headerAlignment: pw.Alignment.centerRight,
        cellAlignment: pw.Alignment.centerRight,
      ),
    ],
  ));
  return doc.save();
}

// ---------------------------------------------------------------- dispatcher
const caseExportFormats = ['pdf', 'xlsx', 'docx', 'md', 'txt'];
const listExportFormats = ['pdf', 'xlsx', 'csv', 'md', 'txt'];

/// Builds the requested format for the whole filtered case list.
Future<File> writeListExport({
  required String title,
  required List<String> headers,
  required List<List<String>> rows,
  required String format,
  required String stem,
}) async {
  final r = TableReport(title: title, headers: headers, rows: rows);
  final dir = await getTemporaryDirectory();
  switch (format) {
    case 'pdf':
      return _writeBytes(p.join(dir.path, '$stem.pdf'), await buildPdfBytes(r));
    case 'xlsx':
      return _writeBytes(
          p.join(dir.path, '$stem.xlsx'), buildXlsxBytes(r, sheetName: tr('فهرست پرونده‌ها')));
    case 'csv':
      return _writeBytes(
          p.join(dir.path, '$stem.csv'), Uint8List.fromList(utf8.encode('\uFEFF${buildCsv(r)}')));
    case 'md':
      return _writeBytes(
          p.join(dir.path, '$stem.md'), Uint8List.fromList(utf8.encode('\uFEFF${buildMarkdown(r)}')));
    default:
      return _writeBytes(
          p.join(dir.path, '$stem.txt'), Uint8List.fromList(utf8.encode('\uFEFF${buildPlainText(r)}')));
  }
}

/// Builds the requested format for a case and returns the temporary file.
Future<File> writeCaseExport(String caseId, String format) async {
  final r = await buildCaseReport(caseId);
  final dir = await getTemporaryDirectory();
  switch (format) {
    case 'pdf':
      return _writeBytes(p.join(dir.path, '${r.slug}.pdf'), await buildPdfBytes(r));
    case 'xlsx':
      return _writeBytes(p.join(dir.path, '${r.slug}.xlsx'), buildXlsxBytes(r));
    case 'docx':
      return _writeBytes(p.join(dir.path, '${r.slug}.docx'), buildDocxBytes(r));
    case 'md':
      return _writeBytes(
          p.join(dir.path, '${r.slug}.md'), Uint8List.fromList(utf8.encode('\uFEFF${buildMarkdown(r)}')));
    default:
      return _writeBytes(
          p.join(dir.path, '${r.slug}.txt'), Uint8List.fromList(utf8.encode('\uFEFF${buildPlainText(r)}')));
  }
}

Future<File> _writeBytes(String path, List<int> bytes) =>
    File(path).writeAsBytes(bytes, flush: true);
