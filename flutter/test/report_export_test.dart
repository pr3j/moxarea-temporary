import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxarea/report_export.dart';

void main() {
  final report = CaseReport(
    archiveNo: '1234',
    branch: 'شعبه تهران',
    title: 'پرونده بایگانی 1234 — شعبه تهران',
    headers: ['بخش', 'مورد', 'توضیح'],
    rows: [
      ['اطلاعات پرونده', 'شعبه', 'شعبه تهران'],
      ['اخطارها و ابلاغ‌ها', '1405/01/02', 'ابلاغ دادگاه'],
      ['پیوست‌ها', 'photo.jpg', ''],
    ],
  );

  test('plain text and markdown contain all rows', () {
    expect(buildPlainText(report), contains('شعبه تهران'));
    expect(buildPlainText(report), contains('ابلاغ دادگاه'));
    expect(buildMarkdown(report), contains('| بخش | مورد | توضیح |'));
    expect(buildMarkdown(report), contains('photo.jpg'));
  });

  test('docx is a valid OOXML zip with a document part', () {
    final arc = ZipDecoder().decodeBytes(buildDocxBytes(report));
    expect(arc.findFile('[Content_Types].xml'), isNotNull);
    final doc = arc.findFile('word/document.xml')!;
    final xml = utf8.decode(doc.content as List<int>);
    expect(xml, contains('w:document'));
    expect(xml, contains('شعبه تهران'));
    expect(xml, contains('ابلاغ دادگاه'));
  });

  test('xlsx is a valid OOXML zip with a worksheet', () {
    final arc = ZipDecoder().decodeBytes(buildXlsxBytes(report));
    expect(arc.findFile('xl/workbook.xml'), isNotNull);
    final sheet = arc.findFile('xl/worksheets/sheet1.xml')!;
    final xml = utf8.decode(sheet.content as List<int>);
    expect(xml, contains('rightToLeft="1"'));
    expect(xml, contains('شعبه تهران'));
    expect(xml, contains('photo.jpg'));
  });

  test('case-list tables export to csv and xlsx', () {
    const list = TableReport(
      title: 'فهرست پرونده‌ها',
      headers: ['شماره بایگانی', 'نام شعبه'],
      rows: [
        ['1405-12', 'شعبه تهران'],
        ['1405-13', 'شعبه کرج'],
      ],
    );
    expect(buildCsv(list), '"شماره بایگانی","نام شعبه"\r\n"1405-12","شعبه تهران"\r\n"1405-13","شعبه کرج"');
    expect(buildMarkdown(list), contains('| شماره بایگانی | نام شعبه |'));
    final arc = ZipDecoder().decodeBytes(buildXlsxBytes(list, sheetName: 'فهرست پرونده‌ها'));
    final sheet = utf8.decode(arc.findFile('xl/worksheets/sheet1.xml')!.content as List<int>);
    expect(sheet, contains('شعبه کرج'));
  });

  test('pdf renders with the bundled Persian font', () async {
    final font = File('assets/fonts/Dana2_Variable.ttf');
    expect(font.existsSync(), isTrue, reason: 'Dana font asset must be bundled');
    final bytes = await buildPdfBytes(report, fontBytes: font.readAsBytesSync());
    expect(bytes.length, greaterThan(1000));
    expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
  });
}
