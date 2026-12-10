import 'dart:async';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/repositories/changed_part_repository.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/watch_coalesced.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

class SourceRepository {
  Source? getById(int id) => isar.sources.getSync(id);

  // Sources of one name and language, without reading every source (and its
  // code) as getAllOrInstalled does.
  List<Source> findAllByNameAndLang(
    String name,
    String lang, {
    bool installedOnly = false,
  }) {
    var query = isar.sources
        .filter()
        .langEqualTo(lang)
        .nameEqualTo(name, caseSensitive: false);
    if (installedOnly) {
      query = query.isActiveEqualTo(true).isAddedEqualTo(true);
    }
    return query.findAllSync();
  }

  List<Source> getAll() => isar.sources.filter().idIsNotNull().findAllSync();

  Future<Source?> findByIdAsync(int id) => isar.sources.get(id);

  Future<List<Source>> getAllAsync() =>
      isar.sources.filter().idIsNotNull().findAll();

  List<Source> getAllOrInstalled({bool installedOnly = false}) {
    var sourcesFilter = isar.sources.filter().idIsNotNull();
    if (installedOnly) {
      sourcesFilter = sourcesFilter.isActiveEqualTo(true).isAddedEqualTo(true);
    }
    return sourcesFilter.findAllSync();
  }

  Future<List<Source>> getNonLocalByItemType(ItemType itemType) => isar.sources
      .filter()
      .idIsNotNull()
      .itemTypeEqualTo(itemType)
      .and()
      .isLocalEqualTo(false)
      .findAll();

  Source? findByNameAndLang(String? name, String? lang) =>
      isar.sources.filter().nameEqualTo(name).langEqualTo(lang).findFirstSync();

  List<Source> getInstalledByItemType(ItemType itemType) => isar.sources
      .filter()
      .isAddedEqualTo(true)
      .itemTypeEqualTo(itemType)
      .findAllSync();

  // Use composite index (itemType, isAdded) via where() for an index scan,
  // then narrow to isActive=true with a secondary filter on the small result set.
  Stream<List<Source>> watchAddedAndActiveByItemType(ItemType itemType) => isar
      .sources
      .where()
      .itemTypeIsAddedEqualTo(itemType, true)
      .filter()
      .isActiveEqualTo(true)
      .watchCoalesced();

  Stream<List<Source>> watchWithCodeByItemType(ItemType itemType) => isar
      .sources
      .filter()
      .sourceCodeIsNotEmpty()
      .and()
      .itemTypeEqualTo(itemType)
      .watchCoalesced();

  bool isNotEmptyActiveByItemTypeLangName(
    ItemType itemType,
    String lang,
    String name,
  ) => isar.sources
      .where()
      .itemTypeIsAddedEqualTo(itemType, true)
      .filter()
      .langContains(lang, caseSensitive: false)
      .and()
      .nameContains(name, caseSensitive: false)
      .and()
      .isActiveEqualTo(true)
      .isNotEmptySync();

  List<Source> getActiveByItemTypeLangName(
    ItemType itemType,
    String lang,
    String name,
  ) => isar.sources
      .where()
      .itemTypeIsAddedEqualTo(itemType, true)
      .filter()
      .langContains(lang, caseSensitive: false)
      .and()
      .nameContains(name, caseSensitive: false)
      .and()
      .isActiveEqualTo(true)
      .findAllSync();

  Stream<List<Source>> watchActiveByItemTypeLangName(
    ItemType itemType,
    String lang,
    String name,
  ) => isar.sources
      .where()
      .itemTypeIsAddedEqualTo(itemType, true)
      .filter()
      .langContains(lang, caseSensitive: false)
      .and()
      .nameContains(name, caseSensitive: false)
      .and()
      .isActiveEqualTo(true)
      .watchCoalesced();

  Stream<List<Source>> watchActiveExcludingHiddenItemTypes({
    required bool hideManga,
    required bool hideAnime,
    required bool hideNovel,
  }) => isar.sources
      .where()
      .isActiveEqualTo(true)
      .filter()
      .optional(hideManga, (q) => q.not().itemTypeEqualTo(ItemType.manga))
      .optional(hideAnime, (q) => q.not().itemTypeEqualTo(ItemType.anime))
      .optional(hideNovel, (q) => q.not().itemTypeEqualTo(ItemType.novel))
      .watchCoalesced();

  List<Source> getPinnedByItemType(ItemType itemType) => isar.sources
      .filter()
      .isPinnedEqualTo(true)
      .and()
      .itemTypeEqualTo(itemType)
      .findAllSync();

  List<Source> getAddedByItemType(ItemType itemType) =>
      isar.sources.where().itemTypeIsAddedEqualTo(itemType, true).findAllSync();

  List<Id> getOrphanedLocalIds() => isar.sources
      .filter()
      .idIsNotNull()
      .isLocalEqualTo(true)
      .isAddedEqualTo(false)
      .idProperty()
      .findAllSync();

  List<Source> getByItemType(ItemType itemType) =>
      isar.sources.filter().itemTypeEqualTo(itemType).findAllSync();

  Stream<List<Source>> watchByItemType(ItemType itemType) =>
      isar.sources.filter().itemTypeEqualTo(itemType).watchCoalesced();

  Stream<List<Source>> watchActiveByItemType(ItemType itemType) => isar.sources
      .where()
      .isActiveEqualTo(true)
      .filter()
      .itemTypeEqualTo(itemType)
      .watchCoalesced();

  // where().isActiveEqualTo() uses the isActive index for an efficient primary
  // scan; itemType and repo-visibility are secondary filters on the smaller set.
  Stream<List<Source>> watchActiveVisibleByItemType(ItemType itemType) => isar
      .sources
      .where()
      .isActiveEqualTo(true)
      .filter()
      .itemTypeEqualTo(itemType)
      .group(
        (q) => q.repoIsNull().or().repo(
          (q) => q.hiddenIsNull().or().hiddenEqualTo(false),
        ),
      )
      .watchCoalesced();

  // Stamps updatedAt for callers that just want to persist a mutated Source
  // they already hold, without setting the timestamp themselves.
  Future<void> save(Source source) => dbWriteQueue.run(
    () => isar.writeTxn(() async {
      source.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await isar.sources.put(source);
    }),
  );

  Future<void> delete(int id) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.sources.delete(id)));

  Future<void> clearAll() =>
      dbWriteQueue.run(() => isar.writeTxnSync(() => isar.sources.clearSync()));

  // Async primitives below are for callers already inside an async write
  // transaction opened by another repository (e.g. restoreRepository.runAsync)
  // — they don't queue on their own.
  Future<void> putAllAsync(List<Source> sources) =>
      isar.sources.putAll(sources);

  Future<void> clearAsync() => isar.sources.clear();

  // Marks source as the last one tapped into within itemType, so it sorts
  // first next time; every other source of that itemType loses the flag.
  // Only the sources whose flag changes are read and written: it used to
  // rewrite every source of the type, code and all, on each tap.
  Future<void> markLastUsed(ItemType itemType, int? sourceId) =>
      dbWriteQueue.run(
        () => isar.writeTxn(() async {
          final flagged = await isar.sources
              .filter()
              .itemTypeEqualTo(itemType)
              .lastUsedEqualTo(true)
              .findAll();
          final target = sourceId == null
              ? null
              : await isar.sources.get(sourceId);
          final now = DateTime.now().millisecondsSinceEpoch;
          final updated = <Source>[
            for (final src in flagged)
              if (src.id != sourceId)
                src
                  ..lastUsed = false
                  ..updatedAt = now,
            if (target != null &&
                target.itemType == itemType &&
                target.lastUsed != true)
              target
                ..lastUsed = true
                ..updatedAt = now,
          ];
          if (updated.isNotEmpty) await isar.sources.putAll(updated);
        }),
      );

  Future<void> putAll(List<Source> sources) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.sources.putAll(sources)));

  Future<void> deleteAll(List<int> ids) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.sources.deleteAll(ids)));

  // Obsolete/local sources have nothing to reinstall from, so they're fully
  // deleted; everything else just gets its code/flags cleared so it drops
  // back to "not installed" without losing its browse-list entry. Either way
  // its preferences (both value tables) are wiped, since they're meaningless
  // once the source is gone or has no code to read them.
  Future<void> uninstall(Source source) => dbWriteQueue.run(() {
    final sourcePrefsIds = isar.sourcePreferences
        .filter()
        .sourceIdEqualTo(source.id!)
        .idProperty()
        .findAllSync();
    final sourcePrefsStringIds = isar.sourcePreferenceStringValues
        .filter()
        .sourceIdEqualTo(source.id!)
        .idProperty()
        .findAllSync();
    isar.writeTxnSync(() {
      if ((source.isObsolete ?? false) ||
          source.isRetired ||
          (source.isLocal ?? false)) {
        isar.sources.deleteSync(source.id!);
        changedPartRepository.recordIfSyncOn(
          ActionType.removeExtension,
          source.id,
          "{}",
          false,
        );
      } else {
        isar.sources.putSync(
          source
            ..sourceCode = ""
            ..isAdded = false
            ..isPinned = false
            ..versionLast = source.version
            ..updatedAt = DateTime.now().millisecondsSinceEpoch,
        );
      }
      isar.sourcePreferences.deleteAllSync(sourcePrefsIds);
      isar.sourcePreferenceStringValues.deleteAllSync(sourcePrefsStringIds);
    });
  });

  // Escape hatch for source-rooted transactions too specific to name.
  Future<T> transaction<T>(FutureOr<T> Function() body) =>
      dbWriteQueue.run(body);
}

final sourceRepository = SourceRepository();
