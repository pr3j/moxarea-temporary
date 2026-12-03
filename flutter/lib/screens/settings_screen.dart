import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../auth.dart';
import '../db.dart';
import '../i18n.dart';
import '../main.dart' show restartApp;
import '../settings.dart';
import '../util.dart';
import 'auth_screen.dart';
import 'theme_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppSettings.instance,
        builder: (context, _) {
          final s = AppSettings.instance;
          Widget header(String t) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                child: Text(t, style: Theme.of(context).textTheme.titleSmall),
              );
          return Scaffold(
            appBar: AppBar(title: Text(tr('تنظیمات'))),
            body: ListView(children: [
              header(tr('زبان')),
              RadioListTile<String>(
                value: 'fa',
                groupValue: s.language,
                title: const Text('فارسی'),
                onChanged: (v) => s.update(language: v),
              ),
              RadioListTile<String>(
                value: 'en',
                groupValue: s.language,
                title: const Text('English'),
                onChanged: (v) => s.update(language: v),
              ),
              const Divider(),
              header(tr('امنیت')),
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: Text(tr('روش‌های ورود')),
                subtitle: Text(tr('چند مرحله برای باز کردن قفل برنامه')),
                trailing: const Icon(Icons.chevron_left),
                onTap: () =>
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthLineupScreen())),
              ),
              const Divider(),
              header(tr('پوسته')),
              ListTile(
                leading: _Palette(s.colorsOf(s.themeId)),
                title: Text(tr('پوسته (Theme Studio)')),
                subtitle: Text(tr(s.themeById(s.themeId).name)),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => const ThemeStudioScreen())),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.contrast),
                title: Text(tr('کنتراست بالا (لبه‌ها و متن واضح‌تر)')),
                subtitle: Text(tr('روی هر پوسته‌ای اعمال می‌شود.')),
                value: s.highContrast,
                onChanged: (v) => s.update(highContrast: v),
              ),
              const Divider(),
              header(tr('فهرست پرونده‌ها')),
              ListTile(
                title: Text(tr('تعداد در هر صفحه')),
                trailing: DropdownButton<int>(
                  value: AppSettings.pageSizes.contains(s.pageSize) ? s.pageSize : 20,
                  items: [
                    for (final n in AppSettings.pageSizes)
                      DropdownMenuItem(value: n, child: Text(toFaDigits('$n')))
                  ],
                  onChanged: (v) {
                    if (v != null) s.update(pageSize: v);
                  },
                ),
              ),
              const Divider(),
              header(tr('قلم‌ها')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                    tr('قلم دلخواه را از گوشی وارد کنید و برای هر بخش برنامه انتخاب کنید. قلم پیش‌فرض «دانا» است.'),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
              for (final f in s.fonts)
                ListTile(
                  leading: const Icon(Icons.font_download_outlined),
                  title: Text(f['family'] ?? f['id'] ?? ''),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: tr('حذف قلم'),
                    onPressed: () => s.removeFont(f['id']!),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(tr('افزودن قلم (ttf, otf, woff, woff2)')),
                onTap: () async {
                  final res = await FilePicker.pickFiles(
                      type: FileType.custom, allowedExtensions: ['ttf', 'otf', 'woff', 'woff2']);
                  if (res.isEmpty) return;
                  final path = res.single.path;
                  if (path == null) return;
                  final err = await s.importFont(path, res.single.name);
                  if (!context.mounted) return;
                  if (err != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr('قلم پشتیبانی نمی‌شود یا خوانده نشد'))));
                  }
                },
              ),
              _fontFamilyTile(context, tr('قلم تیترها'), s.fontTitleFamily, (v) => s.update(fontTitleFamily: v ?? '')),
              _fontFamilyTile(context, tr('قلم متن‌ها'), s.fontTextFamily, (v) => s.update(fontTextFamily: v ?? '')),
              _fontFamilyTile(context, tr('قلم دکمه‌ها'), s.fontButtonFamily, (v) => s.update(fontButtonFamily: v ?? '')),
              _weightTile(context, tr('ضخامت تیتر'), s.fontTitleWeight, tr('موکساریا'),
                  (v) => s.update(fontTitleWeight: v)),
              _weightTile(context, tr('ضخامت زیرتیتر'), s.fontSubtitleWeight, tr('اخطارها و ابلاغ‌ها'),
                  (v) => s.update(fontSubtitleWeight: v)),
              _weightTile(context, tr('ضخامت متن'), s.fontTextWeight,
                  tr('یک پرونده را انتخاب کنید یا پرونده جدید بسازید'), (v) => s.update(fontTextWeight: v)),
              _weightTile(context, tr('ضخامت دکمه'), s.fontButtonWeight, tr('ذخیره'),
                  (v) => s.update(fontButtonWeight: v)),
              const Divider(),
              header(tr('درباره')),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(tr('درباره برنامه')),
                onTap: () => showAboutDialog(
                  context: context,
                  applicationName: tr('موکساریا'),
                  applicationVersion: '0.1.0',
                  applicationLegalese: tr('توسعه‌دهنده: محسن جعفری (mh3n.com) از DAHGAN (dahgan.com).'),
                ),
              ),
              const Divider(),
              header(tr('ناحیه خطر')),
              _DangerZone(),
            ]),
          );
        },
      );

  Widget _fontFamilyTile(BuildContext context, String label, String value, ValueChanged<String?> onChanged) {
    final s = AppSettings.instance;
    return ListTile(
      title: Text(label),
      trailing: DropdownButton<String>(
        value: s.fonts.any((f) => f['id'] == value) ? value : '',
        items: [
          DropdownMenuItem(value: '', child: Text(tr('دانا (پیش‌فرض)'))),
          for (final f in s.fonts) DropdownMenuItem(value: f['id'], child: Text(f['family'] ?? f['id'] ?? '')),
        ],
        onChanged: onChanged,
      ),
    );
  }

  Widget _weightTile(BuildContext context, String label, int value, String preview, ValueChanged<int> onChanged) =>
      ListTile(
        title: Text('$label: ${toFaDigits('$value')}'),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Slider(
            value: value.toDouble().clamp(100, 900),
            min: 100,
            max: 900,
            divisions: 16,
            label: toFaDigits('$value'),
            onChanged: (v) => onChanged(((v / 50).round() * 50).clamp(100, 900)),
          ),
          Text(preview,
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: fontWeightOf(value), fontSize: 15)),
        ]),
      );
}

/// Small strip of palette colours, used as the theme entry icon.
class _Palette extends StatelessWidget {
  final Map<String, int> colors;
  const _Palette(this.colors);
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final slot in ['bg', 'card', 'brand', 'ink'])
          Container(
            width: 12,
            height: 26,
            margin: const EdgeInsetsDirectional.only(end: 2),
            decoration: BoxDecoration(
              color: Color(colors[slot] ?? 0xFF000000),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
          ),
      ]);
}

/// Desktop's «ناحیه خطر»: wipe the vault, database, attachments and settings.
class _DangerZone extends StatefulWidget {
  @override
  State<_DangerZone> createState() => _DangerZoneState();
}

class _DangerZoneState extends State<_DangerZone> {
  final _confirm = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _wipe() async {
    setState(() => _busy = true);
    await AppDb.instance.deleteEverything();
    await AuthStore.instance.clear();
    await AppSettings.instance.reset();
    if (!mounted) return;
    restartApp();
  }

  @override
  Widget build(BuildContext context) {
    final word = tr('حذف');
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          tr('با این کار پایگاه‌داده، همه پیوست‌ها و تنظیمات برای همیشه پاک می‌شوند. این عمل قابل بازگشت نیست.'),
          style: TextStyle(color: cs.error),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _confirm,
          decoration: InputDecoration(
            labelText: tr('برای تأیید حذف، بنویسید: {word}', {'word': word}),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: (_confirm.text.trim() == word && !_busy) ? _wipe : null,
          icon: const Icon(Icons.warning_amber_rounded),
          label: Text(_busy ? tr('لطفاً صبر کنید…') : tr('حذف همه‌چیز')),
        ),
      ]),
    );
  }
}
