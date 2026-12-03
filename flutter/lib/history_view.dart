import 'i18n.dart';
import 'util.dart';

/// Turns the technical `history.log` events (English keys on disk) into a
/// friendly sentence in the user's language. Mirrors the desktop app.
String _itemName(String table) {
  switch (table) {
    case 'notices':
      return tr('اخطار');
    case 'actions':
      return tr('اقدام');
    case 'payments':
      return tr('پرداخت');
    case 'attachments':
      return tr('پیوست');
    case 'notes':
      return tr('یادداشت');
    case 'todos':
      return tr('کار');
    case 'templates':
      return tr('قالب');
    default:
      return tr('پرونده');
  }
}

String historyText(Map<String, dynamic> e) {
  final table = '${e['table'] ?? ''}';
  final name = '${e['name'] ?? ''}';
  switch (e['kind']) {
    case 'attach':
      return tr('پیوست «{name}» افزوده شد', {'name': name});
    case 'download':
      return tr('نسخه‌ای از «{name}» ذخیره شد', {'name': name});
    case 'supplement':
      return tr('نظریه تکمیلی ساخته شد');
    case 'create':
      return table == 'cases' ? tr('پرونده ساخته شد') : tr('«{item}» ثبت شد', {'item': _itemName(table)});
    case 'save':
      return table == 'cases' ? tr('پرونده ویرایش شد') : tr('«{item}» ویرایش شد', {'item': _itemName(table)});
    case 'remove':
      return table == 'cases' ? tr('پرونده حذف شد') : tr('«{item}» حذف شد', {'item': _itemName(table)});
    default:
      return '${e['text'] ?? ''}';
  }
}

/// `2026-10-19T05:15:33Z` -> `۱۴۰۵/۰۷/۲۷ − ۰۸:۴۵` (local time) in the UI language.
String historyWhen(String? at) {
  if (at == null || at.isEmpty) return '';
  final date = isoToJalali(at);
  try {
    final d = DateTime.parse(at).toLocal();
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    final time = toFaDigits('$hh:$mm');
    return date.isEmpty ? time : '$date − $time';
  } catch (_) {
    return date;
  }
}
