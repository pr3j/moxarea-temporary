// Phone side of the local-network sync. Mirrors notices_core::sync (Rust); see docs/SYNC.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as hash;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'crypto.dart';
import 'db.dart';
import 'license.dart';
import 'storage.dart';

/// Must match `sync::DISCOVERY_PORT` on the desktop.
const int kSyncDiscoveryPort = 47801;
const String _kProbe = 'MOXAREA-DISCOVER-1';

class DiscoveredPeer {
  final String host;
  final int port;
  const DiscoveredPeer(this.host, this.port);
}

/// Broadcasts a probe on every IPv4 network this phone is on and returns the
/// first desktop that answers. The reply's source address is the address the
/// phone can actually reach, so this survives a moved desktop (new Wi-Fi,
/// hotspot, or a different HTTP port).
Future<DiscoveredPeer?> discoverDesktop({
  int port = kSyncDiscoveryPort,
  Duration window = const Duration(seconds: 2),
  List<String>? targets,
}) async {
  final destinations = targets ?? await broadcastTargets();
  if (destinations.isEmpty) return null;
  final RawDatagramSocket sock;
  try {
    sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  } on SocketException {
    return null;
  }
  sock.broadcastEnabled = true;
  final completer = Completer<DiscoveredPeer?>();
  final sub = sock.listen((event) {
    if (event != RawSocketEvent.read) return;
    final dg = sock.receive();
    if (dg == null) return;
    final parts = utf8.decode(dg.data, allowMalformed: true).trim().split(' ');
    if (parts.length != 2 || parts[0] != 'MOXAREA') return;
    final p = int.tryParse(parts[1]);
    if (p != null && !completer.isCompleted) {
      completer.complete(DiscoveredPeer(dg.address.address, p));
    }
  }, onError: (_) {});
  final probe = utf8.encode(_kProbe);
  for (final d in destinations) {
    try {
      sock.send(probe, InternetAddress(d), port);
    } catch (_) {}
  }
  final timer = Timer(window, () {
    if (!completer.isCompleted) completer.complete(null);
  });
  try {
    return await completer.future;
  } finally {
    timer.cancel();
    await sub.cancel();
    sock.close();
  }
}

/// Every /24 broadcast of this phone's IPv4 addresses, plus the limited broadcast.
Future<List<String>> broadcastTargets() async {
  final out = <String>{'255.255.255.255'};
  try {
    for (final ni
        in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLinkLocal: false)) {
      for (final a in ni.addresses) {
        final b = a.address.split('.');
        if (b.length == 4) out.add('${b[0]}.${b[1]}.${b[2]}.255');
      }
    }
  } catch (_) {}
  return out.toList();
}

/// IPv4 addresses of this phone, for the "not on the same network" hint.
Future<List<String>> localIpv4() async {
  final out = <String>[];
  try {
    for (final ni
        in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLinkLocal: false)) {
      for (final a in ni.addresses) {
        out.add(a.address);
      }
    }
  } catch (_) {}
  return out;
}

class SyncException implements Exception {
  final int status;
  final String message;
  SyncException(this.status, this.message);
  @override
  String toString() => 'HTTP $status: $message';
}

class SyncReport {
  final int changed, uploaded, downloaded;
  const SyncReport(this.changed, this.uploaded, this.downloaded);
}

class SyncPairing {
  final String host;
  final int port;
  final Uint8List secret; // 16 bytes
  const SyncPairing(this.host, this.port, this.secret);

  /// moxarea://sync?h=192.168.1.20&p=47800&k=<32 hex chars>
  static SyncPairing parse(String uri) {
    final u = Uri.parse(uri.trim());
    if (u.scheme != 'moxarea' || u.host != 'sync') throw const FormatException('not a sync code');
    final h = u.queryParameters['h'];
    final port = int.tryParse(u.queryParameters['p'] ?? '');
    final k = u.queryParameters['k'];
    if (h == null || port == null || k == null) throw const FormatException('incomplete sync code');
    final secret = unhex(k);
    if (secret.length != 16) throw const FormatException('bad pairing key');
    return SyncPairing(h, port, secret);
  }

  String toStored() => jsonEncode({'h': host, 'p': port, 'k': hex(secret)});
  static SyncPairing fromStored(String s) {
    final m = jsonDecode(s) as Map<String, dynamic>;
    return SyncPairing(m['h'] as String, m['p'] as int, unhex(m['k'] as String));
  }
}

class SyncStore {
  static const _s = FlutterSecureStorage();
  static Future<SyncPairing?> load() async {
    final v = await _s.read(key: 'sync_pairing');
    return v == null ? null : SyncPairing.fromStored(v);
  }

  static Future<void> save(SyncPairing p) => _s.write(key: 'sync_pairing', value: p.toStored());
  static Future<void> clear() => _s.delete(key: 'sync_pairing');
}

class SyncClient {
  final SyncPairing peer;
  SyncClient(this.peer);

  int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// Cheap reachability check before a full sync (TCP connect only).
  Future<void> probe({Duration timeout = const Duration(seconds: 3)}) async {
    final s = await Socket.connect(peer.host, peer.port, timeout: timeout);
    s.destroy();
  }

  Map<String, Object?> _header([Map<String, Object?> extra = const {}]) =>
      {'ts': _now(), 'rid': hex(randomBytes(16)), ...extra};

  Future<Uint8List> _call(String path, List<int> plain) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(Uri.parse('http://${peer.host}:${peer.port}$path'));
      req.headers.contentType = ContentType.binary;
      final sealed = await encrypt(syncRequestKey(peer.secret), plain);
      req.contentLength = sealed.length;
      req.add(sealed);
      final res = await req.close().timeout(const Duration(minutes: 2));
      final b = BytesBuilder();
      await for (final chunk in res) {
        b.add(chunk);
      }
      final body = b.takeBytes();
      if (res.statusCode != 200) {
        throw SyncException(res.statusCode, utf8.decode(body, allowMalformed: true));
      }
      return decrypt(syncResponseKey(peer.secret), body);
    } finally {
      client.close(force: true);
    }
  }

  /// One full round: exchange rows, upload files the desktop lacks, download files we lack.
  Future<SyncReport> syncOnce() async {
    final db = AppDb.instance;
    String? localLicense;
    try {
      final lf = await LicenseStore.instance.licenseFile();
      if (await lf.exists()) localLicense = await lf.readAsString();
    } catch (_) {}
    final req = _header({
      'snapshot': await db.snapshot(),
      if (localLicense != null) 'license': localLicense,
    });
    final res = jsonDecode(utf8.decode(await _call('/v1/sync', utf8.encode(jsonEncode(req)))))
        as Map<String, dynamic>;
    if (res['rid'] != req['rid']) throw const FormatException('response does not match request');
    final changed = await db.mergeSnapshot(res['snapshot'] as Map<String, dynamic>);

    final remoteLicense = res['license'];
    if (remoteLicense is String && remoteLicense.isNotEmpty) {
      try {
        final lf = await LicenseStore.instance.licenseFile();
        await lf.writeAsString(remoteLicense);
      } catch (_) {}
    }

    var uploaded = 0, downloaded = 0;
    for (final name in (res['need'] as List? ?? const []).cast<String>()) {
      if (!isSafeName(name) || !await File(await attachmentPath(name)).exists()) continue;
      final bytes = await readAttachment(name);
      final hdr = utf8.encode(jsonEncode(_header({'name': name})));
      final len = Uint8List(4)..buffer.asByteData().setUint32(0, hdr.length, Endian.little);
      await _call('/v1/file/put', [...len, ...hdr, ...bytes]);
      uploaded++;
    }

    for (final name in await missingFiles()) {
      final bytes = await _call('/v1/file/get', utf8.encode(jsonEncode(_header({'name': name}))));
      // content-addressed: the name embeds the SHA-256 prefix of the file
      if (!nameMatchesDigest(name, hash.sha256.convert(bytes).toString())) {
        throw const FormatException('downloaded file failed integrity check');
      }
      await writePlain(name, bytes);
      downloaded++;
    }
    return SyncReport(changed, uploaded, downloaded);
  }
}
