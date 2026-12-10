import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/lib.dart';
import 'package:mangayomi/eval/retired_runtime_service.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/isolate_service.dart';

/// LNReader and Aidoku are no longer shipped, but their sources can still be
/// installed, or come back from a backup or another device. Opening one must
/// not crash: it answers empty where the UI asks synchronously and says to
/// migrate everywhere else.
void main() {
  const retired = {
    SourceCodeLanguage.lnreader: 'LNReader',
    SourceCodeLanguage.aidoku: 'Aidoku',
  };

  Source sourceIn(SourceCodeLanguage language) => Source()
    ..id = 1
    ..name = 'Old'
    ..baseUrl = 'https://example.com'
    ..sourceCodeLanguage = language
    // Whatever the old runtime ran; it must never be evaluated now.
    ..sourceCode = 'exports.default = {};';

  for (final MapEntry(key: language, value: runtime) in retired.entries) {
    group(runtime, () {
      test('a source gets the retired stand-in', () {
        final service = getExtensionService(sourceIn(language), '');
        expect(service, isA<RetiredRuntimeService>());
        expect(service.getHeaders(), isEmpty);
        expect(service.getFilterList().filters, isEmpty);
        expect(service.getSourcePreferences(), isEmpty);
        expect(service.supportsLatest, isFalse);
        expect(service.sourceBaseUrl, 'https://example.com');
      });

      test(
        'every network call says to migrate, naming source and runtime',
        () async {
          final service = getExtensionService(sourceIn(language), '');
          for (final call in <Future<Object?> Function()>[
            () => service.getPopular(1),
            () => service.getLatestUpdates(1),
            () => service.search('q', 1, []),
            () => service.getDetail('/x'),
            () => service.getPageList('/x'),
            () => service.getHtmlContent('Old', '/x'),
          ]) {
            await expectLater(
              call(),
              throwsA(
                isA<RetiredRuntimeException>().having(
                  (e) => e.toString(),
                  'message',
                  allOf(contains('Old'), contains(runtime)),
                ),
              ),
            );
          }
        },
      );

      test('the path the app opens a title through stays on the root '
          'isolate and fails with the migrate message', () async {
        final source = sourceIn(language);
        expect(runsInWorkerIsolate(source), isFalse);
        await expectLater(
          GetIsolateService().get<Object?>(
            source: source,
            serviceType: 'getDetail',
            url: '/novel/1',
          ),
          throwsA(isA<RetiredRuntimeException>()),
        );
      });
    });
  }

  test('only LNReader and Aidoku are retired, and they keep their index', () {
    for (final language in SourceCodeLanguage.values) {
      expect(
        (Source()..sourceCodeLanguage = language).isRetired,
        retired.containsKey(language),
      );
    }
    // Stored by index in the library and in synced data.
    expect(SourceCodeLanguage.lnreader.index, 3);
    expect(SourceCodeLanguage.aidoku.index, 4);
  });
}
