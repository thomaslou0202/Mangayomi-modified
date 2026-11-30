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
import 'package:mangayomi/modules/manga/reader/providers/reader_controller_provider.dart';
import 'package:mangayomi/modules/novel/novel_reader_controller_provider.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

void main() {
  late Directory directory;
  late Isar database;
  late ProviderContainer container;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  Future<(Manga, Chapter, Chapter)> seed(ItemType type) async {
    final manga = Manga(
      source: 'Source',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'en',
      link: '/title',
      name: 'Title',
      status: Status.ongoing,
      description: '',
      sourceId: 1,
      itemType: type,
    );
    await database.writeTxn(() => database.mangas.put(manga));
    final chapter = Chapter(mangaId: manga.id, name: 'Chapter 5', isRead: false)
      ..manga.value = manga;
    // The same chapter from another scanlator.
    final copy = Chapter(
      mangaId: manga.id,
      name: 'Chapter 5',
      scanlator: 'Other',
      isRead: false,
    )..manga.value = manga;
    await database.writeTxn(() async {
      await database.chapters.putAll([chapter, copy]);
      await chapter.manga.save();
      await copy.manga.save();
      manga.chapters.addAll([chapter, copy]);
      await manga.chapters.save();
    });
    return (manga, chapter, copy);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('reader-progress-');
    database = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        SettingsSchema,
        SourceSchema,
        TrackSchema,
      ],
      directory: directory.path,
      name: 'reader_progress',
    );
    app.isar = database;
    await database.writeTxn(
      () => database.settings.put(
        Settings()
          ..incognitoMode = false
          ..autoReadDuplicateChapters = true,
      ),
    );
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await dbWriteQueue.whenIdle();
    await database.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('finishing a novel chapter marks its duplicates read too', () async {
    final (_, chapter, copy) = await seed(ItemType.novel);

    container
        .read(novelReaderControllerProvider(chapter: chapter).notifier)
        .setChapterOffset(95, 100, true);
    await dbWriteQueue.whenIdle();

    final saved = (await database.chapters.get(chapter.id!))!;
    expect(saved.isRead, isTrue);
    expect(saved.lastPageRead, '0.95');
    expect((await database.chapters.get(copy.id!))!.isRead, isTrue);
  });

  test('a manga page is kept on the chapter, not in Settings', () async {
    final (_, chapter, _) = await seed(ItemType.manga);
    final pages = List.filled(10, '');

    container
        .read(readerControllerProvider(chapter: chapter).notifier)
        .setPageIndex(4, true, pages);
    await dbWriteQueue.whenIdle();

    final saved = (await database.chapters.get(chapter.id!))!;
    expect(saved.lastPageRead, '5');
    expect(saved.isRead, isFalse);
    expect(
      (await database.settings.get(227))!.chapterPageIndexList,
      isNull,
      reason: 'a page turn no longer rewrites the Settings row',
    );

    final reopened = ProviderContainer();
    addTearDown(reopened.dispose);
    expect(
      reopened
          .read(readerControllerProvider(chapter: saved).notifier)
          .getPageIndex(),
      4,
    );
  });

  test('a page saved by an older version is still found, then moved', () async {
    final (_, chapter, _) = await seed(ItemType.manga);
    await database.writeTxn(() async {
      final settings = (await database.settings.get(227))!
        ..chapterPageIndexList = [
          ChapterPageIndex()
            ..chapterId = chapter.id
            ..index = 6,
        ];
      await database.settings.put(settings);
    });
    final controller = container.read(
      readerControllerProvider(chapter: chapter).notifier,
    );
    expect(controller.getPageIndex(), 6);

    controller.setPageIndex(0, true, List.filled(10, ''));
    await dbWriteQueue.whenIdle();
    expect(
      (await database.settings.get(227))!.chapterPageIndexList,
      isEmpty,
      reason: 'a stale entry would reopen page 7 after going back to page 1',
    );
  });

  test('incognito saves nothing', () async {
    await database.writeTxn(() async {
      final settings = (await database.settings.get(227))!
        ..incognitoMode = true;
      await database.settings.put(settings);
    });
    final (_, chapter, copy) = await seed(ItemType.novel);

    container
        .read(novelReaderControllerProvider(chapter: chapter).notifier)
        .setChapterOffset(100, 100, true);
    await dbWriteQueue.whenIdle();

    expect((await database.chapters.get(chapter.id!))!.isRead, isFalse);
    expect((await database.chapters.get(copy.id!))!.isRead, isFalse);
  });
}
