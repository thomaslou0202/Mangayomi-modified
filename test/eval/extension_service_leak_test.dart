import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/interface.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/eval/js_runtime.dart';
import 'package:mangayomi/eval/lnreader/service.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/utils/native_resources.dart';

// Extension services are made per request and hold a QuickJS engine in native
// memory. A missed dispose() raises nothing on the Dart side; it only shows up
// as RSS creeping up on a device. These tests pin the live count instead.

Source _jsSource() => Source()
  ..id = 9001
  ..name = 'LeakTestJs'
  ..lang = 'en'
  ..baseUrl = 'https://example.com'
  ..sourceCodeLanguage = SourceCodeLanguage.javascript
  ..sourceCode = '''
class DefaultExtension extends MProvider {
  getHeaders(url) { return { "Referer": url }; }
}
''';

Source _lnReaderSource() => Source()
  ..id = 9002
  ..name = 'LeakTestLnReader'
  ..sourceCodeLanguage = SourceCodeLanguage.lnreader
  ..sourceCode = '''
exports.default = { headers: { "Referer": "https://example.com" } };
''';

/// getHeaders is synchronous and forces the runtime to be created and the
/// source evaluated, which is all a leak needs.
void _use(ExtensionService service) {
  expect(service.getHeaders()['Referer'], 'https://example.com');
}

/// flutter_qjs prints a "reference leak" report from every dispose (handles
/// its own channel setup keeps; the engine is still freed). Over a thousand
/// rounds that buries the CI log, so keep it out of the output here.
T _quiet<T>(T Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
);

void main() {
  const rounds = 1000;

  setUp(() {
    // Every test starts from nothing, or a leak in one would be blamed on the
    // next.
    expect(liveJsRuntimes, 0);
  });

  test('$rounds JS services created and disposed leave no live runtime', () {
    _quiet(() {
      for (var i = 0; i < rounds; i++) {
        final service = JsExtensionService(_jsSource());
        _use(service);
        expect(liveJsRuntimes, 1);
        service.dispose();
      }
    });
    expect(liveJsRuntimes, 0);
    expect(NativeResources.liveHere, 0);
  });

  test(
    '$rounds LNReader services created and disposed leave no live runtime',
    () {
      _quiet(() {
        for (var i = 0; i < rounds; i++) {
          final service = LNReaderExtensionService(_lnReaderSource());
          _use(service);
          expect(liveJsRuntimes, 1);
          service.dispose();
        }
      });
      expect(liveJsRuntimes, 0);
      expect(NativeResources.liveHere, 0);
    },
  );

  test(
    'a skipped dispose is caught by the count',
    () => _quiet(() {
      // The other tests are only worth anything if a leak actually moves the
      // number, so leak on purpose and check that it does.
      final leaked = <ExtensionService>[];
      for (var i = 0; i < 10; i++) {
        final js = JsExtensionService(_jsSource());
        final ln = LNReaderExtensionService(_lnReaderSource());
        _use(js);
        _use(ln);
        js.dispose();
        if (i.isEven) {
          leaked.add(ln);
        } else {
          ln.dispose();
        }
      }
      expect(liveJsRuntimes, 5);

      for (final service in leaked) {
        service.dispose();
      }
      expect(liveJsRuntimes, 0);
    }),
  );

  test(
    'disposing twice, or a service never used, does not skew the count',
    () => _quiet(() {
      final unused = JsExtensionService(_jsSource());
      unused.dispose();
      expect(liveJsRuntimes, 0);

      final runtime = getJavascriptRuntime();
      expect(liveJsRuntimes, 1);
      disposeJsRuntime(runtime);
      // The engine is already closed; a second free must not go below zero
      // and hide a leak somewhere else.
      try {
        disposeJsRuntime(runtime);
      } catch (_) {}
      expect(liveJsRuntimes, 0);

      final service = LNReaderExtensionService(_lnReaderSource());
      _use(service);
      service.dispose();
      service.dispose();
      expect(liveJsRuntimes, 0);
    }),
  );

  test('worker reports are summed and forgotten with the worker', () {
    final workerA = Object();
    final workerB = Object();
    addTearDown(() {
      NativeResources.forgetRemote(workerA);
      NativeResources.forgetRemote(workerB);
    });

    NativeResources.reportRemote(workerA, 2);
    NativeResources.reportRemote(workerB, 1);
    expect(NativeResources.liveRemote, 3);
    expect(NativeResources.liveTotal, NativeResources.liveHere + 3);

    // A later report replaces the earlier one rather than adding to it.
    NativeResources.reportRemote(workerA, 0);
    expect(NativeResources.liveRemote, 1);

    NativeResources.forgetRemote(workerB);
    expect(NativeResources.liveRemote, 0);
  });
}
