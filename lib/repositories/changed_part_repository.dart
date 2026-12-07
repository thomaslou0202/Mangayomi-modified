import 'dart:convert';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/sync_preference_repository.dart';

// The sync engine's local outbox: one row per pending change to push on the
// next sync. [writeTxn] on the write methods below mirrors the original
// call sites - false means the caller already has a write transaction open
// (e.g. inside another repository's queued transaction) and this must NOT
// open or queue one of its own, since Isar only allows one at a time.
class ChangedPartRepository {
  List<ChangedPart> getAll() =>
      isar.changedParts.filter().idIsNotNull().findAllSync();

  List<ChangedPart> getByActions(List<ActionType> actionTypes) {
    var query = isar.changedParts
        .filter()
        .idIsNotNull()
        .and()
        .actionTypeEqualTo(actionTypes.first);
    for (final at in actionTypes.skip(1)) {
      query = query.or().actionTypeEqualTo(at);
    }
    return query.findAllSync();
  }

  void recordIfSyncOn(
    ActionType action,
    int? isarId,
    Object data,
    bool writeTxn, {
    int? clientId,
    int syncId = 1,
  }) {
    if (!(syncPreferenceRepository.getById(syncId)?.syncOn ?? false)) return;
    add(action, isarId, data, writeTxn, clientId: clientId);
  }

  void add(
    ActionType action,
    int? isarId,
    Object data,
    bool writeTxn, {
    int? clientId,
  }) {
    final changedPart = isar.changedParts
        .filter()
        .actionTypeEqualTo(action)
        .isarIdEqualTo(isarId)
        .findFirstSync();
    void putChangedPart() {
      if (changedPart != null) {
        isar.changedParts.putSync(
          changedPart
            ..clientId = clientId ?? changedPart.clientId
            ..data = jsonEncode(data)
            ..clientDate = DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        isar.changedParts.putSync(
          ChangedPart(
            actionType: action,
            isarId: isarId,
            clientId: clientId,
            data: jsonEncode(data),
            clientDate: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    }

    if (writeTxn) {
      dbWriteQueue.run(() => isar.writeTxnSync(putChangedPart));
    } else {
      putChangedPart();
    }
  }

  Future<void> addAsync(
    ActionType action,
    int? isarId,
    Object data,
    bool writeTxn, {
    int? clientId,
  }) async {
    // Async read: with writeTxn false the caller is inside an async write
    // transaction, where Isar rejects findFirstSync().
    final changedPart = await isar.changedParts
        .filter()
        .actionTypeEqualTo(action)
        .isarIdEqualTo(isarId)
        .findFirst();
    Future<void> putChangedPart() async {
      if (changedPart != null) {
        await isar.changedParts.put(
          changedPart
            ..clientId = clientId ?? changedPart.clientId
            ..data = jsonEncode(data)
            ..clientDate = DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        await isar.changedParts.put(
          ChangedPart(
            actionType: action,
            isarId: isarId,
            clientId: clientId,
            data: jsonEncode(data),
            clientDate: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    }

    if (writeTxn) {
      await dbWriteQueue.run(() => isar.writeTxn(putChangedPart));
    } else {
      await putChangedPart();
    }
  }

  Future<void> clear(List<ActionType> actions, bool txn) async {
    var temp = isar.changedParts.filter().actionTypeEqualTo(actions.first);
    for (ActionType action in actions.skip(1)) {
      temp = temp.or().actionTypeEqualTo(action);
    }
    final ids = await temp.idProperty().findAll();
    if (txn) {
      await dbWriteQueue.run(
        () => isar.writeTxn(() => isar.changedParts.deleteAll(ids)),
      );
    } else {
      await isar.changedParts.deleteAll(ids);
    }
  }

  /// A deletion made while a sync is running belongs to the NEXT upload.
  Future<void> clearAcknowledged(List<ChangedPart> uploaded) =>
      dbWriteQueue.run(
        () => isar.writeTxn(() async {
          for (final snapshot in uploaded) {
            final current = await isar.changedParts.get(snapshot.id!);
            if (current != null &&
                current.clientDate == snapshot.clientDate &&
                current.clientId == snapshot.clientId &&
                current.data == snapshot.data) {
              await isar.changedParts.delete(snapshot.id!);
            }
          }
        }),
      );

  void clearAll(bool txn) {
    if (txn) {
      dbWriteQueue.run(
        () => isar.writeTxnSync(() => isar.changedParts.clearSync()),
      );
    } else {
      isar.changedParts.clearSync();
    }
  }

  Future<void> backfillMissingClientIds(int Function() generateId) async {
    Future<void> fill<T>(
      IsarCollection<T> collection,
      List<int> ids,
      int? Function(T) clientIdOf,
      void Function(T, int, int) assign,
    ) async {
      for (var start = 0; start < ids.length; start += 100) {
        await dbWriteQueue.run(() {
          isar.writeTxnSync(() {
            final updatedAt = DateTime.now().millisecondsSinceEpoch;
            for (final id in ids.skip(start).take(100)) {
              // A reader or another sync may have written this row while queued.
              final current = collection.getSync(id);
              if (current == null || clientIdOf(current) != null) continue;
              assign(current, generateId(), updatedAt);
              collection.putSync(current);
            }
          });
        });
        await Future<void>.delayed(Duration.zero);
      }
    }

    await fill(
      isar.categorys,
      isar.categorys.where().clientIdIsNull().idProperty().findAllSync(),
      (row) => row.clientId,
      (row, id, updatedAt) => row
        ..clientId = id
        ..updatedAt = (row.updatedAt ?? 0) > updatedAt
            ? row.updatedAt
            : updatedAt,
    );

    await fill(
      isar.mangas,
      isar.mangas.where().clientIdIsNull().idProperty().findAllSync(),
      (row) => row.clientId,
      (row, id, updatedAt) => row
        ..clientId = id
        ..updatedAt = (row.updatedAt ?? 0) > updatedAt
            ? row.updatedAt
            : updatedAt,
    );

    await fill(
      isar.chapters,
      isar.chapters.where().clientIdIsNull().idProperty().findAllSync(),
      (row) => row.clientId,
      (row, id, updatedAt) => row
        ..clientId = id
        ..updatedAt = (row.updatedAt ?? 0) > updatedAt
            ? row.updatedAt
            : updatedAt,
    );

    await fill(
      isar.tracks,
      isar.tracks.where().clientIdIsNull().idProperty().findAllSync(),
      (row) => row.clientId,
      (row, id, updatedAt) => row
        ..clientId = id
        ..updatedAt = (row.updatedAt ?? 0) > updatedAt
            ? row.updatedAt
            : updatedAt,
    );

    await fill(
      isar.historys,
      isar.historys.where().clientIdIsNull().idProperty().findAllSync(),
      (row) => row.clientId,
      (row, id, updatedAt) => row
        ..clientId = id
        ..updatedAt = (row.updatedAt ?? 0) > updatedAt
            ? row.updatedAt
            : updatedAt,
    );

    await fill(
      isar.updates,
      isar.updates.where().clientIdIsNull().idProperty().findAllSync(),
      (row) => row.clientId,
      (row, id, updatedAt) => row
        ..clientId = id
        ..updatedAt = (row.updatedAt ?? 0) > updatedAt
            ? row.updatedAt
            : updatedAt,
    );
  }
}

final changedPartRepository = ChangedPartRepository();
