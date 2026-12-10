import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/settings.dart';

/// Settings JSON is generated now (#21). Backups, restore and other synced
/// devices still read and write the format the hand-written toJson/fromJson
/// had, so these pin the parts a generator would otherwise do differently.
void main() {
  Map<String, dynamic> wire(Settings s) =>
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;

  test('enums are written and read as their index', () {
    final s = Settings()
      ..displayType = DisplayType.list
      ..novelTextAlign = NovelTextAlign.block
      ..audioChannels = AudioChannel.stereo;
    final json = wire(s);

    expect(json['displayType'], DisplayType.list.index);
    expect(json['novelTextAlign'], NovelTextAlign.block.index);
    expect(json['audioChannels'], AudioChannel.stereo.index);

    final restored = Settings.fromJson(json);
    expect(restored.displayType, DisplayType.list);
    expect(restored.novelTextAlign, NovelTextAlign.block);
    expect(restored.audioChannels, AudioChannel.stereo);
  });

  test('enums missing from old JSON fall back to their defaults', () {
    final restored = Settings.fromJson({'displayType': 0});

    expect(restored.animeDisplayType, DisplayType.compactGrid);
    expect(restored.mangaHomeDisplayType, DisplayType.comfortableGrid);
    expect(restored.scaleType, ScaleType.fitScreen);
    expect(restored.audioChannels, AudioChannel.autoSafe);
  });

  test(
    'keys missing from old JSON read as null unless they had a fallback',
    () {
      final restored = Settings.fromJson({'displayType': 0});

      expect(restored.cropBorders, isNull);
      expect(restored.novelFontSize, isNull);
      expect(restored.allowConcurrentDownloads, isTrue);
      expect(restored.appUiScale, 1.0);
      expect(restored.chapterSwipeEndAction, 1);
      expect(restored.chapterNumberDisplayMangaIds, isEmpty);
    },
  );

  test('nested settings are plain maps, not objects', () {
    final s = Settings()
      ..cookiesList = [MCookie(host: 'example.org', cookie: 'a=b')];
    final json = s.toJson();

    expect(json['cookiesList'], [
      {'host': 'example.org', 'cookie': 'a=b'},
    ]);
    expect(Settings.fromJson(json).cookiesList!.single.cookie, 'a=b');
  });

  test('null nested objects are left out, as before', () {
    final json = Settings().toJson();

    expect(json.containsKey('customColorFilter'), isFalse);
    expect(json.containsKey('playerSubtitleSettings'), isFalse);
    expect(json.containsKey('algorithmWeights'), isFalse);
    expect(json.containsKey('syncKeyStampsJson'), isFalse);
    expect(json.containsKey('sources'), isFalse);
  });

  test('a repo saved as a single URL still reads', () {
    final restored = Settings.fromJson({
      'displayType': 0,
      'mangaExtensionsRepo': 'https://example.org/index.json',
    });

    expect(
      restored.mangaExtensionsRepo!.single.jsonUrl,
      'https://example.org/index.json',
    );
  });

  test('plain local folder paths become named folders', () {
    final restored = Settings.fromJson({
      'displayType': 0,
      'localFolders': ['/books', 42],
    });

    expect(restored.localFolders, ['/books']);
    expect(restored.namedLocalFolders!.single.path, '/books');
  });

  test('whole numbers read into double settings', () {
    final restored = Settings.fromJson({
      'displayType': 0,
      'defaultPlayBackSpeed': 2,
      'flexColorSchemeBlendLevel': 10,
    });

    expect(restored.defaultPlayBackSpeed, 2.0);
    expect(restored.flexColorSchemeBlendLevel, 10.0);
  });
}
