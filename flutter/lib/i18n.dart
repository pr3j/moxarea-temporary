import 'en.dart';
import 'settings.dart';

/// Translate a UI string. The Persian text *is* the key (same approach as the desktop app); English
/// comes from `en.dart`. `{name}` placeholders are filled from [vars]. Unknown keys fall back to the key.
/// `python3 tool/check_i18n.py` fails if a string used in the source has no English entry.
String tr(String fa, [Map<String, Object?>? vars]) {
  var s = AppSettings.instance.language == 'en' ? (en[fa] ?? fa) : fa;
  if (vars != null) {
    vars.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  }
  return s;
}
