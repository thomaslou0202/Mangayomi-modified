import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

// Restore's transactions are large, restore-specific bulk operations (clear +
// replace/merge across mangas, chapters, categories, settings, etc.) that
// don't fit the per-aggregate repositories' intent-named methods - each
// restore path needs its own bespoke logic, not a generic "save" or "putAll".
// This just gives restore its own queued write path, consistent with the
// rest of the app, without forcing that logic into the wrong repository.
class RestoreRepository {
  // An async transaction: the writeTxnSync this used to open blocked the UI
  // thread for the whole length of a large restore. Everything inside must use
  // the repositories' *Async primitives, as Isar rejects sync calls inside an
  // async transaction.
  Future<T> run<T>(Future<T> Function() body) =>
      dbWriteQueue.run(() => isar.writeTxn<T>(body));
}

final restoreRepository = RestoreRepository();
