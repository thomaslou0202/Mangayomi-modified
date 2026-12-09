import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/interface.dart';
import 'package:mangayomi/eval/js_runtime.dart';
import 'package:mangayomi/eval/warm_service_cache.dart';
import 'package:mangayomi/models/source.dart';

// The extension worker keeps a few QuickJS-backed services warm between calls
// (WarmServiceCache). These run real QuickJS engines and pin the live count,
// since a warm engine that is never freed is exactly the leak the per-request
// dispose was added to stop.

Source _jsSource({int id = 9101, String version = '1', String? code}) =>
    Source()
      ..id = id
      ..name = 'WarmJs$id'
      ..lang = 'en'
      ..version = version
      ..baseUrl = 'https://example.com'
      ..sourceCodeLanguage = SourceCodeLanguage.javascript
      // The counter lives in the engine, so it only keeps counting if the
      // same engine (and the same evaluated source) answers every call.
      ..sourceCode =
          code ??
          '''
var calls = 0;
class DefaultExtension extends MProvider {
  getHeaders(url) { calls++; return { "calls": String(calls) }; }
}
''';

Source _lnReaderSource({int id = 9102}) => Source()
  ..id = id
  ..name = 'WarmLnReader$id'
  ..sourceCodeLanguage = SourceCodeLanguage.lnreader
  // Picked once per evaluation of the source, so the same value on two calls
  // means the same engine answered both.
  ..sourceCode = '''
exports.default = { headers: { "load": String(Math.random()) } };
''';

/// Makes one call through [cache] and returns what the source counted.
Future<String?> _call(WarmServiceCache cache, Source source) =>
    cache.run(source, '', (service) async => service.getHeaders()['calls']);

/// flutter_qjs prints a "reference leak" report from every dispose; keep it
/// out of the test output.
Future<T> _quiet<T>(Future<T> Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
);

void main() {
  late WarmServiceCache cache;

  setUp(() {
    expect(liveJsRuntimes, 0);
  });

  tearDown(() {
    cache.clear();
    expect(liveJsRuntimes, 0);
  });

  test('consecutive calls to the same JS source reuse one engine', () async {
    cache = WarmServiceCache();
    await _quiet(() async {
      final source = _jsSource();
      expect(await _call(cache, source), '1');
      expect(liveJsRuntimes, 1);
      // A fresh copy of the source, as each worker message deserializes one.
      expect(await _call(cache, _jsSource()), '2');
      expect(await _call(cache, _jsSource()), '3');
      expect(liveJsRuntimes, 1);
      expect(cache.length, 1);
    });
  });

  test(
    'consecutive calls to the same LNReader source reuse one engine',
    () async {
      cache = WarmServiceCache();
      await _quiet(() async {
        Future<String?> load() => cache.run(
          _lnReaderSource(),
          '',
          (service) async => service.getHeaders()['load'],
        );
        final first = await load();
        expect(first, isNotNull);
        expect(await load(), first);
        expect(liveJsRuntimes, 1);
      });
    },
  );

  test('the same service instance is handed out again', () async {
    cache = WarmServiceCache();
    await _quiet(() async {
      final seen = <ExtensionService>[];
      for (var i = 0; i < 3; i++) {
        await cache.run(_jsSource(), '', (service) async {
          seen.add(service);
          service.getHeaders();
        });
      }
      expect(identical(seen[0], seen[1]), isTrue);
      expect(identical(seen[1], seen[2]), isTrue);
    });
  });

  test('an idle engine is freed after the timeout', () async {
    cache = WarmServiceCache(idleTimeout: const Duration(milliseconds: 100));
    await _quiet(() async {
      await _call(cache, _jsSource());
      expect(liveJsRuntimes, 1);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(liveJsRuntimes, 0);
      expect(cache.length, 0);
      // The next call starts over with a new engine.
      expect(await _call(cache, _jsSource()), '1');
    });
  });

  test('a call restarts the idle clock', () async {
    cache = WarmServiceCache(idleTimeout: const Duration(milliseconds: 300));
    await _quiet(() async {
      await _call(cache, _jsSource());
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await _call(cache, _jsSource());
      }
      // 450 ms after the first call, but never 300 ms idle.
      expect(liveJsRuntimes, 1);
      expect(await _call(cache, _jsSource()), '5');
    });
  });

  test('keeps at most capacity engines, least recently used first', () async {
    cache = WarmServiceCache(capacity: 2);
    await _quiet(() async {
      await _call(cache, _jsSource(id: 1));
      await _call(cache, _jsSource(id: 2));
      await _call(cache, _jsSource(id: 1)); // 2 is now the oldest
      await _call(cache, _jsSource(id: 3));
      expect(liveJsRuntimes, 2);
      expect(cache.length, 2);
      // 1 stayed warm, 2 was evicted.
      expect(await _call(cache, _jsSource(id: 1)), '3');
      expect(await _call(cache, _jsSource(id: 2)), '1');
    });
  });

  test('a new version of a source replaces the old engine', () async {
    cache = WarmServiceCache();
    await _quiet(() async {
      await _call(cache, _jsSource(version: '1'));
      await _call(cache, _jsSource(version: '1'));
      expect(await _call(cache, _jsSource(version: '2')), '1');
      // The old version will never be asked for again, so it is not kept.
      expect(liveJsRuntimes, 1);
      expect(cache.length, 1);
    });
  });

  test('a changed fingerprint starts a fresh engine', () async {
    cache = WarmServiceCache();
    await _quiet(() async {
      Future<String?> call(String fingerprint) => cache.run(
        _jsSource(),
        '',
        fingerprint: fingerprint,
        (service) async => service.getHeaders()['calls'],
      );
      expect(await call('pref=a'), '1');
      expect(await call('pref=a'), '2');
      expect(await call('pref=b'), '1');
      expect(liveJsRuntimes, 1);
    });
  });

  test('a call that throws discards its engine', () async {
    cache = WarmServiceCache();
    await _quiet(() async {
      await _call(cache, _jsSource());
      await expectLater(
        cache.run(_jsSource(), '', (service) async {
          service.getHeaders();
          throw StateError('source failed');
        }),
        throwsStateError,
      );
      expect(liveJsRuntimes, 0);
      expect(cache.length, 0);
      expect(await _call(cache, _jsSource()), '1');
    });
  });

  test('overlapping calls for one source do not share an engine', () async {
    cache = WarmServiceCache();
    await _quiet(() async {
      final release = Completer<void>();
      ExtensionService? first;
      final pending = cache.run(_jsSource(), '', (service) async {
        first = service;
        service.getHeaders();
        await release.future;
      });
      await Future<void>.delayed(Duration.zero);
      await cache.run(_jsSource(), '', (service) async {
        expect(identical(service, first), isFalse);
        service.getHeaders();
      });
      release.complete();
      await pending;
      // Both went back; only one is kept.
      expect(liveJsRuntimes, 1);
      expect(cache.length, 1);
    });
  });

  test('services without a QuickJS engine are not kept', () async {
    var created = 0;
    var disposed = 0;
    cache = WarmServiceCache(
      create: (source, proxy) {
        created++;
        return _CountingService(() => disposed++);
      },
    );
    final mihon = Source()
      ..id = 9103
      ..sourceCodeLanguage = SourceCodeLanguage.mihon;
    expect(WarmServiceCache.isWarmable(mihon), isFalse);
    for (var i = 0; i < 2; i++) {
      await cache.run(mihon, '', (_) async {});
    }
    expect(created, 2);
    expect(disposed, 2);
    expect(cache.length, 0);
  });

  test('clear frees every warm engine', () async {
    cache = WarmServiceCache(capacity: 3);
    await _quiet(() async {
      await _call(cache, _jsSource(id: 1));
      await _call(cache, _jsSource(id: 2));
      await _call(cache, _lnReaderSource(id: 3));
      expect(liveJsRuntimes, 3);
      cache.clear();
      expect(liveJsRuntimes, 0);
    });
  });
}

/// Stands in for a service that owns no engine, counting dispose().
class _CountingService implements ExtensionService {
  _CountingService(this._onDispose);

  final void Function() _onDispose;

  @override
  void dispose() => _onDispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
