import 'package:flutter/material.dart';
import 'i18n.dart';

/// Asks for the passphrase of an encrypted backup. Returns null if cancelled.
Future<String?> askPassphrase(BuildContext context, {String? title}) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title ?? tr('رمز عبور پشتیبان')),
      content: TextField(
        controller: c,
        obscureText: true,
        autofocus: true,
        decoration: InputDecoration(border: OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('انصراف'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('تأیید'))),
      ],
    ),
  );
}

/// Chooses how to export: encrypted with a passphrase (>= 8 chars) or a plain ZIP.
/// Returns (cancelled: true) if dismissed; pass == null means plain ZIP.
Future<({bool cancelled, String? pass})> chooseExport(BuildContext context) async {
  var encrypted = true;
  final p1 = TextEditingController();
  final p2 = TextEditingController();
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final ok = !encrypted || (p1.text.runes.length >= 8 && p1.text == p2.text);
        return AlertDialog(
          title: Text(tr('خروجی پشتیبان')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('رمزگذاری پشتیبان (پیشنهادی)')),
                value: encrypted,
                onChanged: (v) => setS(() => encrypted = v),
              ),
              if (encrypted) ...[
                TextField(
                  controller: p1,
                  obscureText: true,
                  onChanged: (_) => setS(() {}),
                  decoration: InputDecoration(
                      labelText: tr('رمز (حداقل ۸ نویسه)'), border: OutlineInputBorder()),
                ),
                SizedBox(height: 8),
                TextField(
                  controller: p2,
                  obscureText: true,
                  onChanged: (_) => setS(() {}),
                  decoration: InputDecoration(
                      labelText: tr('تکرار رمز'), border: OutlineInputBorder()),
                ),
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(tr('رمزگذاری روی گوشی چند ثانیه طول می‌کشد.'),
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                ),
              ] else
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    tr('فایل ZIP ساده رمزگذاری نشده است و همه چیز در آن خوانا است. فقط برای انتقال استفاده و بعد حذفش کنید.'),
                    style: TextStyle(color: Colors.deepOrange),
                  ),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
            FilledButton(
                onPressed: ok ? () => Navigator.pop(ctx, true) : null, child: Text(tr('ادامه'))),
          ],
        );
      },
    ),
  );
  if (res != true) return (cancelled: true, pass: null);
  return (cancelled: false, pass: encrypted ? p1.text : null);
}
