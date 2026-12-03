import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../i18n.dart';
import '../license.dart';
import '../settings.dart';

class LicenseScreen extends StatefulWidget {
  final VoidCallback onLicensed;
  const LicenseScreen({super.key, required this.onLicensed});

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  bool _busy = false;
  String? _msg;
  String? _err;

  Future<void> _pick() async {
    setState(() {
      _err = null;
      _msg = null;
    });
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json', 'lic'],
    );
    if (res == null || res.isEmpty) return;
    final path = res.single.path;
    if (path == null) return;
    setState(() => _busy = true);
    try {
      await LicenseStore.instance.activateFromFile(path);
      setState(() => _msg = tr('مجوز با موفقیت فعال شد'));
      await Future.delayed(const Duration(milliseconds: 800));
      widget.onLicensed();
    } catch (e) {
      setState(() => _err = tr('مجوز نامعتبر است'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('مجوز استفاده'), style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              Text(
                tr('برای استفاده از این برنامه به یک مجوز معتبر نیاز دارید. فایل مجوز دریافتی را انتخاب کنید.'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : _pick,
                child: Text(_busy ? tr('در حال بررسی…') : tr('انتخاب فایل مجوز')),
              ),
              if (_msg != null) ...[
                const SizedBox(height: 12),
                Text(_msg!, style: const TextStyle(color: Colors.green)),
              ],
              if (_err != null) ...[
                const SizedBox(height: 12),
                Text(_err!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
