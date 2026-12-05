import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/mangayomi_restore_service.dart';
import 'package:mangayomi/repositories/changed_part_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/restore_repository.dart';

// Restores used to run inside one writeTxnSync on the UI isolate. They now
// run in an async transaction, where Isar throws on any sync call - these
// tests run the restore paths for real so a stray *Sync call fails here.

final _refProvider = Provider<Ref>((ref) => ref);

Manga _manga(String link, {int? id}) => Manga(
  id: id,
  source: 'Src',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: link,
  name: 'Title $link',
  status: Status.unknown,
  description: '',
  sourceId: null,
  itemType: ItemType.manga,
)..favorite = true;

Map<String, dynamic> _backup({
  required List<Manga> manga,
  required List<Chapter> chapters,
  List<History> history = const [],
  List<Category> categories = const [],
}) => {
  'version': '2',
  'manga': [for (final m in manga) m.toJson()],
  'chapters': [for (final c in chapters) c.toJson()],
  'categories': [for (final c in categories) c.toJson()],
  'history': [for (final h in history) h.toJson()],
  'updates': <Object>[],
  'tracks': <Object>[],
};

void main() {
  late Directory directory;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('async_restore');
    app.isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        CategorySchema,
        HistorySchema,
        UpdateSchema,
        DownloadSchema,
        TrackSchema,
        TrackPreferenceSchema,
        SourceSchema,
        SourcePreferenceSchema,
        SettingsSchema,
        CustomButtonSchema,
        ChangedPartSchema,
      ],
      directory: directory.path,
      name: 'async_restore_${directory.path.hashCode}',
    );
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await dbWriteQueue.whenIdle();
    await app.isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test(
    'replace restore writes series, chapters and history with links',
    () async {
      await app.isar.writeTxn(() => app.isar.mangas.put(_manga('/stale')));

      final manga = _manga('/a', id: 10);
      final chapter = Chapter(id: 20, mangaId: 10, name: 'Ch 1', url: '/a/1');
      final history = History(
        id: 30,
        mangaId: 10,
        chapterId: 20,
        date: '1000',
        itemType: ItemType.manga,
      );

      await MangayomiRestoreService.restore(
        container.read(_refProvider),
        _backup(manga: [manga], chapters: [chapter], history: [history]),
        full: false,
      );

      final mangas = await app.isar.mangas.where().findAll();
      expect(mangas.map((m) => m.link), ['/a']);
      final chapters = await app.isar.chapters.where().findAll();
      expect(chapters.single.name, 'Ch 1');
      await chapters.single.manga.load();
      expect(chapters.single.manga.value?.link, '/a');
      final histories = await app.isar.historys.where().findAll();
      await histories.single.chapter.load();
      expect(histories.single.chapter.value?.name, 'Ch 1');
    },
  );

  test('merge restore keeps existing series and adds new ones', () async {
    final existing = _manga('/kept')..favorite = false;
    await app.isar.writeTxn(() => app.isar.mangas.put(existing));

    final backupKept = _manga('/kept', id: 1);
    final backupNew = _manga('/new', id: 2);
    final newChapter = Chapter(id: 5, mangaId: 2, name: 'N1', url: '/new/1');
    final newHistory = History(
      id: 7,
      mangaId: 2,
      chapterId: 5,
      date: '2000',
      itemType: ItemType.manga,
    );

    await MangayomiRestoreService.restore(
      container.read(_refProvider),
      _backup(
        manga: [backupKept, backupNew],
        chapters: [newChapter],
        history: [newHistory],
      ),
      full: false,
      merge: true,
    );

    final mangas = await app.isar.mangas.where().findAll();
    expect(mangas.map((m) => m.link).toSet(), {'/kept', '/new'});
    final kept = mangas.firstWhere((m) => m.link == '/kept');
    expect(kept.id, existing.id);
    expect(kept.favorite, isTrue);
    final added = mangas.firstWhere((m) => m.link == '/new');
    final chapters = await app.isar.chapters.where().findAll();
    expect(chapters.single.mangaId, added.id);
    final histories = await app.isar.historys.where().findAll();
    expect(histories.single.chapterId, chapters.single.id);
    expect(histories.single.mangaId, added.id);
  });

  test('full restore replaces sources, settings and custom buttons', () async {
    await app.isar.writeTxn(() async {
      await app.isar.sources.put(Source(name: 'Old', lang: 'en'));
      await app.isar.settings.put(Settings());
    });
    final backup =
        _backup(
            manga: [_manga('/a', id: 10)],
            chapters: [Chapter(id: 20, mangaId: 10, name: 'Ch 1', url: '/a/1')],
          )
          ..['extensions'] = [Source(id: 3, name: 'New', lang: 'en').toJson()]
          ..['settings'] = [(Settings()..dateFormat = 'yyyy').toJson()]
          ..['customButtons'] = <Object>[]
          ..['downloads'] = <Object>[];

    await MangayomiRestoreService.restore(container.read(_refProvider), backup);

    final sources = await app.isar.sources.where().findAll();
    expect(sources.map((s) => s.name), ['New']);
    final settings = await app.isar.settings.where().findAll();
    expect(settings.single.dateFormat, 'yyyy');
  });

  test(
    'changed parts can be recorded inside an async restore transaction',
    () async {
      // addAsync with writeTxn false used to look the row up with
      // findFirstSync, which Isar rejects inside an async transaction.
      await restoreRepository.run(() async {
        await changedPartRepository.addAsync(
          ActionType.removeChapter,
          1,
          '{}',
          false,
        );
        await changedPartRepository.addAsync(
          ActionType.removeChapter,
          1,
          '{"again":true}',
          false,
        );
      });

      final parts = await app.isar.changedParts.where().findAll();
      expect(parts, hasLength(1));
      expect(parts.single.data, contains('again'));
    },
  );
}
