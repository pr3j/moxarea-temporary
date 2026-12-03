import 'dart:convert';
import 'package:flutter/material.dart';
import '../db.dart';
import '../labels.dart';
import '../util.dart';
import '../widgets.dart';
import '../i18n.dart';

/// A party and their own phone number, edited as one row.
class _Contact {
  final TextEditingController name;
  final TextEditingController phone;
  _Contact([String n = '', String p = ''])
      : name = TextEditingController(text: n),
        phone = TextEditingController(text: p);
  void dispose() {
    name.dispose();
    phone.dispose();
  }
}

List<_Contact> _parseContacts(String? json, String? parties, String? phone) {
  try {
    final v = jsonDecode(json ?? '[]');
    if (v is List && v.isNotEmpty) {
      return [
        for (final x in v)
          _Contact(
            (x is Map ? x['name'] : '')?.toString() ?? '',
            (x is Map ? x['phone'] : '')?.toString() ?? '',
          )
      ];
    }
  } catch (_) {}
  final names = (parties ?? '').split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  final ph = (phone ?? '').trim();
  if (names.isNotEmpty) {
    return [for (var i = 0; i < names.length; i++) _Contact(names[i], i == 0 ? ph : '')];
  }
  return ph.isEmpty ? [] : [_Contact('', ph)];
}

String _contactsToParties(List<_Contact> list) => list
    .map((c) => c.phone.text.trim().isEmpty
        ? c.name.text.trim()
        : '${c.name.text.trim()} - ${c.phone.text.trim()}')
    .where((s) => s.isNotEmpty)
    .join('\n');

class CaseFormScreen extends StatefulWidget {
  final DbRow? existing;
  const CaseFormScreen({super.key, this.existing});
  @override
  State<CaseFormScreen> createState() => _CaseFormScreenState();
}

class _CaseFormScreenState extends State<CaseFormScreen> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController _archive,
      _branch,
      _date,
      _duty,
      _desc,
      _location;
  final List<_Contact> _contacts = [];
  late String _type, _fee;
  late List<String> _expertNames;
  late final TextEditingController _expertName;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    String s(String k) => (e?[k] as String?) ?? '';
    _archive = TextEditingController(text: e != null ? s('archive_no') : '');
    _branch = TextEditingController(text: s('branch'));
    _date = TextEditingController(
        text: isoToJalali(e == null ? todayIso() : e['notified_on'] as String?));
    _duty = TextEditingController(text: e != null ? s('duty') : '');
    _desc = TextEditingController(text: s('description'));
    _contacts.addAll(_parseContacts(e?['party_contacts'] as String?, e?['parties'] as String?, e?['phone'] as String?));
    _location = TextEditingController(text: s('location'));
    _type = (e?['expert_type'] as String?) ?? 'single';
    _fee = (e?['fee_status'] as String?) ?? 'unpaid';
    _expertNames = _parseNames(e?['expert_names'] as String?);
    _expertName = TextEditingController(text: _expertNames.isEmpty ? '' : _expertNames.first);
  }

  @override
  void dispose() {
    for (final c in _contacts) {
      c.dispose();
    }
    _archive.dispose();
    _branch.dispose();
    _date.dispose();
    _duty.dispose();
    _desc.dispose();
    _location.dispose();
    _expertName.dispose();
    super.dispose();
  }

  static List<String> _parseNames(String? raw) {
    try {
      final l = jsonDecode(raw ?? '[]');
      if (l is List) return [for (final n in l) if (n is String && n.trim().isNotEmpty) n.trim()];
    } catch (_) {}
    return [];
  }

  bool _saving = false;

  Future<void> _save() async {
    if (_saving || !_key.currentState!.validate()) return;
    setState(() => _saving = true);
    final clean = _contacts
        .where((c) => c.name.text.trim().isNotEmpty || c.phone.text.trim().isNotEmpty)
        .toList();
    try {
      final id = await AppDb.instance.save(
      'cases',
      {
        'archive_no': _archive.text.trim(),
        'branch': _branch.text.trim(),
        'notified_on': jalaliToIso(_date.text) ?? '',
        'duty': _duty.text.trim(),
        'description': _desc.text.trim(),
        'parties': _contactsToParties(clean),
        'party_contacts': jsonEncode([
          for (final c in clean) {'name': c.name.text.trim(), 'phone': c.phone.text.trim()}
        ]),
        'phone': clean
            .map((c) => c.phone.text.trim())
            .firstWhere((p) => p.isNotEmpty, orElse: () => ''),
        'location': _location.text.trim(),
        'expert_type': _type,
        'expert_names': jsonEncode(_type == 'panel'
            ? _expertNames.where((n) => n.trim().isNotEmpty).toList()
            : (_expertName.text.trim().isEmpty ? <String>[] : [_expertName.text.trim()])),
        'fee_status': _fee,
        'branch_of': widget.existing?['branch_of'] as String?,
        if (widget.existing == null) 'status': 'open',
      },
        id: widget.existing?['id'] as String?,
      );
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      // A failed write must say why instead of looking like a dead button.
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('ذخیره نشد: {e}', {'e': e}))));
    }
  }

  Widget _gap(Widget w) => Padding(padding: EdgeInsets.only(bottom: 12), child: w);

  InputDecoration _dec(String l) =>
      InputDecoration(labelText: l, border: OutlineInputBorder());

  String _title() {
    final e = widget.existing;
    if (e != null) {
      final no = (e['archive_no'] as String?) ?? '';
      return no.isEmpty ? tr('ویرایش پرونده') : tr('ویرایش پرونده، بایگانی {no}', {'no': no});
    }
    return tr('پرونده جدید');
  }

  String _dutyLabel() {
    final e = widget.existing;
    final duties = (e?['duties'] as String?) ?? '';
    final hasSup = (duties.isNotEmpty && duties != '[]') ||
        ((e?['branch_of'] as String?)?.isNotEmpty ?? false);
    return hasSup ? tr('تکلیف کارشناسی اولیه') : tr('تکلیف کارشناس');
  }

  Widget _partyEditor() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('طرفین پرونده')),
          const SizedBox(height: 6),
          for (var i = 0; i < _contacts.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _contacts[i].name,
                      decoration: _dec(tr('نام طرف')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _contacts[i].phone,
                      keyboardType: TextInputType.phone,
                      textDirection: TextDirection.ltr,
                      decoration: _dec(tr('شماره تماس')),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: tr('حذف این طرف'),
                    onPressed: () => setState(() => _contacts.removeAt(i).dispose()),
                  ),
                ],
              ),
            ),
          if (_contacts.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(tr('طرفی ثبت نشده'),
                  style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => _contacts.add(_Contact())),
              icon: const Icon(Icons.add),
              label: Text(tr('افزودن طرف')),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_title())),
        body: Form(
          key: _key,
          child: ListView(padding: EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
            _gap(TextFormField(
              controller: _archive,
              decoration: _dec(tr('شماره بایگانی')),
            )),
            _gap(TextFormField(
              controller: _branch,
              decoration: _dec(tr('نام شعبه')),
            )),
            // Nothing is mandatory: a case may be registered now and completed later.
            _gap(JalaliField(controller: _date, label: tr('تاریخ ابلاغ'), required: false)),
            _gap(DropdownButtonFormField<String>(
              value: _type,
              decoration: _dec(tr('نوع کارشناسی')),
              items: [for (final e in expertTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _type = v!),
            )),
            if (_type == 'panel')
              _gap(ExpertNamesEditor(
                initial: _expertNames,
                onChanged: (v) => _expertNames = v,
              ))
            else
              _gap(TextFormField(
                controller: _expertName,
                decoration: _dec(tr('نام کارشناس')),
              )),
            _gap(TextFormField(
              controller: _duty,
              decoration: _dec(_dutyLabel())
                  .copyWith(suffixIcon: TemplateMenu(kind: 'duty', controller: _duty)),
              maxLines: 3,
            )),
            _gap(TextFormField(
              controller: _desc,
              decoration: _dec(tr('توضیحات'))
                  .copyWith(suffixIcon: TemplateMenu(kind: 'description', controller: _desc)),
              maxLines: 3,
            )),
            _gap(_partyEditor()),
            _gap(TextFormField(controller: _location, decoration: _dec(tr('شهر / روستا / محل ملک')))),
            _gap(DropdownButtonFormField<String>(
              value: _fee,
              decoration: _dec(tr('وضعیت پرداخت دستمزد کارشناسی')),
              items: [for (final e in feeStatuses.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _fee = v!),
            )),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.save),
              label: Text(tr('ذخیره')),
            ),
          ]),
        ),
      );
}
