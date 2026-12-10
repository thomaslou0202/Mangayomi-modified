import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/lib.dart';
import 'package:mangayomi/eval/retired_runtime_service.dart';
import 'package:mangayomi/models/source.dart';

/// Aidoku is no longer shipped, but its sources can still be installed, or
/// come back from a backup or another device. Opening one must not crash:
/// it answers empty where the UI asks synchronously and says to migrate
/// everywhere else.
void main() {
  final source = Source()
    ..id = 1
    ..name = 'Old'
    ..baseUrl = 'https://example.com'
    ..sourceCodeLanguage = SourceCodeLanguage.aidoku;

  test('an Aidoku source gets the retired stand-in', () {
    final service = getExtensionService(source, '');
    expect(service, isA<RetiredRuntimeService>());
    expect(service.getHeaders(), isEmpty);
    expect(service.getFilterList().filters, isEmpty);
    expect(service.getSourcePreferences(), isEmpty);
    expect(service.supportsLatest, isFalse);
    expect(service.sourceBaseUrl, 'https://example.com');
  });

  test('every network call says to migrate, naming the source', () async {
    final service = getExtensionService(source, '');
    for (final call in <Future<Object?> Function()>[
      () => service.getPopular(1),
      () => service.getLatestUpdates(1),
      () => service.search('q', 1, []),
      () => service.getDetail('/x'),
      () => service.getPageList('/x'),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<RetiredRuntimeException>().having(
            (e) => e.toString(),
            'message',
            contains('Old'),
          ),
        ),
      );
    }
  });

  test('only Aidoku is retired, and it keeps its stored index', () {
    for (final language in SourceCodeLanguage.values) {
      expect(
        (Source()..sourceCodeLanguage = language).isRetired,
        language == SourceCodeLanguage.aidoku,
      );
    }
    expect(SourceCodeLanguage.aidoku.index, 4);
  });
}
