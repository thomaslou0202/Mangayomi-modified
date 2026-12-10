import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/retired_runtime_service.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/services/get_filter_list.dart';
import 'package:mangayomi/services/get_source_preference.dart';
import 'package:mangayomi/services/isolate_service.dart';
import 'package:mangayomi/services/supports_latest.dart';
import 'package:mangayomi/utils/utils.dart';

/// The LNReader runtime is gone, but a library made before that still holds
/// its installed sources and the novels read through them. Opening such a
/// novel must not crash the app, and the novel must stay in the library.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('retired_lnreader');
    app.isar = await Isar.open(
      StorageProvider.databaseSchemas,
      directory: directory.path,
      name: 'test_${directory.path.hashCode}',
    );
    await app.isar.writeTxn(() => app.isar.settings.put(Settings()..id = 227));
  });

  tearDown(() async {
    await dbWriteQueue.whenIdle();
    await app.isar.close(deleteFromDisk: true);
    await directory.delete(recursive: true);
  });

  Future<(Source, Manga)> seedLibrary() async {
    final source = Source()
      ..id = 31337
      ..name = 'Old Novels'
      ..lang = 'en'
      ..baseUrl = 'https://novels.example'
      ..itemType = ItemType.novel
      ..sourceCodeLanguage = SourceCodeLanguage.lnreader
      ..sourceCode = 'exports.default = { popularNovels() { return []; } };'
      ..isAdded = true
      ..isActive = true;
    final novel = Manga(
      source: 'Old Novels',
      author: 'A',
      artist: 'A',
      favorite: true,
      genre: const [],
      imageUrl: '',
      lang: 'en',
      link: '/novel/1',
      name: 'A Novel',
      status: Status.ongoing,
      description: '',
      sourceId: source.id,
      itemType: ItemType.novel,
    );
    await app.isar.writeTxn(() async {
      await app.isar.sources.put(source);
      await app.isar.mangas.put(novel);
    });
    return (source, novel);
  }

  test('opening a novel from an LNReader source asks to migrate', () async {
    final (_, novel) = await seedLibrary();

    final source = getSource(novel.lang!, novel.source!, novel.sourceId);
    expect(source, isNotNull);
    expect(source!.isRetired, isTrue);

    // What the detail, filter and settings screens ask for.
    expect(getFilterList(source: source), isEmpty);
    expect(getSourcePreference(source: source), isEmpty);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(supportsLatestProvider(source: source)), isFalse);

    await expectLater(
      getIsolateService.get<Object?>(
        source: source,
        serviceType: 'getDetail',
        url: novel.link,
      ),
      throwsA(
        isA<RetiredRuntimeException>().having(
          (e) => e.toString(),
          'message',
          allOf(contains('Old Novels'), contains('LNReader')),
        ),
      ),
    );
  });

  test('uninstalling the source keeps the novel in the library', () async {
    final (source, novel) = await seedLibrary();

    await sourceRepository.uninstall(source);
    await dbWriteQueue.whenIdle();

    expect(app.isar.sources.getSync(source.id!), isNull);
    final kept = app.isar.mangas.getSync(novel.id!);
    expect(kept, isNotNull);
    expect(kept!.favorite, isTrue);
  });
}
