import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:share_plus/share_plus.dart';
import '../backup.dart';
import '../sync_client.dart';
import '../i18n.dart';

/// Pair with the desktop app (scan its QR code) and run a sync over the local Wi-Fi.
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});
  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  SyncPairing? _pairing;
  bool _busy = false;
  String? _status;
  final _manual = TextEditingController();

  @override
  void initState() {
    super.initState();
    SyncStore.load().then((p) {
      if (mounted) setState(() => _pairing = p);
    });
  }

  Future<void> _pair(String raw) async {
    try {
      final p = SyncPairing.parse(raw);
      await SyncStore.save(p);
      if (mounted) setState(() => _pairing = p);
    } on FormatException catch (e) {
      if (mounted) setState(() => _status = tr('کد نامعتبر است: {e}', {'e': e.message}));
    }
  }

  Future<void> _scan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => _ScanPage()),
    );
    if (code != null) await _pair(code);
  }

  Future<void> _sync() async {
    final p = _pairing;
    if (p == null) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    var peer = p;
    try {
      try {
        await SyncClient(peer).probe();
      } on SocketException {
        // The saved address may be stale (new Wi-Fi, hotspot, or the desktop
        // picked a different port). Ask the LAN for the desktop instead.
        final found = await discoverDesktop();
        if (found == null) {
          _status = await _unreachableHint(peer);
          return;
        }
        if (found.host != peer.host || found.port != peer.port) {
          peer = SyncPairing(found.host, found.port, peer.secret);
          await SyncStore.save(peer);
          if (mounted) setState(() => _pairing = peer);
        }
      }
      final r = await SyncClient(peer).syncOnce();
      _status = tr('همگام‌سازی انجام شد، {c} تغییر، {u} فایل ارسال، {d} فایل دریافت', {'c': r.changed, 'u': r.uploaded, 'd': r.downloaded});
    } on SyncException catch (e) {
      _status = switch (e.status) {
        401 => tr('کد اتصال با رایانه نمی‌خواند. دوباره اسکن کنید.'),
        423 => tr('برنامهٔ رایانه قفل است. ابتدا آن را باز کنید.'),
        403 => tr('ساعت گوشی و رایانه بیش از ۵ دقیقه اختلاف دارد.'),
        _ => tr('خطا: {e}', {'e': e}),
      };
    } on SocketException catch (e) {
      _status = '${await _unreachableHint(peer)}\n($e)';
    } catch (e) {
      _status = '${tr('اتصال برقرار نشد. مطمئن شوید رایانه روشن، برنامه باز، پنجرهٔ همگام‌سازی باز و هر دو روی یک Wi-Fi هستند.')}\n($e)';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Explains why the desktop could not be reached, naming the addresses involved.
  Future<String> _unreachableHint(SyncPairing p) async {
    final ips = await localIpv4();
    final msg = tr(
        'رایانه در نشانی {addr} جواب نداد. اگر گوشی به Wi-Fi وصل است، رایانه هم باید به همان Wi-Fi باشد؛ اگر رایانه به هات‌اسپات همین گوشی وصل است، هات‌اسپات را روشن نگه دارید. در ویندوز اگر پیام فایروال آمد، شبکهٔ خصوصی و عمومی را مجاز کنید.',
        {'addr': '${p.host}:${p.port}'});
    return ips.isEmpty ? msg : '$msg\n${tr('نشانی‌های این گوشی: {ips}', {'ips': ips.join('، ')})}';
  }

  /// Sends the latest changes as a sync file (latest-wins on import, not a backup).
  Future<void> _exportSyncFile() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final f = await Backup.exportSyncFile();
      await Share.shareXFiles([XFile(f.path)]);
      if (mounted) setState(() => _status = tr('فایل همگام‌سازی ساخته شد'));
    } catch (e) {
      if (mounted) setState(() => _status = tr('خطا: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Reads a sync file made by the desktop app (or this phone).
  Future<void> _importSyncFile() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      // Android maps allowedExtensions to MIME types, and .moxasync has none, so
      // the file shows up greyed out. Let everything through and validate the
      // contents instead (Backup.importSyncFile checks the envelope).
      final files = await FilePicker.pickFiles(type: FileType.any);
      if (files.isEmpty) return;
      final path = files.single.path;
      if (path == null) return;
      final n = await Backup.importSyncFile(File(path));
      if (mounted) setState(() => _status = tr('{n} ردیف وارد یا به‌روزرسانی شد', {'n': n}));
    } on FormatException {
      if (mounted) setState(() => _status = tr('فایل همگام‌سازی معتبر نیست'));
    } catch (e) {
      if (mounted) setState(() => _status = tr('خطا: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _pairing;
    return Scaffold(
      appBar: AppBar(title: Text(tr('همگام‌سازی با رایانه'))),
      body: ListView(padding: EdgeInsets.all(16), children: [
        if (p == null) ...[
          Text(
              tr('در برنامهٔ رایانه «همگام‌سازی» را باز کنید و کد QR را اسکن کنید. گوشی و رایانه باید روی یک Wi-Fi باشند (هات‌اسپات گوشی هم همان شبکه حساب می‌شود).')),
          SizedBox(height: 16),
          FilledButton.icon(
              onPressed: _scan, icon: Icon(Icons.qr_code_scanner), label: Text(tr('اسکن کد'))),
          SizedBox(height: 24),
          TextField(
            controller: _manual,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                labelText: tr('یا نشانی moxarea://… را اینجا بچسبانید'), border: OutlineInputBorder()),
          ),
          SizedBox(height: 8),
          OutlinedButton(onPressed: () => _pair(_manual.text), child: Text(tr('اتصال'))),
        ] else ...[
          ListTile(
            leading: Icon(Icons.computer),
            title: Text('${p.host}:${p.port}', textDirection: TextDirection.ltr),
            subtitle: Text(tr('رایانهٔ جفت‌شده')),
          ),
          SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _sync,
            icon: _busy
                ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(Icons.sync),
            label: Text(tr('همگام‌سازی اکنون')),
          ),
          SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () async {
                    await SyncStore.clear();
                    if (mounted) setState(() => _pairing = null);
                  },
            child: Text(tr('حذف اتصال')),
          ),
          SizedBox(height: 8),
          Text(
            tr('همگام‌سازی نشانی رایانه را خودش روی شبکه پیدا می‌کند؛ کافی است برنامهٔ رایانه باز و پنجرهٔ همگام‌سازی باز باشد.'),
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ],
        SizedBox(height: 8),
        Divider(),
        ListTile(
          leading: Icon(Icons.file_present),
          title: Text(tr('همگام‌سازی با فایل (بدون Wi-Fi)')),
          subtitle: Text(tr('فایل فقط آخرین تغییرها را منتقل می‌کند (پشتیبان نیست)')),
        ),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _exportSyncFile,
              icon: Icon(Icons.upload),
              label: Text(tr('ساخت فایل همگام‌سازی')),
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _importSyncFile,
              icon: Icon(Icons.download),
              label: Text(tr('خواندن فایل همگام‌سازی')),
            ),
          ),
        ]),
        if (_status != null)
          Padding(padding: EdgeInsets.only(top: 16), child: Text(_status!)),
      ]),
    );
  }
}

class _ScanPage extends StatelessWidget {
  const _ScanPage();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('اسکن کد رایانه'))),
        body: MobileScanner(
          onDetect: (capture) {
            final raw = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
            if (raw != null && raw.startsWith('moxarea://')) Navigator.pop(context, raw);
          },
        ),
      );
}
