import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/isolate_service.dart';

void main() {
  group('runsInWorkerIsolate', () {
    Source sourceIn(SourceCodeLanguage language) =>
        Source()..sourceCodeLanguage = language;

    test('moves every extension type except retired ones off the root '
        'isolate', () {
      for (final language in SourceCodeLanguage.values) {
        expect(
          runsInWorkerIsolate(sourceIn(language)),
          language != SourceCodeLanguage.aidoku &&
              language != SourceCodeLanguage.lnreader,
          reason: '$language',
        );
      }
    });
  });

  group('Cloudflare alert from a worker isolate', () {
    tearDown(() => cloudflareAlertForwarder = null);

    test('is handed to the forwarder instead of a toast', () async {
      final forwarded = <(String?, int)>[];
      cloudflareAlertForwarder = (url, status) => forwarded.add((url, status));

      final request = http.Request(
        'GET',
        Uri.parse('https://example.com/book/1'),
      );
      final response = http.Response(
        '<html>challenge</html>',
        403,
        headers: {'cf-mitigated': 'challenge'},
        request: request,
      );

      reportFinalResponse(response, showCloudFlareError: true);

      expect(forwarded, [('https://example.com/book/1', 403)]);
    });

    test('is not raised for an ordinary response', () async {
      final forwarded = <(String?, int)>[];
      cloudflareAlertForwarder = (url, status) => forwarded.add((url, status));

      reportFinalResponse(
        http.Response(
          'ok',
          200,
          request: http.Request('GET', Uri.parse('https://example.com/')),
        ),
        showCloudFlareError: true,
      );

      expect(forwarded, isEmpty);
    });
  });
}
