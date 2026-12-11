import 'dart:convert';

import 'package:crypto/crypto.dart';

/// md5 hex digest of [key]. The one implementation every on-disk cache name
/// goes through; there used to be three identical copies (the image
/// provider borrowed one from extended_image_library's private `src/`, the
/// reader utils and the subsampling resolver each had their own).
String keyToMd5(String key) => md5.convert(utf8.encode(key)).toString();

/// Normalizes loopback proxy URLs (`http://127.0.0.1:<port>/image/<token>`)
/// by stripping the dynamic port so deterministic proxy tokens hit the same
/// disk cache entry across app restarts. Other URLs are returned unchanged.
String normalizeImageCacheUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl);
  if (uri != null &&
      (uri.host == '127.0.0.1' ||
          uri.host == 'localhost' ||
          uri.host == '::1') &&
      uri.path.startsWith('/image/')) {
    return 'http://127.0.0.1${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
  }
  return rawUrl;
}

/// File name of a network image in the image disk cache.
///
/// Shared by the network image provider (which writes the file) and the
/// readers that look for it afterwards (`getLocalFilePath`, the subsampling
/// view). They used to hash the URL differently: the provider normalized
/// loopback URLs while the lookups hashed the raw URL, and the reader
/// trimmed the URL before handing it to the provider but not before its own
/// lookup. A page served through the loopback proxy, or a URL with stray
/// whitespace, was then cached under a name nobody looked for, and the
/// subsampling view fell back to re-encoding the decoded image.
String imageCacheFileName(String url, {String? cacheKey}) =>
    cacheKey ?? keyToMd5(normalizeImageCacheUrl(url.trim()));
