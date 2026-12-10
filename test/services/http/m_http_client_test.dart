import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:d4rt/d4rt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/eval/dart/bridge/registrer.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/services/http/m_client.dart';

// Real clients set the request on their responses; the prompt reads its URL.
http.Response _challenge(http.BaseRequest request) => http.Response(
  '<html>challenge</html>',
  403,
  headers: {'cf-mitigated': 'challenge'},
  request: request,
);

void main() {
  final forwarded = <(String?, int)>[];

  setUp(() {
    forwarded.clear();
    // Outside a worker isolate the alert is a toast, which needs a running
    // app; the forwarder lets the tests see it instead.
    cloudflareAlertForwarder = (url, status) => forwarded.add((url, status));
  });
  tearDown(() => cloudflareAlertForwarder = null);

  Settings settingsWith({List<MCookie>? cookies, String? userAgent}) =>
      Settings()
        ..cookiesList = cookies
        ..userAgent = userAgent;

  MHttpClient clientFor(
    MockClient inner, {
    Settings? settings,
    Future<bool> Function(Uri url)? solve,
    Map<String, dynamic>? reqcopyWith,
    bool showCloudFlareError = true,
    bool useDefaultUserAgent = false,
  }) => MHttpClient(
    inner,
    reqcopyWith: reqcopyWith,
    showCloudFlareError: showCloudFlareError,
    useDefaultUserAgent: useDefaultUserAgent,
    solveChallenge: solve ?? (_) async => fail('no challenge expected'),
    readSettings: () => settings,
  );

  group('stored identity', () {
    test('attaches the host cookie and configured User-Agent', () async {
      late http.Request seen;
      final client = clientFor(
        MockClient((request) async {
          seen = request;
          return http.Response('ok', 200);
        }),
        settings: settingsWith(
          cookies: [MCookie(host: 'example.com', cookie: 'a=1')],
          userAgent: 'Stored UA',
        ),
      );

      await client.get(Uri.parse('https://www.example.com/page'));

      expect(seen.headers[HttpHeaders.cookieHeader], 'a=1');
      expect(seen.headers[HttpHeaders.userAgentHeader], 'Stored UA');
    });

    test('keeps a Cookie and User-Agent the caller set', () async {
      late http.Request seen;
      final client = clientFor(
        MockClient((request) async {
          seen = request;
          return http.Response('ok', 200);
        }),
        settings: settingsWith(
          cookies: [MCookie(host: 'example.com', cookie: 'a=1')],
          userAgent: 'Stored UA',
        ),
      );

      await client.get(
        Uri.parse('https://example.com/'),
        headers: {'Cookie': 'own=2', 'User-Agent': 'Own UA'},
      );

      expect(seen.headers['Cookie'], 'own=2');
      expect(seen.headers['User-Agent'], 'Own UA');
      expect(seen.headers.keys.where((k) => k.toLowerCase() == 'cookie'), [
        'Cookie',
      ]);
    });

    test('adds the User-Agent without cookies only when asked to', () async {
      final seen = <http.Request>[];
      final inner = MockClient((request) async {
        seen.add(request);
        return http.Response('ok', 200);
      });
      final settings = settingsWith(userAgent: 'Stored UA');

      await clientFor(inner, settings: settings).get(Uri.parse('https://a/'));
      await clientFor(
        inner,
        settings: settings,
        useDefaultUserAgent: true,
      ).get(Uri.parse('https://a/'));

      expect(seen[0].headers[HttpHeaders.userAgentHeader], isNull);
      expect(seen[1].headers[HttpHeaders.userAgentHeader], 'Stored UA');
    });
  });

  group('reqcopyWith', () {
    test('applies redirect and connection options', () async {
      late http.Request seen;
      final client = clientFor(
        MockClient((request) async {
          seen = request;
          return http.Response('ok', 200);
        }),
        reqcopyWith: {
          'followRedirects': false,
          'maxRedirects': 3,
          'persistentConnection': false,
          // Meaningless for a plain Request, whose setter throws; it must
          // not break the request.
          'contentLength': 99,
        },
      );

      final response = await client.post(Uri.parse('https://a/'), body: 'abc');

      expect(response.statusCode, 200);
      expect(seen.followRedirects, isFalse);
      expect(seen.maxRedirects, 3);
      expect(seen.persistentConnection, isFalse);
      expect(seen.bodyBytes, utf8.encode('abc'));
    });

    test('sets contentLength on a streamed request', () async {
      int? contentLength;
      final client = clientFor(
        MockClient.streaming((request, body) async {
          contentLength = request.contentLength;
          await body.drain<void>();
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
        reqcopyWith: {'contentLength': 3},
      );
      final request = http.StreamedRequest('POST', Uri.parse('https://a/'));
      request.sink
        ..add([1, 2, 3])
        ..close();

      await client.send(request);

      expect(contentLength, 3);
    });
  });

  group('Cloudflare challenge', () {
    test('solves and retries a get, sending the new cookie', () async {
      final cookies = <MCookie>[];
      final settings = settingsWith(cookies: cookies);
      final seen = <http.Request>[];
      final solved = <Uri>[];
      final client = clientFor(
        MockClient((request) async {
          seen.add(request);
          return seen.length == 1
              ? _challenge(request)
              : http.Response('ok', 200);
        }),
        settings: settings,
        solve: (url) async {
          solved.add(url);
          cookies.add(MCookie(host: 'example.com', cookie: 'cf_clearance=x'));
          return true;
        },
      );

      final response = await client.get(Uri.parse('https://example.com/a'));

      expect(response.statusCode, 200);
      expect(response.body, 'ok');
      expect(solved, [Uri.parse('https://example.com/a')]);
      expect(seen, hasLength(2));
      expect(seen[0].headers[HttpHeaders.cookieHeader], isNull);
      expect(seen[1].headers[HttpHeaders.cookieHeader], 'cf_clearance=x');
      expect(forwarded, isEmpty);
    });

    test('solves and retries through send() too', () async {
      // http_interceptor's send() cast the retried Response to a
      // StreamedResponse and threw a TypeError right after solving.
      var calls = 0;
      final client = clientFor(
        MockClient((request) async {
          calls++;
          return calls == 1 ? _challenge(request) : http.Response('ok', 200);
        }),
        solve: (_) async => true,
      );
      final request = http.Request('POST', Uri.parse('https://example.com/'))
        ..body = '{"q":1}';

      final response = await client.send(request);

      expect(response.statusCode, 200);
      expect(await response.stream.bytesToString(), 'ok');
      expect(calls, 2);
      // The caller's request is left as given.
      expect(request.finalized, isFalse);
    });

    test('gives up after two retries and reports the challenge', () async {
      var calls = 0;
      var solves = 0;
      final client = clientFor(
        MockClient((request) async {
          calls++;
          return _challenge(request);
        }),
        solve: (_) async {
          solves++;
          return true;
        },
      );

      final response = await client.get(Uri.parse('https://example.com/b'));

      expect(response.statusCode, 403);
      expect(calls, 1 + MHttpClient.maxRetryAttempts);
      expect(solves, MHttpClient.maxRetryAttempts);
      expect(forwarded, [('https://example.com/b', 403)]);
    });

    test('does not retry when the challenge cannot be solved', () async {
      var calls = 0;
      final client = clientFor(
        MockClient((request) async {
          calls++;
          return _challenge(request);
        }),
        solve: (_) async => false,
      );

      final response = await client.get(Uri.parse('https://example.com/'));

      expect(response.statusCode, 403);
      expect(calls, 1);
      expect(forwarded, hasLength(1));
    });

    test('counts retries per request, not per client', () async {
      // The interceptor kept one counter on the client, so concurrent
      // requests through a cached client ate each other's retries.
      final attempts = <String, int>{};
      final gate = Completer<void>();
      var solving = 0;
      final client = clientFor(
        MockClient((request) async {
          final path = request.url.path;
          final n = attempts[path] = (attempts[path] ?? 0) + 1;
          return n <= 2 ? _challenge(request) : http.Response(path, 200);
        }),
        solve: (_) async {
          // Hold both requests mid-retry so they really overlap.
          if (++solving == 2) gate.complete();
          await gate.future;
          return true;
        },
      );

      final responses = await Future.wait([
        client.get(Uri.parse('https://example.com/one')),
        client.get(Uri.parse('https://example.com/two')),
      ]);

      expect(responses.map((r) => r.statusCode), [200, 200]);
      expect(attempts, {'/one': 3, '/two': 3});
      expect(forwarded, isEmpty);
    });

    test('showCloudFlareError: false neither solves nor prompts', () async {
      var calls = 0;
      final client = clientFor(
        MockClient((request) async {
          calls++;
          return _challenge(request);
        }),
        showCloudFlareError: false,
      );

      final response = await client.get(Uri.parse('https://example.com/'));

      expect(response.statusCode, 403);
      expect(calls, 1);
      expect(forwarded, isEmpty);
    });

    test('a streamed request is sent once and only prompts', () async {
      var calls = 0;
      final client = clientFor(
        MockClient.streaming((request, body) async {
          calls++;
          await body.drain<void>();
          return http.StreamedResponse(
            Stream.value(utf8.encode('challenge')),
            403,
            headers: {'cf-mitigated': 'challenge'},
            request: request,
          );
        }),
      );
      final request = http.StreamedRequest(
        'POST',
        Uri.parse('https://example.com/upload'),
      );
      request.sink
        ..add([1, 2])
        ..close();

      final response = await client.send(request);

      expect(response.statusCode, 403);
      expect(calls, 1);
      expect(forwarded, [('https://example.com/upload', 403)]);
    });

    test('CloudflareAlertScope only sees the final response', () async {
      final shown = <http.BaseResponse>[];
      var calls = 0;
      final client = clientFor(
        MockClient((request) async {
          calls++;
          return calls == 1 ? _challenge(request) : http.Response('ok', 200);
        }),
        solve: (_) async => true,
      );

      await CloudflareAlertScope(onShow: shown.add).run<bool>(() async {
        await client.get(Uri.parse('https://example.com/'));
        return false;
      }, hasUsableResult: (result) => result);

      // The solved challenge in between is not a reason to prompt, even
      // though the operation produced nothing usable.
      expect(shown, isEmpty);

      calls = 0;
      final blocked = clientFor(
        MockClient((request) async => _challenge(request)),
        solve: (_) async => false,
      );
      await CloudflareAlertScope(onShow: shown.add).run<bool>(() async {
        await blocked.get(Uri.parse('https://example.com/blocked'));
        return false;
      }, hasUsableResult: (result) => result);

      expect(shown, hasLength(1));
      expect(shown.single.request?.url.path, '/blocked');
      expect(forwarded, isEmpty);
    });
  });

  group('request body', () {
    test('sends binary bodyBytes unchanged', () async {
      // Request.copyWith decoded bodyBytes as UTF-8 and threw here.
      late http.Request seen;
      final client = clientFor(
        MockClient((request) async {
          seen = request;
          return http.Response('ok', 200);
        }),
      );
      final bytes = [0xff, 0xfe, 0x00, 0x80, 0x7f];
      final request = http.Request('POST', Uri.parse('https://a/'))
        ..headers['content-type'] = 'application/octet-stream'
        ..bodyBytes = bytes;

      await client.send(request);

      expect(seen.bodyBytes, bytes);
      expect(seen.headers['content-type'], 'application/octet-stream');
    });

    test('a GET gets no content-type', () async {
      late http.Request seen;
      final client = clientFor(
        MockClient((request) async {
          seen = request;
          return http.Response('ok', 200);
        }),
      );

      await client.get(Uri.parse('https://a/'));

      expect(
        seen.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('content-type')),
      );
      expect(seen.bodyBytes, isEmpty);
    });

    test('a streamed request body arrives and does not hang', () async {
      final client = clientFor(
        MockClient.streaming((request, body) async {
          final bytes = await body.toBytes();
          return http.StreamedResponse(Stream.value(bytes), 200);
        }),
      );
      final request = http.StreamedRequest('PUT', Uri.parse('https://a/'));
      request.sink
        ..add(utf8.encode('streamed'))
        ..close();

      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 5));

      expect(await response.stream.bytesToString(), 'streamed');
    });
  });

  test('a Dart extension can build and use Client() through d4rt', () async {
    // What a Dart extension does with the client MClient.init returns:
    // construct it through the bridge and call it from interpreted code.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..write('from ${request.uri.path}')
        ..close();
    });

    final interpreter = D4rt();
    RegistrerBridge.registerBridge(interpreter);
    final result = await interpreter.execute(
      source:
          '''
import 'package:mangayomi/bridge_lib.dart';

Future<String> main() async {
  final client = Client();
  final res = await client.get(
    Uri.parse('http://127.0.0.1:${server.port}/bridged'),
  );
  return res.body;
}
''',
    );

    expect(result, 'from /bridged');
  });
}
