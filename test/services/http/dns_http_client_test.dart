import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/dns_http_client.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/http/rhttp/src/model/settings.dart';

/// Reads the server_name extension out of a TLS ClientHello, so the test
/// needs no certificate: the server only has to see the handshake start.
String? _sniFromClientHello(Uint8List b) {
  try {
    var i = 5 + 4 + 2 + 32; // record header, handshake header, version, random
    i += 1 + b[i]; // session id
    i += 2 + ((b[i] << 8) | b[i + 1]); // cipher suites
    i += 1 + b[i]; // compression methods
    final end = i + 2 + ((b[i] << 8) | b[i + 1]);
    i += 2;
    while (i + 4 <= end) {
      final type = (b[i] << 8) | b[i + 1];
      final len = (b[i + 2] << 8) | b[i + 3];
      if (type == 0) {
        // list length (2), name type (1), name length (2), name
        final nameLen = (b[i + 7] << 8) | b[i + 8];
        return String.fromCharCodes(b.sublist(i + 9, i + 9 + nameLen));
      }
      i += 4 + len;
    }
  } on RangeError {
    return null;
  }
  return null;
}

void main() {
  test(
    'plain HTTP connects to the resolved IP and keeps the host name',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      String? seenHost;
      server.listen((req) {
        seenHost = req.headers.host;
        req.response
          ..write('ok')
          ..close();
      });

      final lookups = <String>[];
      final client = createDnsHttpClient((host) async {
        lookups.add(host);
        // An unusable entry first: it must be skipped, not fail the request.
        return ['not-an-ip', '127.0.0.1'];
      });
      addTearDown(() => client.close(force: true));

      final req = await client.getUrl(
        Uri.parse('http://example.invalid:${server.port}/'),
      );
      final res = await req.close();
      expect(res.statusCode, 200);
      expect(await res.transform(const SystemEncoding().decoder).join(), 'ok');
      expect(lookups, ['example.invalid']);
      expect(seenHost, 'example.invalid');
    },
  );

  test('HTTPS connects to the resolved IP with the host name as SNI', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final hello = Completer<Uint8List>();
    server.listen((socket) {
      final buf = BytesBuilder();
      socket.listen((data) {
        buf.add(data);
        if (!hello.isCompleted && buf.length > 64) {
          hello.complete(buf.toBytes());
          socket.destroy();
        }
      }, onError: (_) {});
    });

    final client = createDnsHttpClient((host) async => ['127.0.0.1']);
    addTearDown(() => client.close(force: true));

    // The server never finishes the handshake, so the request fails; what
    // matters is what reached it.
    final request = client
        .getUrl(Uri.parse('https://example.invalid:${server.port}/'))
        .then((r) => r.close());
    await expectLater(request, throwsA(anything));
    final bytes = await hello.future.timeout(const Duration(seconds: 5));
    expect(bytes[0], 0x16, reason: 'a TLS handshake record');
    expect(_sniFromClientHello(bytes), 'example.invalid');
  });

  test(
    'a proxy is connected as before, without resolving the target',
    () async {
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      String? requested;
      proxy.listen((req) {
        requested = req.uri.toString();
        req.response
          ..write('via proxy')
          ..close();
      });

      final client = createDnsHttpClient(
        (host) async => fail('resolver must not be used through a proxy'),
      )..findProxy = (_) => 'PROXY 127.0.0.1:${proxy.port}';
      addTearDown(() => client.close(force: true));

      final res = await (await client.getUrl(
        Uri.parse('http://example.invalid/page'),
      )).close();
      expect(res.statusCode, 200);
      expect(requested, 'http://example.invalid/page');
    },
  );

  test('an empty answer fails instead of using the system DNS', () async {
    final client = createDnsHttpClient((host) async => []);
    addTearDown(() => client.close(force: true));
    await expectLater(
      client.getUrl(Uri.parse('http://localhost:1/')),
      throwsA(isA<SocketException>()),
    );
  });

  group('MClient Dart client', () {
    final doh = DnsSettings.dynamic(resolver: (host) async => ['127.0.0.1']);

    tearDown(MClient.dartDnsPool.clear);

    test('without DNS settings stays the plain default client', () {
      expect(identical(MClient.dartClient(), MClient.defaultClient), isTrue);
      expect(
        identical(
          MClient.httpClient(reqcopyWith: {'useDartHttpClient': true}),
          MClient.defaultClient,
        ),
        isTrue,
      );
    });

    test('with DNS settings is cached per DNS key', () {
      final a = MClient.httpClient(
        reqcopyWith: {'useDartHttpClient': true},
        dnsSettings: doh,
        dnsKey: 'doh:1',
      );
      final again = MClient.dartClient(dnsSettings: doh, dnsKey: 'doh:1');
      final other = MClient.dartClient(dnsSettings: doh, dnsKey: 'doh:2');
      expect(identical(a, MClient.defaultClient), isFalse);
      expect(identical(a, again), isTrue);
      expect(identical(a, other), isFalse);
    });

    test(
      'closing a pooled client does not break it for other callers',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((req) => req.response.close());

        final client = MClient.dartClient(dnsSettings: doh, dnsKey: 'doh:1');
        client.close();
        final res = await MClient.dartClient(
          dnsSettings: doh,
          dnsKey: 'doh:1',
        ).get(Uri.parse('http://example.invalid:${server.port}/'));
        expect(res.statusCode, 200);
      },
    );
  });
}
