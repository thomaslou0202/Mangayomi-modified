import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `useDartHttpClient: true` sends a request through Dart's IOClient, which
/// ignores DoH, custom DNS and the proxy/timeout options. App code used it by
/// habit; since rhttp verifies certificates (#63) only the callers below
/// still have a reason to (#65). A new one should be a deliberate choice.
void main() {
  const allowed = {
    // Video hosts and image CDNs that may only accept Dart's TLS
    // fingerprint; untested on rhttp.
    'lib/services/anime_extractors/',
    // Retries an image rhttp failed to fetch with the other TLS stack.
    'lib/services/http/custom_extended_image_provider.dart',
    // A user-hosted server may use a private CA that only the system trust
    // store (which IOClient reads, rhttp's bundled roots do not) accepts.
    'lib/services/sync_server.dart',
    'lib/modules/more/settings/sync/providers/sync_connection_status_provider.dart',
    // The local torrent server on localhost.
    'lib/services/torrent_server.dart',
    // Where the option is read.
    'lib/services/http/m_client.dart',
  };

  test('only the listed callers force the Dart HTTP client', () {
    final offenders = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => f.path.replaceAll(r'\', '/'))
        .where((path) => !path.contains('lib/services/http/rhttp/'))
        .where((path) => !allowed.any(path.contains))
        .where(
          (path) => File(path).readAsStringSync().contains('useDartHttpClient'),
        )
        .toList();
    expect(offenders, isEmpty);
  });
}
