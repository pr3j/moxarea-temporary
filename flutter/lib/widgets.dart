import 'package:flutter/material.dart';
import 'db.dart';
import 'util.dart';
import 'i18n.dart';

/// A readable title for a case that may legitimately have no archive number or
/// branch (nothing is mandatory when a case is registered).
String caseTitle(DbRow row) {
  final no = '${row['archive_no'] ?? ''}'.trim();
  final branch = '${row['branch'] ?? ''}'.trim();
  if (no.isEmpty && branch.isEmpty) return tr('پرونده بدون شماره');
  if (no.isEmpty) return '${tr('پرونده بدون شماره')}، $branch';
  if (branch.isEmpty) return tr('بایگانی {no}', {'no': toFaDigits(no)});
  return tr('بایگانی {no}، {branch}', {'no': toFaDigits(no), 'branch': branch});
}

/// Text field that accepts a Jalali date (yyyy/mm/dd, Persian or Latin digits).
class JalaliField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final bool required;
  const JalaliField({
    super.key,
    required this.controller,
    required this.label,
    this.required = true,
  });

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        keyboardType: TextInputType.datetime,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: label,
          hintText: toFaDigits('1405/07/15'),
          border: OutlineInputBorder(),
          suffixIcon: IconButton(
            icon: Icon(Icons.today),
            tooltip: tr('امروز'),
            onPressed: () => controller.text = isoToJalali(todayIso()),
          ),
        ),
        validator: (v) {
          if (v == null || v.trim().isEmpty) return required ? tr('الزامی') : null;
          return jalaliToIso(v) == null ? tr('تاریخ نامعتبر (مثال: 1405/07/15)') : null;
        },
      );
}

class Section extends StatelessWidget {
  final String title;
  final VoidCallback? onAdd;
  final List<Widget> children;
  const Section({super.key, required this.title, this.onAdd, required this.children});

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.only(top: 12),
        child: Padding(
          padding: EdgeInsets.all(8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text(title, style: Theme.of(context).textTheme.titleMedium),
              ),
              Spacer(),
              if (onAdd != null)
                IconButton(icon: Icon(Icons.add_circle_outline), onPressed: onAdd),
            ]),
            if (children.isEmpty)
              Padding(
                padding: EdgeInsets.all(12),
                child: Text(tr('موردی ثبت نشده'), style: TextStyle(color: Colors.grey)),
              )
            else
              ...children,
          ]),
        ),
      );
}

/// A minimal RGB colour picker: three sliders plus a live preview.
/// Returns 0xFFRRGGBB, or null when cancelled.
class ColorPickerDialog extends StatefulWidget {
  final int initial;
  const ColorPickerDialog({super.key, required this.initial});
  @override
  State<ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<ColorPickerDialog> {
  late double _r = ((widget.initial >> 16) & 0xFF).toDouble();
  late double _g = ((widget.initial >> 8) & 0xFF).toDouble();
  late double _b = (widget.initial & 0xFF).toDouble();

  int get _argb => 0xFF000000 | (_r.round() << 16) | (_g.round() << 8) | _b.round();

  @override
  Widget build(BuildContext context) {
    Widget slider(String label, double v, ValueChanged<double> onChanged) => Row(children: [
          SizedBox(width: 16, child: Text(label)),
          Expanded(
            child: Slider(
              value: v,
              max: 255,
              divisions: 255,
              activeColor: Color(0xFF000000 |
                  (label == 'R' ? (_r.round() << 16) : label == 'G' ? (_g.round() << 8) : _b.round())),
              onChanged: (x) => setState(() => onChanged(x)),
            ),
          ),
          SizedBox(width: 34, child: Text('${v.round()}')),
        ]);
    return AlertDialog(
      title: Text(tr('انتخاب رنگ')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          height: 56,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(color: Color(_argb), borderRadius: BorderRadius.circular(10)),
        ),
        slider('R', _r, (x) => _r = x),
        slider('G', _g, (x) => _g = x),
        slider('B', _b, (x) => _b = x),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text('#${_argb.toRadixString(16).padLeft(8, '0').substring(2)}',
              style: const TextStyle(fontFamily: 'monospace')),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('انصراف'))),
        FilledButton(onPressed: () => Navigator.pop(context, _argb), child: Text(tr('ذخیره'))),
      ],
    );
  }
}

Future<bool> confirm(BuildContext context, String message) async =>
    (await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تأیید'))),
        ],
      ),
    )) ==
    true;

/// Button that appends a saved text template (from «قالب‌های متن») to a field.
class TemplateMenu extends StatelessWidget {
  final String kind;
  final TextEditingController controller;
  final bool asButton;
  const TemplateMenu({super.key, required this.kind, required this.controller, this.asButton = false});

  Future<void> _pick(BuildContext context) async {
    final rows = await AppDb.instance.templates(kind: kind);
    if (!context.mounted) return;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('قالبی برای این بخش ثبت نشده، از «قالب‌های متن» در فهرست پرونده‌ها بسازید'))));
      return;
    }
    final chosen = await showModalBottomSheet<DbRow>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(tr('درج قالب متن'), style: Theme.of(ctx).textTheme.titleMedium),
          ),
          for (final r in rows)
            ListTile(
              leading: Icon((r['is_default'] as int? ?? 0) == 1 ? Icons.star : Icons.star_border),
              title: Text(r['name'] as String? ?? ''),
              subtitle: Text((r['body'] as String? ?? '').split('\n').first,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, r),
            ),
        ]),
      ),
    );
    if (chosen == null) return;
    final body = chosen['body'] as String? ?? '';
    final cur = controller.text;
    controller.text = cur.trim().isEmpty ? body : '$cur\n$body';
    controller.selection = TextSelection.collapsed(offset: controller.text.length);
  }

  @override
  Widget build(BuildContext context) => asButton
      ? OutlinedButton.icon(
          onPressed: () => _pick(context),
          icon: const Icon(Icons.format_quote),
          label: Text(tr('قالب متن')),
        )
      : IconButton(
          icon: const Icon(Icons.format_quote),
          tooltip: tr('قالب متن'),
          onPressed: () => _pick(context),
        );
}

/// Editable list of هیئت expert full names, stored as a JSON array string.
class ExpertNamesEditor extends StatefulWidget {
  final List<String> initial;
  final ValueChanged<List<String>> onChanged;
  const ExpertNamesEditor({super.key, required this.initial, required this.onChanged});

  @override
  State<ExpertNamesEditor> createState() => _ExpertNamesEditorState();
}

class _ExpertNamesEditorState extends State<ExpertNamesEditor> {
  final _ctl = TextEditingController();
  late List<String> _names = List.of(widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _add() {
    final n = _ctl.text.trim();
    if (n.isEmpty) return;
    setState(() {
      _names = [..._names, n];
      _ctl.clear();
    });
    widget.onChanged(_names);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_names.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < _names.length; i++)
                  InputChip(
                    label: Text(_names[i]),
                    onDeleted: () {
                      setState(() => _names = [..._names]..removeAt(i));
                      widget.onChanged(_names);
                    },
                  ),
              ],
            ),
          ),
        TextField(
          controller: _ctl,
          decoration: InputDecoration(
            labelText: tr('نام کارشناسان هیئت'),
            border: OutlineInputBorder(),
            suffixIcon: IconButton(icon: const Icon(Icons.add), onPressed: _add),
          ),
          onSubmitted: (_) => _add(),
        ),
      ]);
}
