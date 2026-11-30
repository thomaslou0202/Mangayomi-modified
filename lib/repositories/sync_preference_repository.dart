import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/watch_coalesced.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

class SyncPreferenceRepository {
  SyncPreference? getById(int id) => isar.syncPreferences.getSync(id);

  Stream<List<SyncPreference>> watchAllWithSyncId() =>
      isar.syncPreferences.filter().syncIdIsNotNull().watchCoalesced();

  // No updatedAt stamping - SyncPreference is local-only (never synced
  // itself), so it has no such field.
  Future<void> save(SyncPreference preference) => dbWriteQueue.run(
    () => isar.writeTxn(() => isar.syncPreferences.put(preference)),
  );
}

final syncPreferenceRepository = SyncPreferenceRepository();
