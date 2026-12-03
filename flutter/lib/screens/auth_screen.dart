import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../auth.dart';
import '../i18n.dart';

String authKindName(String k) => k == 'password'
    ? tr('رمز عبور')
    : k == 'pin'
        ? tr('رمز عددی (PIN)')
        : k == 'pattern'
            ? tr('الگوی هندسی')
            : k == 'question'
                ? tr('پرسش و پاسخ')
                : tr('اثر انگشت / چهره');

bool authWeak(String k) => k == 'pin' || k == 'pattern';

/// A 3×3 pattern lock. The secret is the visited cells joined with commas.
class PatternPad extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const PatternPad({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final path = value.isEmpty ? <String>[] : value.split(',').where((s) => s.isNotEmpty).toList();
    return SizedBox(
      width: 220,
      child: GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        children: [
          for (var i = 0; i < 9; i++)
            InkWell(
              key: ValueKey('cell-$i'),
              borderRadius: BorderRadius.circular(40),
              onTap: () {
                final s = '$i';
                if (path.contains(s)) {
                  onChanged(path.sublist(0, path.indexOf(s)).join(','));
                } else {
                  onChanged([...path, s].join(','));
                }
              },
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: path.contains('$i')
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
                alignment: Alignment.center,
                child: path.contains('$i')
                    ? Text('${path.indexOf('$i') + 1}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))
                    : null,
              ),
            ),
        ],
      ),
    );
  }
}

/// The secret input for one method, shaped by its kind.
class SecretField extends StatelessWidget {
  final String kind;
  final String question;
  final TextEditingController controller;
  final String patternValue;
  final ValueChanged<String> onPattern;
  final bool autofocus;
  const SecretField({
    super.key,
    required this.kind,
    this.question = '',
    required this.controller,
    this.patternValue = '',
    required this.onPattern,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    if (kind == 'pattern') return PatternPad(value: patternValue, onChanged: onPattern);
    final isPin = kind == 'pin';
    final isQuestion = kind == 'question';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isQuestion && question.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(question, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        TextField(
          controller: controller,
          autofocus: autofocus,
          obscureText: !isPin && !isQuestion,
          keyboardType: isPin ? TextInputType.number : TextInputType.text,
          inputFormatters: isPin ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: isQuestion ? tr('پاسخ') : isPin ? tr('حداقل ۴ رقم') : tr('رمز عبور'),
          ),
        ),
      ],
    );
  }
}

/// A dialog that collects a kind + secret (+ question) and returns a built method.
Future<AuthMethod?> askNewMethod(BuildContext context, {AuthMethod? seed}) async {
  var kind = seed?.kind ?? 'password';
  final secret = TextEditingController();
  final label = TextEditingController(text: seed?.label ?? '');
  final question = TextEditingController(text: seed?.question ?? '');
  var pattern = '';
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final secretValue = kind == 'pattern' ? pattern : secret.text;
        return AlertDialog(
          title: Text(seed == null ? tr('افزودن روش ورود') : tr('تغییر رمز این مرحله')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (seed == null)
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  decoration: InputDecoration(labelText: tr('نوع روش')),
                  items: [
                    for (final k in authKinds.where((k) => k != 'biometric'))
                      DropdownMenuItem(value: k, child: Text(authKindName(k))),
                  ],
                  onChanged: (v) => setS(() => kind = v ?? 'password'),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: label,
                decoration: InputDecoration(labelText: tr('برچسب (اختیاری)')),
              ),
              if (kind == 'question') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: question,
                  decoration: InputDecoration(labelText: tr('پرسش (مثلاً: نام اولین مدرسه؟)')),
                ),
              ],
              const SizedBox(height: 10),
              SecretField(
                kind: kind,
                question: question.text,
                controller: secret,
                patternValue: pattern,
                onPattern: (v) => setS(() => pattern = v),
                autofocus: true,
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('انصراف'))),
            FilledButton(
              onPressed: () async {
                final err = checkSecret(kind, secretValue);
                if (err != null) {
                  setS(() => error = _secretError(err));
                  return;
                }
                if (kind == 'question' && question.text.trim().isEmpty) {
                  setS(() => error = tr('متن پرسش را بنویسید.'));
                  return;
                }
                final m = await AuthMethod.create(
                  id: seed?.id ?? newMethodId(),
                  kind: kind,
                  label: label.text.trim(),
                  question: question.text.trim(),
                  secret: secretValue,
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
                _result = m;
              },
              child: Text(tr('تأیید')),
            ),
          ],
        );
      },
    ),
  );
  if (ok == true) return _result;
  return null;
}

AuthMethod? _result;

String _secretError(String code) => code == 'PIN_TOO_SHORT'
    ? tr('حداقل ۴ رقم')
    : code == 'PATTERN_TOO_SHORT'
        ? tr('حداقل ۴ خانه را به هم وصل کنید')
        : code == 'ANSWER_TOO_SHORT'
            ? tr('پاسخ کوتاه است')
            : tr('حداقل ۸ نویسه');

/// Settings → design the whole login lineup. If a lineup exists, the user must
/// first walk it (so only the owner can change it).
class AuthLineupScreen extends StatefulWidget {
  const AuthLineupScreen({super.key});
  @override
  State<AuthLineupScreen> createState() => _AuthLineupScreenState();
}

class _AuthLineupScreenState extends State<AuthLineupScreen> {
  final _store = AuthStore.instance;
  List<AuthMethod>? _draft; // null = still walking the current lineup
  int _step = 0;
  final _secret = TextEditingController();
  final _hintCtl = TextEditingController();
  String _pattern = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _hintCtl.text = _store.hint;
    if (!_store.configured) _draft = [];
  }

  @override
  void dispose() {
    _secret.dispose();
    _hintCtl.dispose();
    super.dispose();
  }

  Future<void> _nextWalk() async {
    final m = _store.methods[_step];
    if (m.kind == 'biometric') {
      setState(() {
        _step += 1;
        _error = null;
      });
      return;
    }
    final value = m.kind == 'pattern' ? _pattern : _secret.text;
    if (value.isEmpty) return;
    setState(() => _busy = true);
    final ok = await m.verify(value);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _step = 0;
        _secret.clear();
        _pattern = '';
        _error = tr('اشتباه بود؛ از اول شروع شد.');
      } else if (_step + 1 >= _store.methods.length) {
        _draft = List<AuthMethod>.from(_store.methods);
        _error = null;
      } else {
        _step += 1;
        _secret.clear();
        _pattern = '';
        _error = null;
      }
    });
  }

  Future<void> _rekey(AuthMethod old) async {
    final m = await askNewMethod(context, seed: old);
    if (m == null) return;
    setState(() {
      _draft = [for (final x in _draft!) if (x.id == old.id) m else x];
    });
  }

  void _move(int i, int dir) {
    final j = i + dir;
    if (j < 0 || j >= _draft!.length) return;
    setState(() {
      final l = [..._draft!];
      final t = l[i];
      l[i] = l[j];
      l[j] = t;
      _draft = l;
    });
  }

  Future<void> _save() async {
    if (_draft == null || _draft!.isEmpty) return;
    setState(() => _busy = true);
    await _store.saveHint(_hintCtl.text);
    await _store.save(_draft!);
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final walking = _draft == null && _store.configured;
    return Scaffold(
      appBar: AppBar(title: Text(tr('روش‌های ورود'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (walking) ...[
            Text(tr('برای تغییر روش‌های ورود، ابتدا همهٔ مراحل فعلی را به ترتیب درست وارد کنید.')),
            const SizedBox(height: 12),
            Text('${tr('مرحله')} ${_step + 1} / ${_store.methods.length}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(_store.methods[_step].label.trim().isNotEmpty
                ? _store.methods[_step].label
                : authKindName(_store.methods[_step].kind)),
            const SizedBox(height: 12),
            if (_store.methods[_step].kind == 'biometric')
              FilledButton(
                onPressed: _busy ? null : _nextWalk,
                child: Text(tr('ادامه')),
              )
            else
              SecretField(
                kind: _store.methods[_step].kind,
                question: _store.methods[_step].question,
                controller: _secret,
                patternValue: _pattern,
                onPattern: (v) => setState(() => _pattern = v),
                autofocus: true,
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _nextWalk,
              child: Text(_step + 1 >= _store.methods.length ? tr('ادامهٔ ویرایش') : tr('مرحلهٔ بعد')),
            ),
          ] else ...[
            TextField(
              controller: _hintCtl,
              maxLength: 200,
              decoration: InputDecoration(
                labelText: tr('راهنمای رمز'),
                hintText: tr('مثلاً: اسم مدرسه‌ام'),
                helperText: tr('راهنما (اختیاری؛ هرگز خود رمز را ننویسید)'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 6),
            if (_draft!.isEmpty)
              Text(tr('هنوز روشی ثبت نشده است.')),
            for (var i = 0; i < _draft!.length; i++)
              Card(
                child: ListTile(
                  leading: CircleAvatar(child: Text('${i + 1}')),
                  title: Text(_draft![i].label.trim().isNotEmpty ? _draft![i].label : authKindName(_draft![i].kind)),
                  subtitle: Text(_draft![i].kind == 'question' && _draft![i].question.isNotEmpty
                      ? '${tr('پرسش و پاسخ')}، ${_draft![i].question}'
                      : authKindName(_draft![i].kind)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: const Icon(Icons.arrow_upward), onPressed: i == 0 ? null : () => _move(i, -1)),
                    IconButton(
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: i == _draft!.length - 1 ? null : () => _move(i, 1)),
                    if (_draft![i].kind != 'biometric')
                      IconButton(icon: const Icon(Icons.key), onPressed: () => _rekey(_draft![i])),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _draft!.length <= 1
                          ? null
                          : () => setState(() => _draft = [..._draft!]..removeAt(i)),
                    ),
                  ]),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final k in authKinds)
                ActionChip(label: Text(authKindName(k)), onPressed: _addFromKind(k)),
            ]),
            if (_draft!.any((m) => authWeak(m.kind)))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  tr('هشدار: روش‌های کوتاه مثل PIN و الگو، امنیت را پایین می‌آورند. برای امنیت بیشتر طولانی‌ترشان کنید یا رمز عبور هم اضافه کنید.'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: (_draft!.isNotEmpty && !_busy) ? _save : null,
              child: Text(tr('ذخیرهٔ روش‌های ورود')),
            ),
          ],
        ],
      ),
    );
  }

  VoidCallback _addFromKind(String kind) => () async {
        if (kind == 'biometric') {
          setState(() => _draft = [
                ...?_draft,
                AuthMethod(id: newMethodId(), kind: 'biometric', label: '', question: '', saltHex: '', hashHex: ''),
              ]);
          return;
        }
        final m = await askNewMethod(context);
        if (m != null) setState(() => _draft = [...?_draft, m]);
      };
}

/// Exposed for the lock gate: the list of methods, walked in order.
AuthStore get authStore => AuthStore.instance;
