import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/reader_common/utils/next_chapter_preload.dart';
import 'package:mangayomi/services/get_html_content.dart';

void main() {
  group('due at 70% of the chapter', () {
    test('a manga chapter of 20 pages: from page 14 on', () {
      expect(nextChapterPreloadDue(13, 20), isFalse);
      expect(nextChapterPreloadDue(14, 20), isTrue);
      expect(nextChapterPreloadDue(20, 20), isTrue);
    });

    test('a novel chapter: by how far it is scrolled', () {
      expect(nextChapterPreloadDue(690.0, 1000.0), isFalse);
      expect(nextChapterPreloadDue(700.0, 1000.0), isTrue);
    });

    test('never before the chapter has a length', () {
      expect(nextChapterPreloadDue(0, 0), isFalse);
      expect(nextChapterPreloadDue(5, 0), isFalse);
    });
  });

  group('the "only on Wi-Fi" setting', () {
    test('on mobile data it is not fetched ahead', () {
      expect(
        nextChapterPreloadAllowedOn([
          ConnectivityResult.mobile,
        ], wifiOnly: true),
        isFalse,
      );
      expect(nextChapterPreloadAllowedOn([], wifiOnly: true), isFalse);
    });

    test('on Wi-Fi or a cable it is', () {
      for (final c in [ConnectivityResult.wifi, ConnectivityResult.ethernet]) {
        expect(nextChapterPreloadAllowedOn([c], wifiOnly: true), isTrue);
      }
      expect(
        nextChapterPreloadAllowedOn([
          ConnectivityResult.mobile,
          ConnectivityResult.wifi,
        ], wifiOnly: true),
        isTrue,
      );
    });

    test('with the setting off, any connection will do', () {
      expect(
        nextChapterPreloadAllowedOn([
          ConnectivityResult.mobile,
        ], wifiOnly: false),
        isTrue,
      );
    });
  });

  group('a novel chapter fetched ahead', () {
    tearDown(clearPrefetchedHtmlContent);

    test('opens from what was fetched, for a new Chapter object', () async {
      rememberPrefetchedHtmlContent(42, ('<p>next</p>', null));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // The reader opens the chapter it navigated to as a fresh object.
      final opened = Chapter(id: 42, mangaId: 1, name: 'Chapter 2');
      final content = await container.read(
        getHtmlContentProvider(chapter: opened).future,
      );
      expect(content.$1, '<p>next</p>');
    });
  });
}
