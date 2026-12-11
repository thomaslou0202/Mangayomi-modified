// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/subsampling_image_resolver.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:mangayomi/utils/image_cache_key.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FixturePaths extends PathProviderPlatform {
  _FixturePaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationCachePath() async => p.join(path, 'cache');
  @override
  Future<String?> getTemporaryPath() async => p.join(path, 'tmp');
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The provider sees the trimmed URL (getImageProvider trims it), while the
  // page model and the subsampling view may hold it with stray whitespace;
  // the loopback proxy's port changes on every launch.
  const loopbackWritten = 'http://127.0.0.1:41234/image/abc123?w=800';
  const loopbackLater = '  http://localhost:50999/image/abc123?w=800 \n';
  const plainWritten = 'https://example.com/pages/1.jpg';
  const plainLater = '\thttps://example.com/pages/1.jpg  ';

  group('imageCacheFileName', () {
    test('ignores the loopback port and host spelling', () {
      expect(
        imageCacheFileName(loopbackLater),
        imageCacheFileName(loopbackWritten),
      );
      expect(
        imageCacheFileName(loopbackWritten),
        keyToMd5('http://127.0.0.1/image/abc123?w=800'),
      );
    });

    test('ignores surrounding whitespace', () {
      expect(imageCacheFileName(plainLater), imageCacheFileName(plainWritten));
      // Ordinary URLs keep the name they always had, so existing cache
      // files stay valid.
      expect(imageCacheFileName(plainWritten), keyToMd5(plainWritten));
    });

    test('an explicit cache key wins', () {
      expect(imageCacheFileName(plainWritten, cacheKey: 'k'), 'k');
    });

    test('non-image loopback paths are not rewritten', () {
      const api = 'http://127.0.0.1:8080/api/x';
      expect(normalizeImageCacheUrl(api), api);
    });
  });

  group('the provider and both lookups agree on the cache file', () {
    late Directory root;
    late PathProviderPlatform previousPaths;
    final bytes = Uint8List.fromList([1, 2, 3, 4]);

    setUp(() async {
      root = await Directory.systemTemp.createTemp('image-cache-key-');
      previousPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FixturePaths(root.path);
    });

    tearDown(() async {
      PathProviderPlatform.instance = previousPaths;
      await root.delete(recursive: true);
    });

    Future<File> writeCached(String url) async {
      final file = File(
        p.join(root.path, 'cache', 'cacheimagemanga', imageCacheFileName(url)),
      );
      await file.create(recursive: true);
      await file.writeAsBytes(bytes);
      return file;
    }

    for (final (label, written, later) in [
      ('loopback URL', loopbackWritten, loopbackLater),
      ('URL with surrounding whitespace', plainWritten, plainLater),
    ]) {
      test(label, () async {
        final file = await writeCached(written);

        // Provider: served from the disk cache without touching the
        // network, which only happens when it looks under the same name.
        final provider = CustomExtendedNetworkImageProvider(
          later.trim(),
          imageCacheFolderName: 'cacheimagemanga',
        );
        expect(await provider.getNetworkImageData(), bytes);

        // Reader lookup (others.dart _getCachedImageFile).
        final page = UChapDataPreload(
          null,
          null,
          PageUrl(later),
          false,
          null,
          0,
          null,
          0,
        );
        expect(await page.getLocalFilePath, file.path);

        // Subsampling view lookup.
        expect((await findCachedImageFile(later, null))?.path, file.path);
      });
    }

    test('evict deletes the file the provider wrote', () async {
      final file = await writeCached(loopbackWritten);
      final provider = CustomExtendedNetworkImageProvider(
        loopbackLater.trim(),
        imageCacheFolderName: 'cacheimagemanga',
      );
      await provider.evict();
      expect(file.existsSync(), isFalse);
    });
  });

  group('image cache identity', () {
    test('obtainKey is synchronous and returns the provider itself', () {
      final provider = CustomExtendedNetworkImageProvider('https://a/1.jpg');
      final key = provider.obtainKey(ImageConfiguration.empty);
      expect(key, isA<SynchronousFuture<CustomExtendedNetworkImageProvider>>());
      CustomExtendedNetworkImageProvider? resolved;
      key.then((value) => resolved = value);
      expect(resolved, same(provider));
    });

    test('equal by content, headers compared as maps', () {
      final a = CustomExtendedNetworkImageProvider(
        'https://a/1.jpg',
        headers: {'Referer': 'r', 'X': 'y'},
      );
      final b = CustomExtendedNetworkImageProvider(
        'https://a/1.jpg',
        headers: {'X': 'y', 'Referer': 'r'},
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(
        a,
        isNot(
          CustomExtendedNetworkImageProvider(
            'https://a/1.jpg',
            headers: {'Referer': 'other'},
          ),
        ),
      );
      expect(
        a,
        isNot(
          CustomExtendedNetworkImageProvider(
            'https://a/1.jpg',
            headers: {'Referer': 'r', 'X': 'y'},
            scale: 2,
          ),
        ),
      );
    });

    test('resolving twice reuses one image cache entry', () {
      final cache = PaintingBinding.instance.imageCache;
      cache.clear();
      final provider = CustomExtendedNetworkImageProvider(
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGP8//8/AymAiSTVDKMaiANMRKqDg1ENxACSQwkAVW0DHeN02ZEAAAAASUVORK5CYII=',
      );
      final first = provider.resolve(ImageConfiguration.empty);
      final second = CustomExtendedNetworkImageProvider(
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGP8//8/AymAiSTVDKMaiANMRKqDg1ENxACSQwkAVW0DHeN02ZEAAAAASUVORK5CYII=',
      ).resolve(ImageConfiguration.empty);
      expect(second.completer, same(first.completer));
      expect(cache.containsKey(provider), isTrue);
    });
  });
}
