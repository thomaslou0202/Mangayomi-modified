import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/m_client.dart';

/// Every HTTP client is built in `MClient`, so cookies, User-Agent, DNS and
/// Cloudflare handling have one place to change. Callers that used to build
/// `http.Client()` or call `http.get` themselves were each a spot a fix in
/// `MClient` silently did not reach; this keeps new ones from creeping back.
void main() {
  // MClient is where clients are built; the embedded rhttp package is
  // third-party code and generated files are not hand-written.
  bool exempt(String path) =>
      path.endsWith('lib/services/http/m_client.dart') ||
      path.contains('lib/services/http/rhttp/') ||
      path.endsWith('.g.dart');

  final constructors = <RegExp>[
    RegExp(r'\bIOClient\s*\('),
    RegExp(r'\bInterceptedClient\s*\.\s*build\s*\('),
  ];
  const topLevelCalls = r'(get|post|put|patch|delete|head|read|readBytes)\s*\(';

  List<String> violations() {
    final found = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !exempt(f.path.replaceAll(r'\', '/')));
    for (final file in files) {
      final source = file.readAsStringSync();
      final patterns = [...constructors];

      // `package:http` imported under a prefix: `prefix.Client()` and
      // `prefix.get(...)` open a connection without MClient.
      final prefixed = RegExp(
        r'''import\s+'package:http/http\.dart'\s+as\s+(\w+)\s*;''',
      ).allMatches(source).map((m) => m.group(1)!);
      for (final prefix in prefixed) {
        patterns
          ..add(RegExp('\\b$prefix\\s*\\.\\s*Client\\s*\\(\\s*\\)'))
          ..add(RegExp('\\b$prefix\\s*\\.\\s*$topLevelCalls'));
      }

      // Imported without a prefix: a bare `Client()` is the package's.
      final unprefixed = RegExp(
        r'''import\s+'package:(http/http|http_interceptor/http_interceptor)\.dart'\s*;''',
      ).hasMatch(source);
      if (unprefixed) patterns.add(RegExp(r'(?<![\w.])Client\s*\(\s*\)'));

      for (final pattern in patterns) {
        for (final match in pattern.allMatches(source)) {
          final line = source.substring(0, match.start).split('\n').length;
          found.add('${file.path}:$line  ${match.group(0)}');
        }
      }
    }
    return found;
  }

  test('HTTP clients are only built inside MClient', () {
    final found = violations();
    expect(
      found,
      isEmpty,
      reason:
          'Use MClient.init(...) or, for requests that must not carry stored '
          'cookies/User-Agent, MClient.plain()/plainGet/plainPost/plainHead:\n'
          '${found.join('\n')}',
    );
  });

  group('MClient plain requests', () {
    late HttpServer server;
    late Uri base;
    final seen = <HttpHeaders>[];

    setUp(() async {
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://${server.address.host}:${server.port}');
      server.listen((request) async {
        seen.add(request.headers);
        final body = await request.fold<List<int>>(
          [],
          (all, chunk) => all..addAll(chunk),
        );
        request.response
          ..statusCode = 200
          ..write('${request.method}:${String.fromCharCodes(body)}');
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('get/post/head reach the server unchanged', () async {
      final get = await MClient.plainGet(
        base.resolve('/a'),
        headers: {'User-Agent': 'explicit'},
      );
      expect(get.statusCode, 200);
      expect(get.body, 'GET:');

      final post = await MClient.plainPost(base.resolve('/b'), body: 'x=1');
      expect(post.body, 'POST:x=1');

      final head = await MClient.plainHead(base.resolve('/c'));
      expect(head.statusCode, 200);

      // An explicit User-Agent is kept, and nothing fills one in otherwise
      // beyond dart:io's own default — no stored identity, no cookies.
      expect(seen[0].value(HttpHeaders.userAgentHeader), 'explicit');
      for (final headers in seen) {
        expect(headers.value(HttpHeaders.cookieHeader), isNull);
      }
      expect(seen[1].value(HttpHeaders.userAgentHeader), startsWith('Dart/'));
    });
  });
}
