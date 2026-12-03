import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../i18n.dart';
import '../settings.dart';
import '../widgets.dart';

/// Colours shown as a legend/preview of a theme (slot name → translation key).
const _previewSlots = <String>[
  'stOpen', 'stUrgent', 'stOverdue', 'stNoAction', 'stUnpaid', 'stDone', 'stVisit', 'stSupplementary',
];

double _luminance(int argb) {
  double ch(int v) {
    final c = v / 255;
    return c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * ch((argb >> 16) & 0xFF) + 0.7152 * ch((argb >> 8) & 0xFF) + 0.0722 * ch(argb & 0xFF);
}

/// WCAG contrast ratio between two opaque colours (1..21).
double contrastRatio(int a, int b) {
  final x = _luminance(a), y = _luminance(b);
  final hi = x > y ? x : y, lo = x > y ? y : x;
  return (hi + 0.05) / (lo + 0.05);
}

/// The desktop's Theme Studio, on the phone: all built-in palettes, personal
/// themes (create/copy/rename/delete), import/export and the high-contrast overlay.
class ThemeStudioScreen extends StatefulWidget {
  const ThemeStudioScreen({super.key});
  @override
  State<ThemeStudioScreen> createState() => _ThemeStudioScreenState();
}

class _ThemeStudioScreenState extends State<ThemeStudioScreen> {
  late String _selectedId;
  late Map<String, int> _colors;
  late String _name;
  String _msg = '';
  final _nameCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadFrom(AppSettings.instance.themeId);
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    super.dispose();
  }

  void _loadFrom(String id) {
    final s = AppSettings.instance;
    _selectedId = id;
    _colors = Map<String, int>.from(s.colorsOf(id));
    _name = s.themeById(id).name;
    _msg = '';
    _nameCtl.text = _name;
    _nameCtl.selection = TextSelection.collapsed(offset: _name.length);
  }

  bool get _dirty {
    final s = AppSettings.instance;
    final saved = s.colorsOf(_selectedId);
    final changedColors = themeKeys.any((k) => _colors[k] != saved[k]);
    return changedColors || _name.trim() != s.themeById(_selectedId).name;
  }

  bool get _isBuiltin => AppSettings.instance.themeById(_selectedId).builtin;

  Future<void> _apply({bool keepAsDraft = false}) async {
    final s = AppSettings.instance;
    if (_dirty) {
      final id = await s.saveTheme(colors: _colors, name: _name);
      _loadFrom(id);
      setState(() => _msg = keepAsDraft ? tr('ذخیره شد') : tr('ذخیره و اعمال شد'));
    } else {
      await s.update(themeId: _selectedId);
      setState(() => _msg = tr('اعمال شد'));
    }
  }

  Future<void> _pick(String slot) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (_) => ColorPickerDialog(initial: _colors[slot] ?? 0xFF000000),
    );
    if (picked != null) setState(() => _colors = {..._colors, slot: picked});
  }

  Future<void> _import() async {
    final res = await FilePicker.pickFiles(type: FileType.any);
    if (res.isEmpty || res.single.path == null) return;
    try {
      final text = await File(res.single.path!).readAsString();
      final err = await AppSettings.instance.importTheme(text);
      if (!mounted) return;
      setState(() {
        if (err == null) {
          _loadFrom(AppSettings.instance.themeId);
          _msg = tr('پوسته وارد شد');
        } else {
          _msg = tr('فایل پوسته معتبر نیست');
        }
      });
    } catch (e) {
      if (mounted) setState(() => _msg = '$e');
    }
  }

  Future<void> _export() async {
    try {
      final dir = await getTemporaryDirectory();
      final safe = _name.trim().isEmpty ? 'theme' : _name.trim().replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
      final f = File(p.join(dir.path, '$safe.json'));
      await f.writeAsString(AppSettings.instance.exportTheme(_selectedId));
      await Share.shareXFiles([XFile(f.path)], text: _name);
      if (mounted) setState(() => _msg = tr('پوسته ذخیره شد'));
    } catch (e) {
      if (mounted) setState(() => _msg = '$e');
    }
  }

  Future<void> _delete() async {
    if (_isBuiltin) return;
    if (!await confirm(context, tr('حذف پوسته «{name}»؟', {'name': _name}))) return;
    await AppSettings.instance.deleteTheme(_selectedId);
    if (!mounted) return;
    setState(() => _loadFrom(AppSettings.instance.themeId));
  }

  Future<void> _duplicate() async {
    final id = await AppSettings.instance.duplicateTheme();
    if (!mounted) return;
    setState(() => _loadFrom(id));
    setState(() => _msg = tr('ذخیره شد'));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppSettings.instance,
        builder: (context, _) {
          final s = AppSettings.instance;
          final schemes = s.themes;
          final active = s.themeId;
          final hc = s.highContrastColors(s.colorsOf(_selectedId));
          final low = [
            if (contrastRatio(_colors['ink']!, _colors['bg']!) < 4.5) tr('متن و پس‌زمینه'),
            if (contrastRatio(_colors['ink']!, _colors['card']!) < 4.5) tr('متن و کارت‌ها'),
            if (contrastRatio(_colors['onBrand']!, _colors['brand']!) < 4.5) tr('متن روی رنگ اصلی'),
          ];
          return Scaffold(
            appBar: AppBar(title: Text(tr('پوسته (Theme Studio)'))),
            body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(tr('پوسته‌های آماده'), style: Theme.of(context).textTheme.titleSmall),
              ),
              for (final t in schemes)
                ListTile(
                  selected: t.id == active,
                  leading: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (final slot in ['bg', 'brand', 'card', 'ink'])
                      Container(
                        width: 14,
                        height: 26,
                        margin: const EdgeInsetsDirectional.only(end: 2),
                        decoration: BoxDecoration(
                          color: Color(s.colorsOf(t.id)[slot]!),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                      ),
                  ]),
                  title: Text(tr(t.name)),
                  subtitle: Row(children: [
                    for (final slot in _previewSlots)
                      Container(
                        width: 12,
                        height: 12,
                        margin: const EdgeInsetsDirectional.only(end: 3),
                        decoration: BoxDecoration(
                          color: Color(s.colorsOf(t.id)[slot]!),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ]),
                  trailing: t.id == active
                      ? Chip(label: Text(tr('فعال')), visualDensity: VisualDensity.compact)
                      : (t.builtin ? null : IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: tr('حذف پوسته'),
                          onPressed: () async {
                            if (await confirm(context, tr('حذف پوسته «{name}»؟', {'name': tr(t.name)}))) {
                              await s.deleteTheme(t.id);
                              if (!mounted) return;
                              setState(() => _loadFrom(s.themeId));
                            }
                          },
                        )),
                  onTap: () async {
                    await s.update(themeId: t.id);
                    if (!mounted) return;
                    setState(() => _loadFrom(t.id));
                  },
                ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(tr('ویرایش رنگ‌ها'), style: Theme.of(context).textTheme.titleSmall),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  tr('هر رنگ را با زدن روی آن تغییر دهید. ویرایش یک پوستهٔ آماده، یک نسخهٔ شخصی می‌سازد.'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  decoration: InputDecoration(labelText: tr('نام پوسته')),
                  controller: _nameCtl,
                  enabled: !_isBuiltin,
                  onChanged: (v) => setState(() => _name = v),
                ),
              ),
              for (final slot in themeKeys)
                ListTile(
                  dense: true,
                  leading: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Color(_colors[slot] ?? 0xFF000000),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                  ),
                  title: Text(tr(slotLabels[slot]!)),
                  trailing: Text(AppSettings.hex(_colors[slot] ?? 0),
                      style: const TextStyle(fontFamily: 'monospace')),
                  onTap: () => _pick(slot),
                ),
              if (low.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(
                    tr('خوانایی بعضی رنگ‌ها کم است؛ متن و پس‌زمینه را از هم متمایزتر کنید.'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton(
                    onPressed: (!_dirty && _selectedId == active) ? null : () => _apply(),
                    child: Text(_dirty ? tr('ذخیره و اعمال') : tr('اعمال پوسته')),
                  ),
                  OutlinedButton(
                    onPressed: !_dirty ? null : () => _apply(keepAsDraft: true),
                    child: Text(_isBuiltin ? tr('ذخیره به‌عنوان پوسته جدید') : tr('ذخیره')),
                  ),
                  OutlinedButton(onPressed: _duplicate, child: Text(tr('کپی'))),
                  OutlinedButton.icon(
                    onPressed: _import,
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: Text(tr('وارد کردن پوسته')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _export,
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: Text(tr('خروجی پوسته')),
                  ),
                  OutlinedButton(
                    onPressed: _isBuiltin ? null : _delete,
                    child: Text(tr('حذف پوسته')),
                  ),
                ]),
              ),
              if (_msg.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(_msg, style: Theme.of(context).textTheme.bodySmall),
                ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(tr('کنتراست بالا'), style: Theme.of(context).textTheme.titleSmall),
              ),
              SwitchListTile(
                title: Text(tr('فعال')),
                subtitle: Text(tr('این گروه روی هر قالبی لایه می‌شود و می‌تواند جدا از قالب ویرایش شود.')),
                value: s.highContrast,
                onChanged: (v) => s.update(highContrast: v),
              ),
              for (final slot in hcKeys)
                ListTile(
                  dense: true,
                  leading: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Color(hc[slot]!),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                  ),
                  title: Text(tr(hcLabels[slot]!)),
                  trailing: Text(AppSettings.hex(hc[slot]!), style: const TextStyle(fontFamily: 'monospace')),
                  onTap: () async {
                    final picked = await showDialog<int>(
                      context: context,
                      builder: (_) => ColorPickerDialog(initial: hc[slot]!),
                    );
                    if (picked != null) await s.update(hcColors: {...s.hcColors, slot: picked});
                  },
                ),
              if (s.hcColors.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => s.update(hcColors: {}),
                      child: Text(tr('بازگشت به پیش‌فرض')),
                    ),
                  ),
                ),
            ]),
          );
        },
      );
}
