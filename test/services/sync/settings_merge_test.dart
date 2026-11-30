import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/sync/settings_merge.dart';
import 'package:mangayomi/services/sync/sync_entity_applier.dart';

void main() {
  group('Settings JSON', () {
    test('every stored field round-trips through toJson/fromJson', () {
      // Left out of toJson() while null, which a default Settings() is.
      const omittedWhileNull = {
        'customColorFilter',
        'playerSubtitleSettings',
        'algorithmWeights',
      };
      final json = Settings().toJson();
      final missing = SettingsSchema.properties.keys.toSet()
        ..removeAll(json.keys)
        ..removeAll(omittedWhileNull)
        ..remove('syncKeyStampsJson');
      expect(
        missing,
        isEmpty,
        reason: 'fields outside toJson() never sync, back up or merge',
      );
      expect(Settings.fromJson(json).toJson(), json);
    });

    test('device-local keys name real fields', () {
      final fields = {...SettingsSchema.properties.keys, 'id'};
      expect(deviceLocalSettingsKeys.difference(fields), isEmpty);
    });
  });

  group('mergeSettings', () {
    test('a theme changed on one device survives another reading', () {
      // Phone changed the theme at 10; the PC only bumped its row at 20.
      final merge = mergeSettings(
        local: {'novelFontSize': 14, 'themeIsDark': true},
        localStampsJson: '{"themeIsDark":10}',
        localUpdatedAt: 10,
        remote: {'novelFontSize': 14, 'themeIsDark': false},
        remoteStamps: {},
        remoteUpdatedAt: 20,
        now: 30,
      )!;
      expect(merge.json['themeIsDark'], isTrue);
      expect(merge.remoteWon, isFalse);
      expect(merge.updatedAt, 30, reason: 'pushed again, past the server row');
    });

    test('a newer remote key wins and keeps its stamp', () {
      final merge = mergeSettings(
        local: {'novelFontSize': 14},
        localStampsJson: '{"novelFontSize":5}',
        localUpdatedAt: 5,
        remote: {'novelFontSize': 18},
        remoteStamps: {'novelFontSize': 9},
        remoteUpdatedAt: 9,
        now: 30,
      )!;
      expect(merge.json['novelFontSize'], 18);
      expect(merge.remoteWon, isTrue);
      expect(decodeSettingStamps(merge.stampsJson)['novelFontSize'], 9);
      expect(merge.updatedAt, 5, reason: "uploading what arrived is pointless");
    });

    test('a stamped key missing from the row was cleared there', () {
      final merge = mergeSettings(
        local: {
          'customColorFilter': {'a': 1},
        },
        localStampsJson: null,
        localUpdatedAt: 1,
        remote: {},
        remoteStamps: {'customColorFilter': 4},
        remoteUpdatedAt: 4,
        now: 30,
      )!;
      expect(merge.json.containsKey('customColorFilter'), isFalse);
    });

    test('device-local keys are never taken', () {
      final merge = mergeSettings(
        local: {'downloadLocation': 'D:/manga', 'novelFontSize': 14},
        localStampsJson: null,
        localUpdatedAt: 1,
        remote: {'downloadLocation': '/sdcard', 'novelFontSize': 20},
        remoteStamps: {'downloadLocation': 9, 'novelFontSize': 9},
        remoteUpdatedAt: 9,
        now: 30,
      )!;
      expect(merge.json['downloadLocation'], 'D:/manga');
      expect(merge.json['novelFontSize'], 20);
    });

    test(
      'a stampless row applies only when newer, and only the keys it holds',
      () {
        expect(
          mergeSettings(
            local: {'novelFontSize': 14},
            localStampsJson: null,
            localUpdatedAt: 50,
            remote: {'novelFontSize': 20},
            remoteStamps: null,
            remoteUpdatedAt: 40,
            now: 60,
          ),
          isNull,
        );
        final merge = mergeSettings(
          local: {'novelFontSize': 14, 'themeIsDark': true, 'novelGridSize': 3},
          localStampsJson: '{"themeIsDark":45}',
          localUpdatedAt: 45,
          // An older version leaves out fields it does not know.
          remote: {'novelFontSize': 20, 'themeIsDark': false},
          remoteStamps: null,
          remoteUpdatedAt: 50,
          now: 60,
        )!;
        expect(merge.json['novelFontSize'], 20);
        expect(merge.json['themeIsDark'], isFalse, reason: '50 is after 45');
        expect(merge.json['novelGridSize'], 3);
      },
    );

    test('an echo of this device\'s own row changes nothing', () {
      expect(
        mergeSettings(
          local: {'novelFontSize': 14},
          localStampsJson: '{"novelFontSize":7}',
          localUpdatedAt: 7,
          remote: {'novelFontSize': 14},
          remoteStamps: {'novelFontSize': 7},
          remoteUpdatedAt: 7,
          now: 30,
        ),
        isNull,
      );
    });

    test('random edits on several devices converge to the last write', () {
      for (var seed = 0; seed < 200; seed++) {
        _simulate(Random(seed));
      }
    });
  });

  group('with a database', () {
    late Directory directory;
    late Isar database;

    setUpAll(() async {
      await Isar.initializeIsarCore(download: true);
    });

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('settings-merge-');
      database = await Isar.open(
        [SettingsSchema, SourceSchema],
        directory: directory.path,
        name: 'settings_merge',
      );
      app.isar = database;
      await database.writeTxn(() => database.settings.put(Settings()));
    });

    tearDown(() async {
      await dbWriteQueue.whenIdle();
      await database.close(deleteFromDisk: true);
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    test('writes stamp only the synced keys they change', () async {
      await settingsRepository.update(
        (s) => s
          ..novelFontSize = 22
          ..downloadLocation = 'D:/manga',
      );
      final stamps = decodeSettingStamps(
        (await database.settings.get(227))!.syncKeyStampsJson,
      );
      expect(stamps.keys, ['novelFontSize']);

      final copy = (await database.settings.get(227))!
        ..syncKeyStampsJson = null
        ..novelTextAlign = NovelTextAlign.center;
      await settingsRepository.save(copy);
      final saved = decodeSettingStamps(
        (await database.settings.get(227))!.syncKeyStampsJson,
      );
      expect(saved.keys, containsAll(['novelFontSize', 'novelTextAlign']));
    });

    test('a pulled row merges key by key and keeps this device\'s', () async {
      await settingsRepository.update((s) => s.novelFontSize = 22);
      final local = (await database.settings.get(227))!;
      final remote = Settings()
        ..novelFontSize = 30
        ..novelReaderPadding = 40
        ..downloadLocation = '/sdcard'
        ..syncKeyStampsJson =
            '{"novelFontSize":1,"novelReaderPadding":${local.updatedAt! + 5}}'
        ..updatedAt = local.updatedAt! + 5;

      final changed = await const SyncEntityApplier().apply({
        'settings': {
          'updatedAt': remote.updatedAt,
          'data': settingsToWireData(remote),
        },
      });

      final saved = (await database.settings.get(227))!;
      expect(changed, isTrue);
      expect(saved.novelFontSize, 22, reason: 'changed here later');
      expect(saved.novelReaderPadding, 40);
      expect(saved.downloadLocation, isNot('/sdcard'));
    });
  });
}

const _synced = ['novelFontSize', 'novelReaderPadding', 'themeIsDark'];

class _Device {
  Map<String, dynamic> json = {
    for (final k in _synced) k: 0,
    'downloadLocation': 'local',
  };
  String? stamps;
  int updatedAt = 0;
  int since = 0;
}

/// Devices edit and sync in random order against a server that, like the real
/// one, keeps the newest whole row and returns it when at or past `since`.
void _simulate(Random random) {
  var clock = 1;
  final devices = List.generate(2 + random.nextInt(3), (_) => _Device());
  Map<String, dynamic>? serverData;
  var serverUpdatedAt = 0;
  final lastWrite = <String, (int, int)>{};

  void edit(_Device d) {
    final key = _synced[random.nextInt(_synced.length)];
    final value = random.nextInt(1000);
    // Setting the value a device already shows is no change.
    if (d.json[key] == value) return;
    final now = clock++;
    final before = Map<String, dynamic>.of(d.json);
    d.json[key] = value;
    d.stamps = stampChangedSettings(before, d.json, d.stamps, now);
    d.updatedAt = now;
    lastWrite[key] = (now, value);
  }

  void sync(_Device d) {
    final snapshot = clock++;
    final pushed = d.updatedAt >= d.since;
    if (pushed) {
      final data = Map<String, dynamic>.of(d.json)
        ..removeWhere((k, _) => deviceLocalSettingsKeys.contains(k));
      data[settingsStampsWireKey] = decodeSettingStamps(d.stamps);
      // Sent with the upload time, as the collector does.
      final sentAt = max(d.updatedAt, snapshot);
      if (sentAt > serverUpdatedAt) {
        serverData = data;
        serverUpdatedAt = sentAt;
      }
    }
    final serverTime = clock++;
    if (serverData != null && serverUpdatedAt >= d.since) {
      final data = Map<String, dynamic>.of(serverData!);
      final stamps = (data.remove(settingsStampsWireKey) as Map)
          .cast<String, int>();
      final merge = mergeSettings(
        local: d.json,
        localStampsJson: d.stamps,
        localUpdatedAt: d.updatedAt,
        remote: data,
        remoteStamps: stamps,
        remoteUpdatedAt: serverUpdatedAt,
        now: clock++,
      );
      if (merge != null) {
        d.json = merge.json;
        d.stamps = merge.stampsJson;
        d.updatedAt = merge.updatedAt;
      }
    }
    d.since = min(serverTime, pushed ? snapshot : d.since);
  }

  for (var step = 0; step < 60; step++) {
    final d = devices[random.nextInt(devices.length)];
    random.nextBool() ? edit(d) : sync(d);
  }
  // Quiet period. A sync uploads before it pulls, so a device that has not
  // pulled yet can replace the server's row with a staler one; the device
  // holding the newer keys notices on its next pull and uploads again, which
  // costs extra rounds but loses nothing.
  for (var round = 0; round < 2 * devices.length; round++) {
    for (final d in devices) {
      sync(d);
    }
  }
  for (final d in devices) {
    for (final entry in lastWrite.entries) {
      expect(d.json[entry.key], entry.value.$2, reason: 'key ${entry.key}');
    }
    expect(d.json['downloadLocation'], 'local');
  }
}
