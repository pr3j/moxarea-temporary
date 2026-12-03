import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxarea/sync_client.dart';

void main() {
  test('discovery returns the address and port of the desktop that answers', () async {
    final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sub = server.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = server.receive();
      if (dg == null) return;
      if (utf8.decode(dg.data) == 'MOXAREA-DISCOVER-1') {
        server.send(utf8.encode('MOXAREA 47800'), dg.address, dg.port);
      }
    });
    final peer = await discoverDesktop(
      port: server.port,
      targets: ['127.0.0.1'],
      window: const Duration(seconds: 3),
    );
    expect(peer, isNotNull);
    expect(peer!.host, '127.0.0.1');
    expect(peer.port, 47800);
    await sub.cancel();
    server.close();
  });

  test('discovery gives up when nobody answers', () async {
    final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final peer = await discoverDesktop(
      port: server.port,
      targets: ['127.0.0.1'],
      window: const Duration(milliseconds: 200),
    );
    expect(peer, isNull);
    server.close();
  });

  test('unknown replies are ignored', () async {
    final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sub = server.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = server.receive();
      if (dg == null) return;
      server.send(utf8.encode('HELLO 1'), dg.address, dg.port);
    });
    final peer = await discoverDesktop(
      port: server.port,
      targets: ['127.0.0.1'],
      window: const Duration(milliseconds: 300),
    );
    expect(peer, isNull);
    await sub.cancel();
    server.close();
  });
}
