import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'auth.dart';
import 'db.dart';
import 'storage.dart';
import 'i18n.dart';
import 'main.dart' show restartApp;
import 'settings.dart';
import 'screens/auth_screen.dart';

/// Covers the whole app until the user walks the whole login lineup, in order.
/// If no lineup is configured yet, it falls back to the device screen lock
/// (fingerprint / face / PIN). Re-locks after the app has been in the background
/// for more than [graceSeconds].
class LockGate extends StatefulWidget {
  final Widget child;
  final int graceSeconds;
  const LockGate({super.key, required this.child, this.graceSeconds = 60});

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  final _auth = LocalAuthentication();
  final _secret = TextEditingController();
  bool _unlocked = false;
  bool _busy = false;
  bool _loaded = false;
  int _step = 0;
  String _pattern = '';
  String? _message;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    await AuthStore.instance.load();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _step = 0;
      _secret.clear();
      _pattern = '';
      _message = null;
    });
    if (!AuthStore.instance.configured) await _authenticateDevice();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _secret.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed && _pausedAt != null) {
      final away = DateTime.now().difference(_pausedAt!).inSeconds;
      _pausedAt = null;
      if (away > widget.graceSeconds && _unlocked) {
        wipeViewDir().catchError((_) {});
        setState(() {
          _unlocked = false;
          _step = 0;
          _secret.clear();
          _pattern = '';
          _message = null;
        });
        if (!AuthStore.instance.configured) _authenticateDevice();
      }
    }
  }

  /// Fallback: no lineup configured, use the phone's own screen lock.
  Future<void> _authenticateDevice() async {
    if (_busy) return;
    _busy = true;
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) {
        if (mounted) {
          setState(() {
            _unlocked = true;
            _message = tr('برای امنیت بیشتر، روش‌های ورود را از تنظیمات بسازید.');
          });
        }
        return;
      }
      final ok = await _auth.authenticate(
        localizedReason: tr('برای ورود به برنامه هویت خود را تأیید کنید'),
        persistAcrossBackgrounding: true,
      );
      if (mounted) setState(() => _unlocked = ok);
    } catch (e) {
      if (mounted) setState(() => _message = tr('تأیید هویت انجام نشد: {e}', {'e': e}));
    } finally {
      _busy = false;
    }
  }

  Future<void> _biometric(AuthMethod m) async {
    if (_busy) return;
    _busy = true;
    try {
      final ok = await _auth.authenticate(
        localizedReason: tr('برای عبور از این مرحله هویت خود را تأیید کنید'),
        persistAcrossBackgrounding: true,
      );
      if (!mounted) return;
      if (ok) {
        _advance();
      } else {
        _fail(tr('تأیید نشد؛ از اول شروع شد.'));
      }
    } catch (e) {
      if (mounted) _fail(tr('تأیید هویت انجام نشد: {e}', {'e': e}));
    } finally {
      _busy = false;
    }
  }

  void _advance() {
    final methods = AuthStore.instance.methods;
    setState(() {
      _message = null;
      _secret.clear();
      _pattern = '';
      if (_step + 1 >= methods.length) {
        _unlocked = true;
      } else {
        _step += 1;
      }
    });
  }

  void _fail(String message) {
    setState(() {
      _step = 0;
      _secret.clear();
      _pattern = '';
      _message = message;
    });
  }

  Future<void> _submit() async {
    final m = AuthStore.instance.methods[_step];
    final value = m.kind == 'pattern' ? _pattern : _secret.text;
    if (value.isEmpty) return;
    setState(() => _busy = true);
    final ok = await m.verify(value);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      _advance();
    } else {
      _fail(tr('اشتباه بود؛ از اول شروع شد.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AuthStore.instance;
    final walking = _loaded && store.configured && !_unlocked;
    final m = walking && _step < store.methods.length ? store.methods[_step] : null;
    return Stack(
      children: [
        widget.child,
        if (!_unlocked)
          Positioned.fill(
            child: Material(
              color: const Color(0xFF1F3A5F),
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(22),
                          child: Image.asset('assets/logo.png', width: 84, height: 84),
                        ),
                        const SizedBox(height: 14),
                        Text(walking ? tr('ورود به برنامه') : tr('برنامه قفل است'),
                            style: const TextStyle(color: Colors.white, fontSize: 20)),
                        if (walking && store.methods.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text('${tr('مرحله')} ${_step + 1} / ${store.methods.length}',
                                style: const TextStyle(color: Colors.white70)),
                          ),
                        if (_message != null)
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Text(_message!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70)),
                          ),
                        if (m != null) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 12),
                            child: Text(
                              m.label.trim().isNotEmpty ? m.label : authKindName(m.kind),
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (m.kind == 'biometric')
                            FilledButton.icon(
                              onPressed: _busy ? null : () => _biometric(m),
                              icon: const Icon(Icons.fingerprint),
                              label: Text(tr('استفاده از اثر انگشت / چهره')),
                            )
                          else ...[
                            SecretField(
                              kind: m.kind,
                              question: m.question,
                              controller: _secret,
                              patternValue: _pattern,
                              onPattern: (v) => setState(() => _pattern = v),
                              autofocus: true,
                            ),
                            const SizedBox(height: 14),
                            FilledButton(
                              onPressed: _busy ? null : _submit,
                              child: Text(_step + 1 >= store.methods.length ? tr('ورود') : tr('مرحلهٔ بعد')),
                            ),
                          ],
                        ] else if (!walking && !_loaded)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: CircularProgressIndicator(color: Colors.white),
                          )
                        else if (!walking)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: FilledButton.icon(
                              onPressed: _busy ? null : _authenticateDevice,
                              icon: const Icon(Icons.fingerprint),
                              label: Text(tr('باز کردن قفل')),
                            ),
                          ),
                        if (walking)
                          Padding(
                            padding: const EdgeInsets.only(top: 18),
                            child: TextButton(
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) => const _ForgotDialog(),
                              ),
                              child: Text(tr('رمز را فراموش کرده‌ام'),
                                  style: const TextStyle(color: Colors.white70)),
                            ),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// «رمز را فراموش کرده‌ام»: shows the stored hint and, after typing the confirm
/// word, wipes the vault, database, attachments and settings (like the desktop).
class _ForgotDialog extends StatefulWidget {
  const _ForgotDialog();
  @override
  State<_ForgotDialog> createState() => _ForgotDialogState();
}

class _ForgotDialogState extends State<_ForgotDialog> {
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
    if (mounted) Navigator.pop(context);
    restartApp();
  }

  @override
  Widget build(BuildContext context) {
    final word = tr('حذف');
    final hint = AuthStore.instance.hint;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('رمز را فراموش کرده‌ام')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            tr('بدون رمز قبلی، داده‌ها قابل بازیابی نیستند. اگر پشتیبان رمزگذاری‌شده دارید، همه‌چیز را پاک کنید، رمز جدید بسازید و پشتیبان را برگردانید.'),
            style: TextStyle(color: cs.error),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('راهنمای رمز'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
              const SizedBox(height: 4),
              Text(hint.isEmpty ? tr('راهنمایی ثبت نشده است') : hint,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ]),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirm,
            decoration: InputDecoration(
              labelText: tr('برای تأیید، بنویسید: {word}', {'word': word}),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('بازگشت'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: (_confirm.text.trim() == word && !_busy) ? _wipe : null,
          child: Text(_busy ? tr('لطفاً صبر کنید…') : tr('مطمئنم؛ همه‌چیز را پاک کن')),
        ),
      ],
    );
  }
}
