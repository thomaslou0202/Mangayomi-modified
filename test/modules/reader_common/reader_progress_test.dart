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
import 'package:mangayomi/modules/reader_common/reader_session.dart';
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
        .saveNovelPosition(
          container
              .read(novelReaderControllerProvider(chapter: chapter).notifier)
              .novelPosition(95, 100),
        );
    await dbWriteQueue.whenIdle();

    final saved = (await database.chapters.get(chapter.id!))!;
    expect(saved.isRead, isTrue);
    expect(saved.lastPageRead, '0.95');
    expect((await database.chapters.get(copy.id!))!.isRead, isTrue);
  });

  test('a novel position is the fraction scrolled, read from 90%', () async {
    final (_, chapter, _) = await seed(ItemType.novel);
    final novel = container.read(
      novelReaderControllerProvider(chapter: chapter).notifier,
    );

    final half = novel.novelPosition(450, 1000);
    expect(half.encoded, '0.45');
    expect(half.isRead, isFalse);
    expect((half.done, half.total), (450, 1000));
    expect(novel.novelPosition(900, 1000).isRead, isTrue);

    // Before the chapter is laid out its length is still 0: nothing is read
    // and the session must not treat it as due for fetching ahead.
    final unknown = novel.novelPosition(0, 0);
    expect(unknown.encoded, '0.0');
    expect(unknown.isRead, isFalse);
    expect(unknown.total, 0);
  });

  test('scrolling past 90% saves the novel chapter as read once', () async {
    final (_, chapter, _) = await seed(ItemType.novel);
    final novel = container.read(
      novelReaderControllerProvider(chapter: chapter).notifier,
    );
    final session = ReaderSession(
      host: _NovelHost(novel),
      chapter: chapter,
      onError: (e, st, c) => fail('$c: $e'),
    );

    await session.updatePosition(novel.novelPosition(300, 1000));
    await dbWriteQueue.whenIdle();
    expect(
      (await database.chapters.get(chapter.id!))!.lastPageRead,
      isEmpty,
      reason: 'an ordinary scroll update does not write the chapter',
    );

    await session.updatePosition(novel.novelPosition(920, 1000));
    await dbWriteQueue.whenIdle();
    final saved = (await database.chapters.get(chapter.id!))!;
    expect(saved.isRead, isTrue);
    expect(saved.lastPageRead, '0.92');

    await session.updatePosition(novel.novelPosition(950, 1000), save: true);
    await dbWriteQueue.whenIdle();
    expect(
      (await database.chapters.get(chapter.id!))!.lastPageRead,
      '0.95',
      reason: 'leaving the reader still saves where it was left',
    );
  });

  test('a manga page is kept on the chapter, not in Settings', () async {
    final (_, chapter, _) = await seed(ItemType.manga);
    final pages = List.filled(10, '');

    final reader = container.read(
      readerControllerProvider(chapter: chapter).notifier,
    );
    reader.savePagePosition(reader.pagePosition(4, pages));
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

  test('a manga page position reaches read near the last page', () async {
    final (_, chapter, _) = await seed(ItemType.manga);
    final reader = container.read(
      readerControllerProvider(chapter: chapter).notifier,
    );
    final pages = List.filled(10, '');

    final middle = reader.pagePosition(4, pages);
    expect((middle.done, middle.total), (5, 10));
    expect(middle.encoded, '5');
    expect(middle.isRead, isFalse);

    final last = reader.pagePosition(9, pages);
    expect(last.isRead, isTrue);
    expect(last.encoded, '1', reason: 'a read chapter reopens at page 1');
  });

  test('saving a manga page keeps a read chapter read', () async {
    final (_, chapter, _) = await seed(ItemType.manga);
    final reader = container.read(
      readerControllerProvider(chapter: chapter).notifier,
    );
    final pages = List.filled(10, '');
    reader.savePagePosition(reader.pagePosition(9, pages));
    await dbWriteQueue.whenIdle();

    // Rereading must not move it back to unread, but keeps the page.
    reader.savePagePosition(reader.pagePosition(4, pages));
    await dbWriteQueue.whenIdle();

    final saved = (await database.chapters.get(chapter.id!))!;
    expect(saved.isRead, isTrue);
    expect(saved.lastPageRead, '5');

    final reopened = ProviderContainer();
    addTearDown(reopened.dispose);
    expect(
      reopened
          .read(readerControllerProvider(chapter: saved).notifier)
          .getPageIndex(),
      4,
      reason: 'a read chapter being reread resumes at its page',
    );
  });

  test('no page is saved while the page count is unknown', () async {
    final (_, chapter, _) = await seed(ItemType.manga);
    final reader = container.read(
      readerControllerProvider(chapter: chapter).notifier,
    );

    final before = (await database.chapters.get(chapter.id!))!.lastPageRead;
    final position = reader.pagePosition(3);
    expect(position.isRead, isFalse);
    reader.savePagePosition(position);
    await dbWriteQueue.whenIdle();

    final saved = (await database.chapters.get(chapter.id!))!;
    expect(saved.lastPageRead, before);
    expect(saved.isRead, isFalse);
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

    controller.savePagePosition(
      controller.pagePosition(0, List.filled(10, '')),
    );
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

    final novel = container.read(
      novelReaderControllerProvider(chapter: chapter).notifier,
    );
    novel.saveNovelPosition(novel.novelPosition(100, 100));
    await dbWriteQueue.whenIdle();

    expect((await database.chapters.get(chapter.id!))!.isRead, isFalse);
    expect((await database.chapters.get(copy.id!))!.isRead, isFalse);
  });
}

/// Hands the session's saves to the real controller; history and chapter
/// switching are not what these tests are about.
class _NovelHost extends ReaderSessionHost {
  _NovelHost(this.controller);

  final NovelReaderController controller;

  @override
  void commitProgress(Chapter chapter, ReaderPosition position) =>
      controller.saveNovelPosition(position);

  @override
  Future<void> writeHistory(
    Chapter chapter, {
    required int elapsedSeconds,
    bool timeOnly = false,
  }) => Future.value();

  @override
  bool hasNextChapter(Chapter from) => false;

  @override
  bool hasPreviousChapter(Chapter from) => false;

  @override
  Chapter nextChapter(Chapter from) => throw StateError('no next chapter');

  @override
  Chapter previousChapter(Chapter from) =>
      throw StateError('no previous chapter');

  @override
  void openChapter(Chapter target, {required bool fromEnd}) {}
}
