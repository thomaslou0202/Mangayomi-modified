import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/image_cache_key.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:mangayomi/utils/log/report_swallowed.dart';

Future<File?> findCachedImageFile(String url, String? cacheFolderName) async {
  try {
    // Must match the name the network provider writes; hashing the raw URL
    // missed loopback-proxied pages and sent them down the slow re-encode
    // path.
    final hash = imageCacheFileName(url);
    final foldersToCheck = [?cacheFolderName, 'cacheimagemanga', 'cacheimage'];

    final dirs = <Directory>[];
    try {
      dirs.add(await getApplicationCacheDirectory());
    } catch (e, st) {
      reportSwallowed(e, st, context: 'SSIV: application cache directory');
    }
    try {
      dirs.add(await getTemporaryDirectory());
    } catch (e, st) {
      reportSwallowed(e, st, context: 'SSIV: temporary directory');
    }

    for (final baseDir in dirs) {
      for (final folder in foldersToCheck) {
        final file = File(p.join(baseDir.path, folder, hash));
        if (file.existsSync()) {
          return file;
        }
      }
    }
  } catch (e, st) {
    reportSwallowed(e, st, context: 'SSIV: clean temp files');
  }
  return null;
}

/// Attempts fast-path file resolution for [provider] (FileImage, duck-typed `.file`,
/// memory bytes, or already-cached network image).
/// Returns `(resolvedPath, networkUrl, cacheFolderName)`.
Future<(String?, String?, String?)> tryResolveFastPathProvider(
  ImageProvider<Object> provider,
) async {
  // 1. Fast path: FileImage
  if (provider is FileImage) {
    return (provider.file.path, null, null);
  }

  // Duck-typing for ExtendedFileImageProvider (or any provider exposing a File)
  try {
    final dynamic dynProvider = provider;
    if (dynProvider.file is File) {
      return ((dynProvider.file as File).path, null, null);
    }
  } catch (_) {
    // Duck typing: providers without a `file` getter throw
    // NoSuchMethodError, which only means this path does not apply.
  }

  // 2. Fast path: Memory-based providers (MemoryImage, ExtendedMemoryImageProvider, etc.)
  try {
    final dynamic dynProvider = provider;
    if (dynProvider.bytes is Uint8List) {
      final Uint8List bytes = dynProvider.bytes;
      final cacheKey = provider.hashCode.abs();
      final tempFile = await cacheImageBytesToTempFile(
        tempDir: await getTemporaryDirectory(),
        baseName: 'ssiv_cache_$cacheKey',
        extension: detectImageExtension(bytes),
        bytesProvider: () => bytes,
      );
      return (tempFile.path, null, null);
    }
  } catch (_) {
    // Duck typing: providers without a `bytes` getter throw
    // NoSuchMethodError, which only means this path does not apply.
  }

  // 3. Fast path: Network/Cached-based providers (CustomExtendedNetworkImageProvider)
  String? networkUrl;
  String? cacheFolderName;
  try {
    final dynamic dynProvider = provider;
    networkUrl = dynProvider.url;
    cacheFolderName = dynProvider.imageCacheFolderName;
  } catch (_) {
    // Duck typing: providers without these getters throw
    // NoSuchMethodError, which only means this path does not apply.
  }

  if (networkUrl != null) {
    final cachedFile = await findCachedImageFile(networkUrl, cacheFolderName);
    if (cachedFile != null) {
      return (cachedFile.path, networkUrl, cacheFolderName);
    }
  }

  return (null, networkUrl, cacheFolderName);
}

/// Encodes a decoded [ui.Image] to a temporary PNG file on disk.
Future<File> encodeLoadedUiImageToTempFile(
  ui.Image loadedImage,
  int cacheKey,
) async {
  return cacheImageBytesToTempFile(
    tempDir: await getTemporaryDirectory(),
    baseName: 'ssiv_cache_$cacheKey',
    extension: '.png',
    bytesProvider: () async {
      final byteData = await loadedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) {
        throw Exception('Failed to convert image to PNG bytes');
      }
      return byteData.buffer.asUint8List();
    },
  );
}
