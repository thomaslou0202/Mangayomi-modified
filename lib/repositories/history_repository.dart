import 'dart:async';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/repositories/changed_part_repository.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/watch_coalesced.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

class HistoryRepository {
  History? findByMangaId(int mangaId) =>
      isar.historys.where().mangaIdEqualTo(mangaId).findFirstSync();

  /// Emits whenever [mangaId]'s history entry is written.
  Stream<List<History>> watchByMangaId(int mangaId) =>
      isar.historys.where().mangaIdEqualTo(mangaId).watch();

  bool isEmptyForManga(int? mangaId) => mangaId == null
      ? true
      : isar.historys.where().mangaIdEqualTo(mangaId).isEmptySync();

  History? findFirstByMangaId(int? mangaId) => mangaId == null
      ? null
      : isar.historys.where().mangaIdEqualTo(mangaId).findFirstSync();

  Future<History?> findFirstByMangaIdAsync(int? mangaId) async =>
      mangaId == null
      ? null
      : await isar.historys.where().mangaIdEqualTo(mangaId).findFirst();

  History? findByChapterId(int? chapterId) => chapterId == null
      ? null
      : isar.historys.where().chapterIdEqualTo(chapterId).findFirstSync();

  History? getLatestHistory([ItemType? itemType]) {
    if (itemType == null) {
      return isar.historys
          .filter()
          .chapterIdIsNotNull()
          .sortByDateDesc()
          .findFirstSync();
    }
    return isar.historys
        .filter()
        .chapterIdIsNotNull()
        .and()
        .group(
          (q) => q
              .itemTypeEqualTo(itemType)
              .or()
              .chapter((q) => q.manga((q) => q.itemTypeEqualTo(itemType))),
        )
        .sortByDateDesc()
        .findFirstSync();
  }

  List<History> getAll() => isar.historys.filter().idIsNotNull().findAllSync();

  List<History> getChangedSince(int since) => isar.historys
      .filter()
      .updatedAtGreaterThan(since, include: true)
      .findAllSync();

  // Use the clientId index first, then the legacy local-ID fallback.
  History? getByClientId(int clientId) =>
      isar.historys.where().clientIdEqualTo(clientId).findFirstSync() ??
      isar.historys.getSync(clientId);

  // Async twin, for callers already inside an async writeTxn/writeTransactionAsync
  // — Isar rejects a sync findAllSync() call from inside an async transaction.
  Future<List<History>> getAllAsync() =>
      isar.historys.filter().idIsNotNull().findAll();

  Stream<List<History>> watchByItemType(ItemType itemType) => isar.historys
      .filter()
      .idIsNotNull()
      .and()
      .chapter((q) => q.manga((q) => q.itemTypeEqualTo(itemType)))
      .watchCoalesced();

  // idIsNotNull() removed — every Isar document has a non-null id.
  // The itemType hash-index on History + the link traversal does the filtering.
  Stream<List<History>> watchByItemTypeAndSearch(
    ItemType itemType,
    String search,
  ) => isar.historys
      .filter()
      .chapter(
        (q) => q.manga(
          (q) => q
              .itemTypeEqualTo(itemType)
              .and()
              .nameContains(search, caseSensitive: false),
        ),
      )
      .watchCoalesced();

  Future<List<Id>> getIdsByItemType(ItemType itemType) => isar.historys
      .filter()
      .chapter((q) => q.manga((q) => q.itemTypeEqualTo(itemType)))
      .idProperty()
      .findAll();

  Future<List<int?>> getReadingTimesByItemType(ItemType itemType) => isar
      .historys
      .filter()
      .itemTypeEqualTo(itemType)
      .readingTimeSecondsProperty()
      .findAll();

  List<History> getAllByMangaId(int? mangaId) => mangaId == null
      ? const []
      : isar.historys.where().mangaIdEqualTo(mangaId).findAllSync();

  int countByMangaIds(List<int> mangaIds) => isar.historys
      .filter()
      .anyOf(mangaIds, (q, id) => q.mangaIdEqualTo(id))
      .countSync();

  List<History> getAllByMangaIdSortedByDate(int? mangaId) =>
      isar.historys.filter().mangaIdEqualTo(mangaId).sortByDate().findAllSync();

  Future<List<History>> getAllByMangaIdSortedByDateAsync(int? mangaId) =>
      isar.historys.filter().mangaIdEqualTo(mangaId).sortByDate().findAll();

  // Stamps updatedAt for callers that just want to persist a mutated History
  // they already hold, without setting the timestamp themselves. Also saves
  // its chapter link, since every current caller needs that too.
  // Asynchronous for the same reason as ChapterRepository.save: it is written
  // from the reader, with the page on screen.
  Future<void> save(History history) => dbWriteQueue.run(
    () => isar.writeTxn(() async {
      history.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await isar.historys.put(history);
      await history.chapter.save();
    }),
  );

  Future<void> deleteAll(List<int> ids) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.historys.deleteAll(ids)));

  Future<void> delete(int id) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      final clientId = isar.historys.getSync(id)?.clientId;
      isar.historys.deleteSync(id);
      changedPartRepository.recordIfSyncOn(
        ActionType.removeHistory,
        id,
        "{}",
        false,
        clientId: clientId,
      );
    });
  });

  // Sync primitives below are for callers already inside a write transaction
  // opened by transaction()/writeTransaction() — they don't queue on their own.

  void deleteSync(int id) => isar.historys.deleteSync(id);

  void putSync(History history) => isar.historys.putSync(history);

  Future<int> putAsync(History history) => isar.historys.put(history);

  Future<bool> deleteAsync(int id) => isar.historys.delete(id);

  Future<void> putAllAsync(List<History> histories) =>
      isar.historys.putAll(histories);

  Future<void> clearAsync() => isar.historys.clear();

  // Escape hatch for history-rooted transactions too specific to name.
  Future<T> transaction<T>(FutureOr<T> Function() body) =>
      dbWriteQueue.run(body);

  // Same, but opens the write transaction too, so callers never touch isar.
  Future<T> writeTransaction<T>(T Function() body) =>
      dbWriteQueue.run(() => isar.writeTxnSync(body));

  Future<T> writeTransactionAsync<T>(Future<T> Function() body) =>
      dbWriteQueue.run(() => isar.writeTxn(body));
}

final historyRepository = HistoryRepository();
