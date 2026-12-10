import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/services/extension_store_service.dart';

/// LNReader plugin repositories are no longer supported. Adding one has to be
/// refused with a clear reason, and one added earlier must list nothing
/// instead of broken extensions.
void main() {
  Map<String, Object> plugin(String id) => {
    'id': id,
    'name': 'Plugin $id',
    'site': 'https://$id.example',
    'lang': 'English',
    'version': '1.0.0',
    'url': 'https://plugins.example/$id.js',
    'iconUrl': 'https://plugins.example/$id.png',
  };

  InterceptedClient clientServing(String body) => InterceptedClient.build(
    client: MockClient((request) async {
      if (request.url.path.endsWith('repo.json')) {
        return http.Response('not found', 404);
      }
      return http.Response(body, 200);
    }),
    interceptors: [],
  );

  test('an LNReader plugin index is recognised and lists nothing', () async {
    final result = await ExtensionStoreService.fetchStore(
      'https://plugins.example/plugins.min.json',
      clientServing(jsonEncode([plugin('a'), plugin('b')])),
    );

    expect(result, isNotNull);
    expect(result!.isLnreaderIndex, isTrue);
    expect(result.sources, isEmpty);
  });

  test('a Mangayomi source list is not mistaken for one', () async {
    final result = await ExtensionStoreService.fetchStore(
      'https://repo.example/index.json',
      clientServing(
        jsonEncode([
          {
            'id': 12,
            'name': 'Native',
            'lang': 'en',
            'baseUrl': 'https://native.example',
            'version': '0.0.1',
            'sourceCodeUrl': 'https://repo.example/native.js',
            'iconUrl': '',
            'itemType': 2,
            'sourceCodeLanguage': 1,
          },
          plugin('mixed-in'),
        ]),
      ),
    );

    expect(result, isNotNull);
    expect(result!.isLnreaderIndex, isFalse);
    expect(result.sources.map((s) => s.name), ['Native']);
  });

  test('entry detection needs the whole LNReader shape', () {
    expect(ExtensionStoreService.isLnreaderPluginEntry(plugin('a')), isTrue);
    expect(
      ExtensionStoreService.isLnreaderPluginEntry({...plugin('a'), 'id': 3}),
      isFalse,
    );
    expect(ExtensionStoreService.isLnreaderPluginIndex([]), isFalse);
    expect(ExtensionStoreService.isLnreaderPluginIndex({'a': 1}), isFalse);
  });
}
