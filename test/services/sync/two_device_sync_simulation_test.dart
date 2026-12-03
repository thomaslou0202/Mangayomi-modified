// Randomised two-device sync simulation (#17).
//
// The fixed-scenario sync tests each cover one interleaving; the bugs that
// reached users came from combinations nobody wrote down (an offline edit
// uploaded after the other device's checkpoint, a settings key changed on both
// sides, a deletion racing an edit). This drives two real Isar databases
// through random operation sequences against an in-memory sync server, syncing
// after every step with the app's own collector, sync loop and applier, then
// checks both devices agree with an oracle of the newest write per row/key.
//
// Every sequence uses a fixed seed. On failure the message names the seed and
// the operation log; rerun just that sequence with
//   SYNC_SIM_SEED=<seed> flutter test test/services/sync/two_device_sync_simulation_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/history_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/sync/sync_change_collector.dart';
import 'package:mangayomi/services/sync/sync_entity_applier.dart';
import 'package:mangayomi/services/sync/sync_loop.dart';

const _sequenceCount = 200;
const _stepsPerSequence = 24;
const _baseSeed = 170017;

// Small enough that a few added books already need several upload chunks and
// download pages, so chunking and paging run in almost every sequence.
const _maxRowsPerEntity = 2;
const _serverPageSize = 3;

// Synced (not device-local) settings keys the simulation edits.
const _settingKeys = ['incognitoMode', 'concurrentDownloads', 'cropBorders'];

/// Wall-clock time that strictly advances between simulated events.
///
/// The app stamps rows with DateTime.now(), and the sync checkpoint mixes the
/// server's clock with the device's snapshot time, so the simulation cannot
/// run on a private counter. Two events in the same millisecond would tie
/// newest-wins comparisons, which real users editing on two devices never hit,
/// so each event waits for the clock to move past the previous one.
class _Clock {
  int _last = 0;

  Future<int> tick() async {
    while (DateTime.now().millisecondsSinceEpoch <= _last) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return _last = DateTime.now().millisecondsSinceEpoch;
  }

  /// Records that something just stamped rows with the current time.
  void touched() => _last = max(_last, DateTime.now().millisecondsSinceEpoch);

  int _serverLast = 0;

  /// The server's receive time: unique and never behind the wall clock, which
  /// is all the checkpoint needs - a device's `since` is at most the wall time
  /// of its snapshot, so anything accepted later is still at or after it.
  /// Waiting like [tick] here made the run several times slower.
  int serverTick() =>
      _serverLast = max(_serverLast + 1, DateTime.now().millisecondsSinceEpoch);
}

const _pagedEntities = [
  'categories',
  'manga',
  'chapters',
  'tracks',
  'histories',
  'updates',
];

class _ServerRow {
  _ServerRow(this.data, this.serverTime);
  final Map<String, dynamic> data;
  final int serverTime;
}

/// An in-memory stand-in for the sync server's `/api/sync/v1`.
///
/// Models the contract the client relies on: newest `updatedAt` wins per
/// row, a pull returns what the server accepted at or after `since` (by its
/// own receive time, so an offline edit uploaded late still reaches devices
/// that synced in between), deletions are explicit tombstones that win over
/// later edits of the same row, and settings are one opaque blob kept
/// whole-row-newest-wins and returned when its `updatedAt` is at or after
/// `since`. Pages hand out parents before children (manga before chapters
/// before histories) so a page never references a row a later page carries.
class _FakeSyncServer {
  _FakeSyncServer(this.clock);

  final _Clock clock;
  final rows = {for (final e in _pagedEntities) e: <int, _ServerRow>{}};
  final tombstones = {for (final e in _pagedEntities) e: <int, int>{}};
  Map<String, dynamic>? settings;
  final _sessions = <String, _Session>{};
  var _nextSession = 0;

  Future<Map<String, dynamic>?> handle(Map<String, dynamic> body) async {
    // Round-trip through JSON like the real transport, so nothing relies on
    // sharing Dart objects between "device" and "server".
    body = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
    final receivedAt = clock.serverTick();
    _acceptUpload(body, receivedAt);

    var token = body['sessionToken'] as String?;
    if (token == null) {
      token = 's${_nextSession++}';
      _sessions[token] = _snapshot(body['since'] as int, clock.serverTick());
    }
    final session = _sessions[token]!;
    final page = session.nextPage();
    final response = <String, dynamic>{
      for (final e in _pagedEntities) e: <Map<String, dynamic>>[],
      'syncedAt': session.syncedAt,
      'hasMore': session.hasMore,
      'sessionToken': token,
      'cursors': {'all': '${session.offset}'},
    };
    for (final (entity, row) in page) {
      (response[entity] as List).add(row);
    }
    if (session.isFirstPage) {
      if (session.tombstones.isNotEmpty) {
        response['tombstones'] = session.tombstones;
      }
      if (session.settings != null) response['settings'] = session.settings;
      session.isFirstPage = false;
    }
    return jsonDecode(jsonEncode(response)) as Map<String, dynamic>;
  }

  void _acceptUpload(Map<String, dynamic> body, int receivedAt) {
    final deleted = body['deleted'] as Map<String, dynamic>?;
    if (deleted != null) {
      for (final MapEntry(key: entity, value: ids) in deleted.entries) {
        for (final id in (ids as List).cast<int>()) {
          rows[entity]!.remove(id);
          tombstones[entity]![id] = receivedAt;
        }
      }
    }
    for (final entity in _pagedEntities) {
      for (final row in (body[entity] as List? ?? const [])) {
        final wire = row as Map<String, dynamic>;
        final clientId = wire['clientId'] as int;
        if (tombstones[entity]!.containsKey(clientId)) continue;
        if (_parentDeleted(wire)) continue;
        final stored = rows[entity]![clientId];
        if (stored != null &&
            (stored.data['updatedAt'] as int) >= (wire['updatedAt'] as int)) {
          continue;
        }
        rows[entity]![clientId] = _ServerRow(wire, receivedAt);
      }
    }
    final incoming = body['settings'] as Map<String, dynamic>?;
    if (incoming != null &&
        (settings == null ||
            (incoming['updatedAt'] as int) > (settings!['updatedAt'] as int))) {
      settings = incoming;
    }
  }

  bool _parentDeleted(Map<String, dynamic> wire) {
    final manga = wire['mangaClientId'] as int?;
    final chapter = wire['chapterClientId'] as int?;
    return (manga != null && tombstones['manga']!.containsKey(manga)) ||
        (chapter != null && tombstones['chapters']!.containsKey(chapter));
  }

  _Session _snapshot(int since, int syncedAt) {
    final pulled = <(String, Map<String, dynamic>)>[
      for (final entity in _pagedEntities)
        for (final row in rows[entity]!.values)
          if (row.serverTime >= since) (entity, row.data),
    ];
    final deletedSince = <String, List<int>>{
      for (final entity in _pagedEntities)
        if (tombstones[entity]!.entries.any((t) => t.value >= since))
          entity: [
            for (final t in tombstones[entity]!.entries)
              if (t.value >= since) t.key,
          ],
    };
    final blob = settings;
    return _Session(
      pulled,
      deletedSince,
      blob != null && (blob['updatedAt'] as int) >= since ? blob : null,
      syncedAt,
    );
  }
}

class _Session {
  _Session(this.rows, this.tombstones, this.settings, this.syncedAt);
  final List<(String, Map<String, dynamic>)> rows;
  final Map<String, List<int>> tombstones;
  final Map<String, dynamic>? settings;
  final int syncedAt;
  var offset = 0;
  var isFirstPage = true;

  bool get hasMore => offset < rows.length;

  List<(String, Map<String, dynamic>)> nextPage() {
    final end = min(offset + _serverPageSize, rows.length);
    final page = rows.sublist(offset, end);
    offset = end;
    return page;
  }
}

/// The newest write the user made to each row and settings key, across both
/// devices. Deleting a book is permanent (the server keeps tombstones), so a
/// deleted book's later edits on the other device are expected to vanish.
class _Oracle {
  final favorite = <int, bool>{};
  final deletedManga = <int>{};
  final chaptersOf = <int, List<int>>{};
  final chapterProgress = <int, (String?, bool?)>{};
  final historyOf = <int, (String?, int?)>{}; // by chapter clientId
  final settings = <String, Object?>{};

  Set<int> get liveManga =>
      favorite.keys.where((id) => !deletedManga.contains(id)).toSet();
}

class _Device {
  _Device(this.name, this.db);

  final String name;
  final Isar db;
  int since = 0;
  bool online = true;

  /// Makes this device's database the one every repository reads and writes.
  Future<void> activate() async {
    await dbWriteQueue.whenIdle();
    app.isar = db;
  }

  Future<void> reset() async {
    await activate();
    await db.writeTxn(() async {
      await db.clear();
      await db.settings.put(Settings()..id = 227);
      // Deletions are only recorded into the outbox while sync is on.
      await db.syncPreferences.put(SyncPreference(syncId: 1, syncOn: true));
    });
    since = 0;
    online = true;
  }
}

/// A device's view of everything the oracle tracks, keyed by clientId.
class _State {
  final favorite = <int, bool>{};
  final chapterProgress = <int, (String?, bool?)>{};
  final historyOf = <int, (String?, int?)>{};
  final settings = <String, Object?>{};
  final mangaUpdatedAt = <int, int>{};
  final chapterUpdatedAt = <int, int>{};

  @override
  String toString() =>
      'favorite=$favorite\nchapters=$chapterProgress\n'
      'histories=$historyOf\nsettings=$settings';
}

class _Simulation {
  _Simulation(this.seed, this.a, this.b, this.clock)
    : rng = Random(seed),
      server = _FakeSyncServer(clock);

  final int seed;
  final _Device a, b;
  final _Clock clock;
  final Random rng;
  final _FakeSyncServer server;
  final oracle = _Oracle();
  final log = <String>[];
  var _nextClientId = 1;

  int _newClientId() => seed * 100000 + _nextClientId++;

  Future<void> run() async {
    await a.reset();
    await b.reset();
    // Both devices start out paired and caught up, like a real setup.
    await _sync(a);
    await _sync(b);

    for (var step = 0; step < _stepsPerSequence; step++) {
      final device = rng.nextBool() ? a : b;
      final other = identical(device, a) ? b : a;
      final roll = rng.nextInt(100);
      if (roll < 15) {
        await _addBook(device);
      } else if (roll < 45) {
        await _read(device);
      } else if (roll < 55) {
        await _toggleFavorite(device);
      } else if (roll < 60) {
        await _deleteBook(device);
      } else if (roll < 75) {
        await _changeSetting(device);
      } else if (roll < 90) {
        device.online = !device.online;
        log.add('${device.name} ${device.online ? 'online' : 'offline'}');
      } else {
        // The other device syncs on its own timer.
        if (other.online) await _sync(other);
        continue;
      }
      if (device.online) await _sync(device);
    }

    // Reconnect both. Settings a device won locally go back up on its next
    // sync, so a couple of rounds are what it takes to settle.
    a.online = b.online = true;
    log.add('both online');
    for (var round = 0; round < 3; round++) {
      await _sync(a);
      await _sync(b);
    }

    final stateA = await _readState(a);
    final stateB = await _readState(b);
    _expectMatchesOracle(stateA, a.name);
    _expectMatchesOracle(stateB, b.name);
  }

  // ---------------------------------------------------------------- ops

  Future<void> _addBook(_Device device) async {
    await device.activate();
    final mangaClientId = _newClientId();
    final chapterClientIds = [for (var i = 0; i < 3; i++) _newClientId()];
    final now = await clock.tick();
    await mangaRepository.writeTransaction(() {
      final manga =
          Manga(
              source: 'sim',
              author: null,
              artist: null,
              genre: const [],
              imageUrl: null,
              lang: 'zh',
              link: '/book/$mangaClientId',
              name: 'Book $mangaClientId',
              status: Status.ongoing,
              description: null,
              sourceId: 1,
            )
            ..clientId = mangaClientId
            ..favorite = true
            ..updatedAt = now;
      mangaRepository.putSync(manga);
      for (final (i, clientId) in chapterClientIds.indexed) {
        final chapter =
            Chapter(
                mangaId: manga.id,
                name: 'Chapter $i',
                url: '/book/$mangaClientId/$i',
              )
              ..clientId = clientId
              ..updatedAt = now
              ..manga.value = manga;
        chapterRepository.putSync(chapter);
        chapter.manga.saveSync();
      }
    });
    clock.touched();
    oracle.favorite[mangaClientId] = true;
    oracle.chaptersOf[mangaClientId] = chapterClientIds;
    for (final id in chapterClientIds) {
      oracle.chapterProgress[id] = ('', false);
    }
    log.add('${device.name} add book $mangaClientId');
  }

  Future<void> _read(_Device device) async {
    await device.activate();
    final chapters = app.isar.chapters.where().findAllSync();
    if (chapters.isEmpty) return;
    final chapter = chapters[rng.nextInt(chapters.length)];
    final page =
        (int.tryParse(chapter.lastPageRead ?? '') ?? 0) + 1 + rng.nextInt(5);
    final readAt = await clock.tick();
    chapter
      ..lastPageRead = '$page'
      ..isRead = page >= 10;
    await chapterRepository.save(chapter);

    final history =
        historyRepository.findByChapterId(chapter.id) ??
        (History(
          itemType: ItemType.manga,
          chapterId: chapter.id,
          mangaId: chapter.mangaId,
          date: null,
        )..clientId = _newClientId());
    history
      ..date = '$readAt'
      ..readingTimeSeconds = (history.readingTimeSeconds ?? 0) + 60
      ..chapter.value = chapter;
    await historyRepository.save(history);
    clock.touched();

    oracle.chapterProgress[chapter.clientId!] = ('$page', page >= 10);
    oracle.historyOf[chapter.clientId!] = (
      history.date,
      history.readingTimeSeconds,
    );
    log.add('${device.name} read chapter ${chapter.clientId} -> page $page');
  }

  Future<void> _toggleFavorite(_Device device) async {
    await device.activate();
    final books = app.isar.mangas.where().findAllSync();
    if (books.isEmpty) return;
    final manga = books[rng.nextInt(books.length)];
    await clock.tick();
    manga.favorite = !(manga.favorite ?? false);
    await mangaRepository.save(manga);
    clock.touched();
    oracle.favorite[manga.clientId!] = manga.favorite!;
    log.add('${device.name} favorite ${manga.clientId} = ${manga.favorite}');
  }

  Future<void> _deleteBook(_Device device) async {
    await device.activate();
    final books = app.isar.mangas.where().findAllSync();
    if (books.isEmpty) return;
    final manga = books[rng.nextInt(books.length)];
    await clock.tick();
    // The same wipe the app runs when a book is deleted with its chapters.
    await mangaRepository.writeTransaction(
      () => mangaRepository.wipeManga(manga),
    );
    clock.touched();
    oracle.deletedManga.add(manga.clientId!);
    log.add('${device.name} delete book ${manga.clientId}');
  }

  Future<void> _changeSetting(_Device device) async {
    await device.activate();
    final key = _settingKeys[rng.nextInt(_settingKeys.length)];
    final current = settingsRepository.current.toJson()[key];
    // A "change" to the value already held stamps nothing, so it is not a
    // write the oracle should count; always pick a different value.
    final Object value = switch (key) {
      'concurrentDownloads' => (((current as int?) ?? 0) + 1 + rng.nextInt(4)),
      _ => !((current as bool?) ?? false),
    };
    await clock.tick();
    await settingsRepository.update((s) {
      switch (key) {
        case 'incognitoMode':
          s.incognitoMode = value as bool;
        case 'concurrentDownloads':
          s.concurrentDownloads = value as int;
        case 'cropBorders':
          s.cropBorders = value as bool;
      }
    });
    await dbWriteQueue.whenIdle();
    clock.touched();
    oracle.settings[key] = value;
    log.add('${device.name} set $key = $value');
  }

  // --------------------------------------------------------------- sync

  Future<void> _sync(_Device device) async {
    await device.activate();
    final before = await _readState(device, rowsOnly: true);
    final changed = ChangedRows.collectSnapshot(device.since);
    final ok = await runSyncLoop(
      since: device.since,
      changed: changed,
      maxRowsPerEntity: _maxRowsPerEntity,
      post: server.handle,
      apply: (response) => const SyncEntityApplier().apply(response),
      canContinue: () => true,
      currentCheckpoint: () => device.since,
      saveCheckpoint: (since, _) => device.since = since,
    );
    await dbWriteQueue.whenIdle();
    clock.touched();
    log.add('${device.name} sync (since ${device.since})');
    expect(ok, isTrue, reason: _context('${device.name} sync failed'));

    // A sync may only ever replace a row with a newer version of it: an
    // older updatedAt afterwards is progress or an edit going backwards.
    final after = await _readState(device, rowsOnly: true);
    for (final MapEntry(:key, :value) in before.chapterUpdatedAt.entries) {
      final now = after.chapterUpdatedAt[key];
      if (now == null) continue;
      expect(
        now,
        greaterThanOrEqualTo(value),
        reason: _context('${device.name} chapter $key went back in time'),
      );
    }
    for (final MapEntry(:key, :value) in before.mangaUpdatedAt.entries) {
      final now = after.mangaUpdatedAt[key];
      if (now == null) continue;
      expect(
        now,
        greaterThanOrEqualTo(value),
        reason: _context('${device.name} book $key went back in time'),
      );
    }
  }

  // ------------------------------------------------------------- checks

  /// [rowsOnly] skips histories and settings, which the per-sync time-travel
  /// check does not look at; reading them twice per sync doubled the runtime.
  Future<_State> _readState(_Device device, {bool rowsOnly = false}) async {
    await device.activate();
    final state = _State();
    final mangaByLocalId = <int, Manga>{};
    for (final manga in app.isar.mangas.where().findAllSync()) {
      mangaByLocalId[manga.id!] = manga;
      state.favorite[manga.clientId!] = manga.favorite ?? false;
      state.mangaUpdatedAt[manga.clientId!] = manga.updatedAt ?? 0;
    }
    final chapterByLocalId = <int, Chapter>{};
    for (final chapter in app.isar.chapters.where().findAllSync()) {
      // A chapter whose book is gone is invisible in the app.
      if (!mangaByLocalId.containsKey(chapter.mangaId)) continue;
      chapterByLocalId[chapter.id!] = chapter;
      state.chapterProgress[chapter.clientId!] = (
        chapter.lastPageRead,
        chapter.isRead,
      );
      state.chapterUpdatedAt[chapter.clientId!] = chapter.updatedAt ?? 0;
    }
    if (rowsOnly) return state;
    for (final history in app.isar.historys.where().findAllSync()) {
      final chapter = chapterByLocalId[history.chapterId];
      if (chapter == null) continue;
      // Keyed by chapter: two devices that first read the same chapter apart
      // each made their own history row, and the applier folds them into one.
      state.historyOf[chapter.clientId!] = (
        history.date,
        history.readingTimeSeconds,
      );
    }
    final json = settingsRepository.current.toJson();
    for (final key in _settingKeys) {
      state.settings[key] = json[key];
    }
    return state;
  }

  void _expectMatchesOracle(_State state, String deviceName) {
    final live = oracle.liveManga;
    final reason = _context('$deviceName does not match the newest writes');
    expect(state.favorite.keys.toSet(), live, reason: reason);
    for (final id in live) {
      expect(state.favorite[id], oracle.favorite[id], reason: reason);
    }
    final liveChapters = {for (final id in live) ...oracle.chaptersOf[id]!};
    expect(state.chapterProgress.keys.toSet(), liveChapters, reason: reason);
    for (final id in liveChapters) {
      expect(
        state.chapterProgress[id],
        oracle.chapterProgress[id],
        reason: reason,
      );
    }
    final readChapters = oracle.historyOf.keys.toSet().intersection(
      liveChapters,
    );
    expect(state.historyOf.keys.toSet(), readChapters, reason: reason);
    for (final id in readChapters) {
      expect(state.historyOf[id], oracle.historyOf[id], reason: reason);
    }
    final defaults = Settings().toJson();
    for (final key in _settingKeys) {
      expect(
        state.settings[key],
        oracle.settings.containsKey(key) ? oracle.settings[key] : defaults[key],
        reason: '$reason (setting $key)',
      );
    }
  }

  String _context(String what) =>
      '$what\nseed $seed - rerun with SYNC_SIM_SEED=$seed\n'
      'operations:\n  ${log.join('\n  ')}';
}

void main() {
  late Directory directory;
  late _Device a, b;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    expect(
      _settingKeys.where(deviceLocalSettingsKeys.contains),
      isEmpty,
      reason: 'the simulation must edit settings that actually sync',
    );
    directory = await Directory.systemTemp.createTemp('two-device-sync-');
    Future<Isar> open(String name) => Isar.open(
      StorageProvider.databaseSchemas,
      directory: directory.path,
      name: name,
    );
    a = _Device('A', await open('device_a'));
    b = _Device('B', await open('device_b'));
  });

  tearDownAll(() async {
    await dbWriteQueue.whenIdle();
    await a.db.close(deleteFromDisk: true);
    await b.db.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test(
    'random two-device histories converge without losing or rewinding data',
    () async {
      final pinned = int.tryParse(Platform.environment['SYNC_SIM_SEED'] ?? '');
      final seeds = pinned != null
          ? [pinned]
          : [for (var i = 0; i < _sequenceCount; i++) _baseSeed + i];
      final clock = _Clock();
      for (final seed in seeds) {
        await _Simulation(seed, a, b, clock).run();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
