import 'dart:async';

import 'package:flutter_qjs/flutter_qjs.dart' hide getJavascriptRuntime;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/js_errors.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/eval/js_runtime.dart';
import 'package:mangayomi/eval/lnreader/service.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/isolate_service.dart';

// A broken or hostile source used to be able to loop forever or allocate until
// the worker died. These tests pin the QuickJS limits from js_runtime.dart:
// the script is stopped, the reader is told why, and the next request still
// works.

const _healthyPopular = '''
  async getPopular(page) {
    return { list: [{ name: "ok", link: "/ok", imageUrl: "" }], hasNextPage: false };
  }
''';

Source _jsSource(String body, {String name = 'LimitTestJs'}) => Source()
  ..id = 9101
  ..name = name
  ..lang = 'en'
  ..baseUrl = 'https://example.com'
  ..sourceCodeLanguage = SourceCodeLanguage.javascript
  ..sourceCode =
      '''
class DefaultExtension extends MProvider {
$body
}
''';

Source _lnReaderSource(String plugin) => Source()
  ..id = 9102
  ..name = 'LimitTestLnReader'
  ..baseUrl = 'https://example.com'
  ..sourceCodeLanguage = SourceCodeLanguage.lnreader
  ..sourceCode = plugin;

/// flutter_qjs prints a "reference leak" report from every dispose; keep it
/// out of the test log.
Future<T> _quiet<T>(Future<T> Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
);

/// What the worker does for one request: a fresh service, the call, dispose.
/// Under `flutter test` the pool is off and GetIsolateService runs this same
/// path on the calling isolate.
Future<MPages> _popularThroughWorkerPath(Source source) => GetIsolateService()
    .get<MPages>(source: source, serviceType: 'getPopular', page: 1);

TypeMatcher<JsLimitExceededException> _limitError(String mentioning) =>
    isA<JsLimitExceededException>().having(
      (e) => e.toString(),
      'message',
      contains(mentioning),
    );

void main() {
  setUp(() {
    // Short so the loop tests do not burn 20 s of CPU each; the memory tests
    // run against the real limit.
    debugJsRuntimeTimeoutOverride = const Duration(milliseconds: 300);
    expect(liveJsRuntimes, 0);
  });

  tearDown(() {
    debugJsRuntimeTimeoutOverride = null;
    // A stopped script must not leave its engine behind.
    expect(liveJsRuntimes, 0);
  });

  test('every runtime is created with the limits', () {
    debugJsRuntimeTimeoutOverride = null;
    final runtime = getJavascriptRuntime() as QuickJsRuntime2;
    try {
      expect(runtime.stackSize, jsRuntimeStackSize);
      expect(runtime.memoryLimit, jsRuntimeMemoryLimit);
      expect(runtime.timeout, jsRuntimeTimeout.inMilliseconds);
    } finally {
      runZoned(
        () => disposeJsRuntime(runtime),
        zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
      );
    }
  });

  group('JS source', () {
    test(
      'an infinite loop is interrupted, then the next request works',
      () => _quiet(() async {
        final stuck = _jsSource('''
  async getPopular(page) {
    await null;
    while (true) {}
  }
''', name: 'Stuck');

        await expectLater(
          _popularThroughWorkerPath(stuck),
          throwsA(
            _limitError('Stuck').having(
              (e) => e.toString(),
              'message',
              allOf(contains('getPopular'), contains('seconds')),
            ),
          ),
        );

        final next = await _popularThroughWorkerPath(
          _jsSource(_healthyPopular),
        );
        expect(next.list.single.name, 'ok');
      }),
    );

    test(
      'a loop in a synchronous call is interrupted with a clear error',
      () => _quiet(() async {
        final service = JsExtensionService(
          _jsSource('''
  getHeaders(url) { while (true) {} }
  $_healthyPopular
'''),
        );
        try {
          expect(
            service.getHeaders,
            throwsA(
              isA<Exception>().having(
                (e) => e.toString(),
                'message',
                contains('seconds'),
              ),
            ),
          );
          // The same engine survives being interrupted.
          expect((await service.getPopular(1)).list.single.name, 'ok');
        } finally {
          service.dispose();
        }
      }),
    );

    test(
      'a loop while loading the source is interrupted and the engine freed',
      () => _quiet(() async {
        final source = _jsSource('')
          ..sourceCode = 'while (true) {}\nclass DefaultExtension {}';

        await expectLater(
          _popularThroughWorkerPath(source),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              allOf(contains('loading the source'), contains('seconds')),
            ),
          ),
        );

        final next = await _popularThroughWorkerPath(
          _jsSource(_healthyPopular),
        );
        expect(next.list, hasLength(1));
      }),
    );

    test(
      'a large allocation is refused, then the next request works',
      () => _quiet(() async {
        final greedy = _jsSource('''
  async getPopular(page) {
    const buffer = new ArrayBuffer(${jsRuntimeMemoryLimit * 2});
    return { list: [], hasNextPage: buffer.byteLength > 0 };
  }
''');

        await expectLater(
          _popularThroughWorkerPath(greedy),
          throwsA(_limitError('MB of memory')),
        );

        final next = await _popularThroughWorkerPath(
          _jsSource(_healthyPopular),
        );
        expect(next.list.single.name, 'ok');
      }),
    );

    test(
      'memory grown step by step is cut off at the limit',
      () => _quiet(() async {
        final service = JsExtensionService(
          _jsSource('''
  async getPopular(page) {
    const chunks = [];
    for (;;) chunks.push("x".repeat(1 << 20) + chunks.length);
  }
  getHeaders(url) { return { "Referer": url }; }
'''),
        );
        try {
          await expectLater(
            service.getPopular(1),
            throwsA(_limitError('MB of memory')),
          );
          // What the script held is garbage once it is stopped; the engine
          // keeps working.
          expect(service.getHeaders()['Referer'], 'https://example.com');
        } finally {
          service.dispose();
        }
      }),
    );
  });

  group('LNReader source', () {
    test(
      'a loop is reported instead of being hidden behind an empty default',
      () => _quiet(() async {
        final stuck = _lnReaderSource('''
exports.default = {
  async popularNovels(page) { await null; while (true) {} },
};
''');

        await expectLater(
          _popularThroughWorkerPath(stuck),
          throwsA(_limitError('seconds')),
        );

        final healthy = _lnReaderSource('''
exports.default = {
  async popularNovels(page) {
    return [{ name: "ok", path: "/ok", cover: "" }];
  },
};
''');
        final next = await _popularThroughWorkerPath(healthy);
        expect(next.list.single.name, 'ok');
      }),
    );

    test(
      'a loop while loading the plugin is reported and the engine freed',
      () => _quiet(() async {
        final service = LNReaderExtensionService(
          _lnReaderSource('while (true) {}\nexports.default = {};'),
        );
        await expectLater(
          service.getPopular(1),
          throwsA(_limitError('loading the source')),
        );
        service.dispose();
      }),
    );
  });

  group('jsLimitExplanation', () {
    test('explains each QuickJS limit', () {
      expect(
        jsLimitExplanation('InternalError: interrupted\n    at <eval>'),
        contains('${jsRuntimeTimeout.inSeconds} seconds'),
      );
      expect(
        jsLimitExplanation('InternalError: out of memory'),
        contains('${jsRuntimeMemoryLimit ~/ (1024 * 1024)} MB'),
      );
      expect(
        jsLimitExplanation('InternalError: stack overflow'),
        contains('recursed'),
      );
    });

    test('leaves ordinary source errors alone', () {
      expect(jsLimitExplanation('TypeError: undefined'), isNull);
      expect(jsLimitExplanation('getPopular not implemented'), isNull);
      expect(
        jsExtensionErrorMessage(
          sourceName: 'S',
          whileDoing: 'x',
          reported: 'TypeError: undefined',
        ),
        contains('TypeError: undefined'),
      );
    });
  });
}
