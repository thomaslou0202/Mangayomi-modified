import 'dart:async';

import 'package:isar_community/isar.dart';

extension CoalescedQueryWatch<T> on Query<T> {
  /// Like `watch(fireImmediately: true)`, but writes that land while the
  /// query is being re-read collapse into one more read. Isar's watch() runs
  /// a full findAll per write, one after another, so a library update or a
  /// restore writing hundreds of rows re-read and re-emitted every watched
  /// list hundreds of times on the UI isolate.
  Stream<List<T>> watchCoalesced() {
    StreamSubscription<void>? changes;
    var running = false, dirty = false, cancelled = false;
    late final StreamController<List<T>> controller;
    Future<void> read() async {
      if (running) {
        dirty = true;
        return;
      }
      running = true;
      try {
        do {
          dirty = false;
          final rows = await findAll();
          if (cancelled) return;
          controller.add(rows);
        } while (dirty);
      } catch (error, stack) {
        if (!cancelled) controller.addError(error, stack);
      } finally {
        running = false;
      }
    }

    controller = StreamController<List<T>>(
      onListen: () =>
          changes = watchLazy(fireImmediately: true)
              .listen((_) => unawaited(read())),
      onCancel: () {
        cancelled = true;
        unawaited(controller.close());
        return changes?.cancel();
      },
    );
    return controller.stream;
  }
}

extension CoalescedQueryBuilderWatch<OBJ, R>
    on QueryBuilder<OBJ, R, QQueryOperations> {
  Stream<List<R>> watchCoalesced() => build().watchCoalesced();
}
