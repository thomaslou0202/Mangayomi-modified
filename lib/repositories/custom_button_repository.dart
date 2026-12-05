import 'package:isar_community/isar.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/watch_coalesced.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

class CustomButtonRepository {
  List<CustomButton> getAllSortedByPos() =>
      isar.customButtons.where().sortByPos().findAllSync();

  Stream<List<CustomButton>> watchAllSortedByPos() =>
      isar.customButtons.filter().idIsNotNull().sortByPos().watchCoalesced();

  List<CustomButton> getAll() =>
      isar.customButtons.filter().idIsNotNull().findAllSync();

  Future<CustomButton?> findFirst() =>
      isar.customButtons.filter().idIsNotNull().findFirst();

  Future<int> count() => isar.customButtons.count();

  Future<CustomButton?> findById(int? id) =>
      isar.customButtons.filter().idEqualTo(id).findFirst();

  // Stamps updatedAt for callers that just want to persist a mutated
  // CustomButton they already hold, without setting the timestamp themselves.
  Future<void> save(CustomButton button) => dbWriteQueue.run(() {
    button.updatedAt = DateTime.now().millisecondsSinceEpoch;
    return isar.writeTxn(() => isar.customButtons.put(button));
  });

  Future<void> putAll(List<CustomButton> buttons) => dbWriteQueue.run(
    () => isar.writeTxn(() => isar.customButtons.putAll(buttons)),
  );

  Future<void> delete(int id) => dbWriteQueue.run(
    () => isar.writeTxn(() => isar.customButtons.delete(id)),
  );

  // Async primitives below are for callers already inside an async write
  // transaction opened by another repository (e.g. restoreRepository.runAsync)
  // — they don't queue on their own.
  Future<void> putAllAsync(List<CustomButton> buttons) =>
      isar.customButtons.putAll(buttons);

  Future<void> clearAsync() => isar.customButtons.clear();
}

final customButtonRepository = CustomButtonRepository();
