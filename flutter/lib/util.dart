import 'package:shamsi_date/shamsi_date.dart';
import 'i18n.dart';
import 'settings.dart';

const _fa = '۰۱۲۳۴۵۶۷۸۹';
const _ar = '٠١٢٣٤٥٦٧٨٩';

String toLatinDigits(String s) {
  var r = s;
  for (var i = 0; i < 10; i++) {
    r = r.replaceAll(_fa[i], '$i').replaceAll(_ar[i], '$i');
  }
  return r;
}

String toFaDigits(String s) {
  if (AppSettings.instance.language != 'fa') return s; // English UI keeps Latin digits
  var r = s;
  for (var i = 0; i < 10; i++) {
    r = r.replaceAll('$i', _fa[i]);
  }
  return r;
}

String todayIso() => DateTime.now().toIso8601String().substring(0, 10);

/// Whole days elapsed since an ISO date (negative when the date is in the
/// future); null when the date is missing or unparseable.
int? daysSince(String? iso) {
  if (iso == null || iso.length < 10) return null;
  try {
    final d = DateTime.parse(iso.substring(0, 10));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return today.difference(DateTime(d.year, d.month, d.day)).inDays;
  } catch (_) {
    return null;
  }
}

/// "۱۲ روز از ابلاغ" / "امروز" / "۳ روز دیگر" for a notified_on date;
/// empty string when the date is unknown.
String notifiedAgoLabel(String? iso) {
  final n = daysSince(iso);
  if (n == null) return '';
  if (n > 0) return tr('{n} روز از ابلاغ', {'n': toFaDigits('$n')});
  if (n == 0) return tr('امروز');
  return tr('{n} روز دیگر', {'n': toFaDigits('${-n}')});
}

/// Gregorian ISO (yyyy-mm-dd) -> Jalali display string with Persian digits.
String isoToJalali(String? iso) {
  if (iso == null || iso.length < 10) return '';
  try {
    final j = Jalali.fromDateTime(DateTime.parse(iso.substring(0, 10)));
    final mm = j.month.toString().padLeft(2, '0');
    final dd = j.day.toString().padLeft(2, '0');
    return toFaDigits('${j.year}/$mm/$dd');
  } catch (_) {
    return '';
  }
}

/// Jalali user input (yyyy/mm/dd, any digits) -> Gregorian ISO, or null if invalid.
String? jalaliToIso(String input) {
  final s = toLatinDigits(input.trim());
  final m = RegExp(r'^(\d{4})[/\-.](\d{1,2})[/\-.](\d{1,2})$').firstMatch(s);
  if (m == null) return null;
  try {
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final dt = Jalali(y, mo, d).toDateTime();
    // Round-trip check rejects impossible dates such as 1405/13/40.
    final back = Jalali.fromDateTime(dt);
    if (back.year != y || back.month != mo || back.day != d) return null;
    return dt.toIso8601String().substring(0, 10);
  } catch (_) {
    return null;
  }
}
