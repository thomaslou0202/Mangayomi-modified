import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui show Codec, ImmutableBuffer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/utils/image_cache_key.dart';
import 'package:mangayomi/utils/image_strips.dart';
import 'package:path/path.dart';
import 'package:mangayomi/utils/log/report_swallowed.dart';

// NOTE: encoded image bytes are intentionally NOT cached in memory here.
// The on-disk cache plus Flutter's decoded imageCache already cover repeat
// loads; an extra encoded-bytes layer only added ~50MB of resident memory.

/// Cache metadata for LRU eviction
class _CacheMetadata {
  final String path;
  final int size;
  final DateTime lastAccessed;

  _CacheMetadata({
    required this.path,
    required this.size,
    required this.lastAccessed,
  });
}

/// Global cache manager
class _CacheManager {
  static const _maxCacheSize = 500 * 1024 * 1024; // 500MB
  static final Map<String, DateTime> _lastEvictionCheck = {};
  static const _evictionThrottleInterval = Duration(minutes: 10);
  static bool _isEvicting = false;

  static Future<int> getCacheSize(Directory cacheDir) async {
    if (!await cacheDir.exists()) return 0;

    int totalSize = 0;
    try {
      await for (final entity in cacheDir.list(recursive: true)) {
        if (entity is File) {
          totalSize += await entity.length();
        }
      }
    } catch (e, st) {
      reportSwallowed(e, st, context: 'image cache: measure size');
    }
    return totalSize;
  }

  /// Triggers cache eviction asynchronously in the background without blocking the UI
  static void evictOldestIfNeededThrottled(Directory cacheDir) {
    final now = DateTime.now();
    final lastCheck = _lastEvictionCheck[cacheDir.path];
    if (lastCheck != null &&
        now.difference(lastCheck) < _evictionThrottleInterval) {
      return;
    }
    _lastEvictionCheck[cacheDir.path] = now;
    unawaited(evictOldestIfNeeded(cacheDir));
  }

  static Future<void> evictOldestIfNeeded(Directory cacheDir) async {
    if (_isEvicting) return;
    _isEvicting = true;
    try {
      final size = await getCacheSize(cacheDir);
      if (size <= _maxCacheSize) return;

      // Collect all cache files with metadata
      final List<_CacheMetadata> files = [];
      await for (final entity in cacheDir.list(recursive: true)) {
        if (entity is File) {
          try {
            final stat = await entity.stat();
            final lastTime = stat.accessed.isAfter(stat.modified)
                ? stat.accessed
                : stat.modified;
            files.add(
              _CacheMetadata(
                path: entity.path,
                size: stat.size,
                lastAccessed: lastTime,
              ),
            );
          } catch (e, st) {
            reportSwallowed(e, st, context: 'image cache: stat entry');
          }
        }
      }

      // Sort by last accessed/modified (oldest first)
      files.sort((a, b) => a.lastAccessed.compareTo(b.lastAccessed));

      // Delete until under limit
      int currentSize = size;
      for (final file in files) {
        if (currentSize <= _maxCacheSize) break;
        try {
          final f = File(file.path);
          if (await f.exists()) {
            await f.delete();
            currentSize -= file.size;
          }
        } catch (e) {
          if (kDebugMode) print('Failed to delete cache file: $e');
        }
      }
    } catch (e) {
      if (kDebugMode) print('Error during cache eviction: $e');
    } finally {
      _isEvicting = false;
    }
  }
}

/// The app's network image provider.
///
/// A plain [ImageProvider] keyed by itself. It used to extend
/// extended_image_library's private `src/` types, which only supplied the
/// type shell (network, disk cache and retries were already ours) and could
/// break on any package upgrade. What the mixin did that still matters is
/// kept here: [obtainKey] returns `this`, so [==]/[hashCode] decide whether
/// the framework's [imageCache] reuses a decoded image, and the default
/// [ImageProvider.resolveStreamForKey]/[ImageProvider.evict] use that same
/// global cache, as the mixin did with no custom cache name. The mixin's
/// unused extras (named image caches, raw-data retention, cancel tokens)
/// were never set by any caller and were dropped with it.
class CustomExtendedNetworkImageProvider
    extends ImageProvider<CustomExtendedNetworkImageProvider> {
  /// Deduplication map for in-flight image downloads to prevent multiple concurrent HTTP GET requests for the same URL
  static final Map<String, Future<Uint8List?>> _inFlightRequests = {};

  /// When each recently failed bounded image may be asked for again. A
  /// failed image is dropped from the image cache, so every rebuild of a
  /// tile showing it would otherwise start another round of attempts at a
  /// host that does not answer, the tile empty all the while.
  static final Map<String, DateTime> _failedUntil = {};
  static const Duration _failureMemo = Duration(minutes: 2);

  /// Decode Base64 or URL-encoded data URI (e.g. data:image/gif;base64,...)
  static Uint8List? tryDecodeDataUri(String url) {
    if (!url.startsWith('data:')) return null;
    try {
      final commaIndex = url.indexOf(',');
      if (commaIndex != -1) {
        final headerPart = url.substring(0, commaIndex);
        final dataPart = url.substring(commaIndex + 1);
        if (headerPart.contains(';base64')) {
          return base64Decode(dataPart.replaceAll(RegExp(r'\s+'), ''));
        } else {
          return Uint8List.fromList(utf8.encode(Uri.decodeComponent(dataPart)));
        }
      }
    } catch (e, st) {
      reportSwallowed(e, st, context: 'image provider: decode data URI');
    }
    return null;
  }

  /// Creates an object that fetches the image at the given URL.
  ///
  /// The arguments must not be null.
  CustomExtendedNetworkImageProvider(
    this.url, {
    this.scale = 1.0,
    this.headers,
    this.cache = true,
    this.retries = 3,
    this.timeLimit,
    this.timeRetry = const Duration(milliseconds: 100),
    this.cacheKey,
    this.printError = true,
    this.imageCacheFolderName,
    this.cacheMaxAge = const Duration(days: 30),
    this.showCloudFlareError = false,
  });

  /// How long one attempt may wait for the server's answer; unbounded when
  /// null.
  final Duration? timeLimit;

  /// The time to retry to request
  final int retries;

  /// The time duration to retry to request
  final Duration timeRetry;

  /// Whether cache image to local
  final bool cache;

  /// The URL from which the image will be fetched.
  final String url;

  /// The scale to place in the [ImageInfo] object of the image.
  final double scale;

  /// The HTTP headers that will be used with [HttpClient.get] to fetch image from network.
  final Map<String, String>? headers;

  /// Custom cache key
  final String? cacheKey;

  /// print error
  final bool printError;

  /// The max duration to cache image.
  /// After this time the cache is expired and the image is reloaded.
  final Duration? cacheMaxAge;

  final bool showCloudFlareError;

  final String? imageCacheFolderName;

  @override
  ImageStreamCompleter loadImage(
    CustomExtendedNetworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    // Ownership of this controller is handed off to [_loadAsync]; it is that
    // method's responsibility to close the controller's stream when the image
    // has been loaded or an error is thrown.
    final StreamController<ImageChunkEvent> chunkEvents =
        StreamController<ImageChunkEvent>();

    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      scale: key.scale,
      chunkEvents: chunkEvents.stream,
      debugLabel: key.url,
      informationCollector: () {
        return <DiagnosticsNode>[
          DiagnosticsProperty<ImageProvider>('Image provider', this),
          DiagnosticsProperty<CustomExtendedNetworkImageProvider>(
            'Image key',
            key,
          ),
        ];
      },
    );
  }

  @override
  Future<CustomExtendedNetworkImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<CustomExtendedNetworkImageProvider>(this);
  }

  @override
  Future<bool> evict({
    ImageCache? cache,
    ImageConfiguration configuration = ImageConfiguration.empty,
    bool includeLive = true,
  }) async {
    final String md5Key = imageCacheFileName(url, cacheKey: cacheKey);
    try {
      final Directory cacheImagesDirectory = await StorageProvider()
          .createCacheDirectory(imageCacheFolderName);
      final File cacheFile = File(join(cacheImagesDirectory.path, md5Key));
      if (await cacheFile.exists()) {
        await cacheFile.delete();
      }
    } catch (e, st) {
      reportSwallowed(e, st, context: 'image cache: delete entry');
    }
    // Flutter's own evict has no includeLive; this keeps the semantics the
    // extended_image_library mixin had (live images are dropped too unless
    // told otherwise). obtainKey is synchronous and returns `this`.
    cache ??= imageCache;
    final CustomExtendedNetworkImageProvider key = await obtainKey(
      configuration,
    );
    return cache.evict(key, includeLive: includeLive);
  }

  Future<ui.Codec> _loadAsync(
    CustomExtendedNetworkImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    assert(key == this);
    if (key.url.startsWith('data:')) {
      final dataUriBytes = tryDecodeDataUri(key.url);
      if (dataUriBytes != null) {
        try {
          return await _instantiateImageCodec(dataUriBytes, decode);
        } catch (e) {
          return Future<ui.Codec>.error(
            StateError('Failed to load data URI $url: $e'),
          );
        }
      }
    }

    final String md5Key = imageCacheFileName(key.url, cacheKey: cacheKey);
    final failedUntil = _failedUntil[md5Key];
    if (failedUntil != null) {
      if (DateTime.now().isBefore(failedUntil)) {
        return Future<ui.Codec>.error(
          StateError('Failed to load $url recently; not retried yet.'),
        );
      }
      _failedUntil.remove(md5Key);
    }
    ui.Codec? result;
    // Kept so the final error, if any, says why instead of just "failed" —
    // both attempts below were previously swallowing the real exception.
    Object? lastError;
    if (cache) {
      try {
        final Uint8List? data = await _loadCache(key, chunkEvents, md5Key);
        if (data != null) {
          result = await _instantiateImageCodec(data, decode);
        }
      } catch (e) {
        lastError = e;
        if (kDebugMode) {
          print(e);
        }
      }
    }

    // Without a cache file the cache path has already asked the network,
    // and a failed download comes back as null rather than an error: asking
    // again would only make a dead host take twice as long to give up. The
    // network is tried here when there is no cache, or when the cache path
    // itself failed (an unreadable file, a corrupt image).
    if (result == null && (!cache || lastError != null)) {
      try {
        final Uint8List? data = await _loadNetworkWithDeduplication(
          key,
          chunkEvents,
          md5Key,
        );
        if (data != null) {
          result = await _instantiateImageCodec(data, decode);
        }
      } catch (e) {
        lastError = e;
        if (kDebugMode) {
          print(e);
        }
      }
    }

    //Failed to load
    if (result == null) {
      if (timeLimit != null) {
        _failedUntil[md5Key] = DateTime.now().add(_failureMemo);
      }
      //result = await ui.instantiateImageCodec(kTransparentImage);
      return Future<ui.Codec>.error(
        StateError(
          'Failed to load $url.${lastError != null ? ' Cause: $lastError' : ''}',
        ),
      );
    }

    return result;
  }

  /// Helper to deduplicate in-flight network downloads for non-cached or fallback requests
  Future<Uint8List?> _loadNetworkWithDeduplication(
    CustomExtendedNetworkImageProvider key,
    StreamController<ImageChunkEvent>? chunkEvents,
    String md5Key,
  ) async {
    final existingRequest = _inFlightRequests[md5Key];
    if (existingRequest != null) {
      return await existingRequest;
    }

    final future = _loadNetwork(key, chunkEvents);
    _inFlightRequests[md5Key] = future;
    try {
      return await future;
    } finally {
      _inFlightRequests.remove(md5Key);
    }
  }

  /// Get the image from cache folder with in-flight deduplication.
  Future<Uint8List?> _loadCache(
    CustomExtendedNetworkImageProvider key,
    StreamController<ImageChunkEvent>? chunkEvents,
    String md5Key,
  ) async {
    final Directory cacheImagesDirectory = await StorageProvider()
        .createCacheDirectory(imageCacheFolderName);
    Uint8List? data;
    final File cacheFile = File(join(cacheImagesDirectory.path, md5Key));

    // exist, try to find cache image file
    if (await cacheFile.exists()) {
      if (key.cacheMaxAge != null) {
        final DateTime now = DateTime.now();
        final DateTime lastModified = await cacheFile.lastModified();
        if (now.difference(lastModified) > key.cacheMaxAge!) {
          try {
            await cacheFile.delete();
          } catch (e, st) {
            reportSwallowed(
              e,
              st,
              context: 'image cache: delete expired entry',
            );
          }
        } else {
          data = await cacheFile.readAsBytes();
          // Update last modified timestamp asynchronously for LRU tracking
          unawaited(cacheFile.setLastModified(now).catchError((_) {}));
        }
      } else {
        data = await cacheFile.readAsBytes();
        unawaited(cacheFile.setLastModified(DateTime.now()).catchError((_) {}));
      }
      if (data != null && data.isEmpty) {
        data = null;
        try {
          await cacheFile.delete();
        } catch (e, st) {
          reportSwallowed(e, st, context: 'image cache: delete corrupt entry');
        }
      }
    }

    // load from network with in-flight request coalescing
    if (data == null) {
      final existingRequest = _inFlightRequests[md5Key];
      if (existingRequest != null) {
        return await existingRequest;
      }

      final future = _loadNetwork(key, chunkEvents);
      _inFlightRequests[md5Key] = future;

      try {
        data = await future;
        if (data != null) {
          try {
            // cache image file
            await File(join(cacheImagesDirectory.path, md5Key))
                .writeAsBytes(data);
            // Evict old cache in background if needed (throttled)
            _CacheManager.evictOldestIfNeededThrottled(cacheImagesDirectory);
          } catch (e, st) {
            reportSwallowed(e, st, context: 'image cache: write entry');
          }
        }
      } finally {
        _inFlightRequests.remove(md5Key);
      }
    }

    return data;
  }

  /// Get the image from network.
  Future<Uint8List?> _loadNetwork(
    CustomExtendedNetworkImageProvider key,
    StreamController<ImageChunkEvent>? chunkEvents,
  ) async {
    if (key.url.startsWith('data:')) {
      return tryDecodeDataUri(key.url);
    }
    try {
      final Uri resolved = Uri.base.resolve(key.url);
      final StreamedResponse? response = await _tryGetResponse(resolved);

      if (response == null || response.statusCode != HttpStatus.ok) {
        return null;
      }

      final int total = response.contentLength ?? 0;
      final BytesBuilder bytesBuilder = BytesBuilder(copy: false);
      int received = 0;

      await for (final chunk in response.stream) {
        bytesBuilder.add(chunk);
        received += chunk.length;
        chunkEvents?.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: received,
            expectedTotalBytes: total > 0 ? total : null,
          ),
        );
      }

      final Uint8List bytes = bytesBuilder.takeBytes();
      if (bytes.isEmpty) {
        return await Future<Uint8List>.error(
          StateError('NetworkImage is an empty file: $resolved'),
        );
      }

      // Unscrambled before it reaches the disk cache, so the cache file, the
      // subsampling view and prefetch all see the readable page.
      final strips = imageStripCount(key.url);
      if (strips > 0) {
        return await Isolate.run(() => unscrambleImageStrips(bytes, strips));
      }
      return bytes;
    } catch (e) {
      if (kDebugMode) {
        print(e);
      }
    } finally {
      await chunkEvents?.close();
    }
    return null;
  }

  Future<StreamedResponse> _getResponse(Uri resolved) async {
    // Optimize headers for better caching and compression
    final optimizedHeaders = {
      ...?headers,
      'Accept-Encoding': 'gzip, deflate, br',
      'Accept': 'image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
      'Connection': 'keep-alive',
    };

    var request = Request('GET', resolved);
    request.headers.addAll(optimizedHeaders);
    StreamedResponse response = await MClient.init(
      showCloudFlareError: showCloudFlareError,
    ).send(request);

    if (response.statusCode != HttpStatus.ok) {
      final retryRequest = Request('GET', resolved);
      retryRequest.headers.addAll(optimizedHeaders);
      final res = await MClient.init(
        reqcopyWith: {'useDartHttpClient': true},
        showCloudFlareError: showCloudFlareError,
      ).send(retryRequest);
      return res;
    }

    return response;
  }

  // Http get with exponential backoff retry
  Future<StreamedResponse?> _tryGetResponse(Uri resolved) async {
    int attempt = 0;
    while (attempt < retries) {
      try {
        // Bounded when a limit is set: a host that never answers otherwise
        // holds the image in its loading state for as long as the system's
        // own connection timeout, once per attempt.
        final response = _getResponse(resolved);
        return await (timeLimit == null
            ? response
            : response.timeout(timeLimit!));
      } catch (e) {
        attempt++;
        if (attempt >= retries) {
          rethrow;
        }

        // Exponential backoff: 100ms, 200ms, 400ms, 800ms, etc.
        final backoffDelay = Duration(
          milliseconds: timeRetry.inMilliseconds * (1 << attempt),
        );

        if (kDebugMode) {
          print(
            'Retry attempt $attempt/$retries after ${backoffDelay.inMilliseconds}ms',
          );
        }

        await Future.delayed(backoffDelay);
      }
    }

    return null;
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) {
      return false;
    }
    return other is CustomExtendedNetworkImageProvider &&
        url == other.url &&
        scale == other.scale &&
        timeLimit == other.timeLimit &&
        timeRetry == other.timeRetry &&
        cache == other.cache &&
        cacheKey == other.cacheKey &&
        // By content: a source's headers can arrive after its covers were
        // first drawn, and a cover that failed without them must load again.
        mapEquals(headers, other.headers) &&
        retries == other.retries &&
        cacheMaxAge == other.cacheMaxAge;
  }

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    timeLimit,
    timeRetry,
    cache,
    cacheKey,
    headers == null
        ? null
        : Object.hashAllUnordered(
            headers!.entries.map((e) => Object.hash(e.key, e.value)),
          ),
    retries,
    cacheMaxAge,
  );

  @override
  String toString() => '$runtimeType("$url", scale: $scale)';

  /// Get network image data from cached
  Future<Uint8List?> getNetworkImageData({
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    if (url.startsWith('data:')) {
      return tryDecodeDataUri(url);
    }

    final String uId = imageCacheFileName(url, cacheKey: cacheKey);

    if (cache) {
      return await _loadCache(this, chunkEvents, uId);
    }

    return await _loadNetworkWithDeduplication(this, chunkEvents, uId);
  }

  /// Decodes [data] the way extended_image_library's mixin did, minus the
  /// raw-bytes retention that only applied with `cacheRawData`.
  static Future<ui.Codec> _instantiateImageCodec(
    Uint8List data,
    ImageDecoderCallback decode,
  ) async {
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      data,
    );
    return decode(buffer);
  }
}
