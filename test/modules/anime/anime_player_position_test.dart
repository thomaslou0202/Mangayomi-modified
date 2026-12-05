import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/modules/anime/providers/anime_player_controller_provider.dart';
import 'package:mangayomi/modules/anime/utils/anime_player_session.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

void main() {
  late Directory databaseDirectory;
  late Isar database;
  late ProviderContainer container;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    databaseDirectory = await Directory.systemTemp.createTemp(
      'mangayomi-anime-position-',
    );
    database = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        SettingsSchema,
        SourceSchema,
        TrackSchema,
      ],
      directory: databaseDirectory.path,
      name: 'anime_position_test',
    );
    app.isar = database;
    await database.writeTxn(() => database.settings.put(Settings()));
    container = ProviderContainer();
  });

  tearDown(() async {
    await dbWriteQueue.whenIdle();
    container.dispose();
    await database.close(deleteFromDisk: true);
    if (await databaseDirectory.exists()) {
      await databaseDirectory.delete(recursive: true);
    }
  });

  test('saving playback progress persists the total duration', () async {
    final episode = Chapter(mangaId: 1, name: 'Episode 1', isRead: false);
    await database.writeTxn(() => database.chapters.put(episode));

    final controller = container.read(
      animeStreamControllerProvider(episode: episode).notifier,
    );
    controller.savePlaybackPosition(
      controller.playbackPosition(
        const Duration(seconds: 49),
        const Duration(minutes: 24),
      ),
    );
    // The episode is saved by a background transaction.
    await dbWriteQueue.whenIdle();

    final saved = await database.chapters.get(episode.id!);
    expect(saved?.lastPageRead, '49000');
    expect(saved?.duration, '1440000');
  });

  Future<Chapter> putEpisode({
    bool isRead = false,
    String? lastPageRead,
  }) async {
    final manga = Manga(
      source: 'Source',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'en',
      link: '/anime',
      name: 'Anime',
      status: Status.ongoing,
      description: '',
      sourceId: 1,
    );
    await database.writeTxn(() => database.mangas.put(manga));
    final episode = Chapter(
      mangaId: manga.id,
      name: 'Episode 1',
      isRead: isRead,
      lastPageRead: lastPageRead,
    )..manga.value = manga;
    await database.writeTxn(() async {
      await database.chapters.put(episode);
      await episode.manga.save();
    });
    return episode;
  }

  /// The player's session for [episode], on a clock the test moves.
  (ReaderSession, AnimeStreamController, void Function(Duration)) openSession(
    Chapter episode,
  ) {
    var now = DateTime(2026);
    final controller = container.read(
      animeStreamControllerProvider(episode: episode).notifier,
    );
    final session = ReaderSession(
      host: AnimePlayerSessionHost(controller, openEpisode: (_) {}),
      chapter: controller.episode,
      clock: () => now,
    );
    return (session, controller, (d) => now = now.add(d));
  }

  test('completion marks the episode seen and updates history', () async {
    final episode = await putEpisode();
    final (session, controller, advance) = openSession(episode);
    session.resume();
    advance(const Duration(seconds: 42));
    session.pause();

    await session.updatePosition(
      controller.completedPosition(const Duration(minutes: 24)),
      save: true,
    );
    await session.flushHistory();
    await dbWriteQueue.whenIdle();

    final saved = await database.chapters.get(episode.id!);
    final history = await database.historys.where().findFirst();
    expect(saved?.isRead, isTrue);
    expect(saved?.lastPageRead, '1440000');
    expect(saved?.duration, '1440000');
    expect(history?.mangaId, episode.mangaId);
    expect(history?.chapterId, episode.id);
    expect(history?.readingTimeSeconds, 42);
  });

  test('passing the seen percentage saves once while playing', () async {
    final episode = await putEpisode();
    final (session, controller, _) = openSession(episode);
    const total = Duration(minutes: 20);

    // 50%: under the default 85%, kept only in memory.
    await session.updatePosition(
      controller.playbackPosition(const Duration(minutes: 10), total),
    );
    await dbWriteQueue.whenIdle();
    expect((await database.chapters.get(episode.id!))?.isRead, isFalse);
    expect((await database.chapters.get(episode.id!))?.lastPageRead, isNull);

    // 90%: watched, saved straight away rather than on leaving.
    await session.updatePosition(
      controller.playbackPosition(const Duration(minutes: 18), total),
    );
    await dbWriteQueue.whenIdle();
    final saved = await database.chapters.get(episode.id!);
    expect(saved?.isRead, isTrue);
    expect(saved?.lastPageRead, '1080000');
    expect(saved?.duration, '1200000');
  });

  test('closing saves the last position and the watch time', () async {
    final episode = await putEpisode();
    final (session, controller, advance) = openSession(episode);
    session.resume();
    await session.updatePosition(
      controller.playbackPosition(
        const Duration(minutes: 3),
        const Duration(minutes: 24),
      ),
    );
    advance(const Duration(seconds: 180));

    await session.close();
    await dbWriteQueue.whenIdle();

    final saved = await database.chapters.get(episode.id!);
    final history = await database.historys.where().findFirst();
    expect(saved?.isRead, isFalse);
    expect(saved?.lastPageRead, '180000');
    expect(history?.chapterId, episode.id);
    expect(history?.readingTimeSeconds, 180);
  });

  test('rewatching a seen episode keeps it seen', () async {
    final episode = await putEpisode(isRead: true, lastPageRead: '1440000');
    final (session, controller, _) = openSession(episode);
    await session.updatePosition(
      controller.playbackPosition(
        const Duration(minutes: 1),
        const Duration(minutes: 24),
      ),
    );

    await session.close();
    await dbWriteQueue.whenIdle();

    final saved = await database.chapters.get(episode.id!);
    expect(saved?.isRead, isTrue);
    expect(saved?.lastPageRead, '1440000');
  });

  test('the player never fetches the next episode ahead', () async {
    final episode = await putEpisode();
    final controller = container.read(
      animeStreamControllerProvider(episode: episode).notifier,
    );
    final host = AnimePlayerSessionHost(controller, openEpisode: (_) {});
    expect(await host.preloadAllowed(), isFalse);
  });
}
