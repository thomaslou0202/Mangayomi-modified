import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/services/database_worker.dart';
import 'package:mangayomi/services/library_chapter_summary.dart';

final librarySummaryProvider = StreamProvider<Map<int, LibraryChapterSummary>>((
  ref,
) {
  final controller = StreamController<Map<int, LibraryChapterSummary>>();
  Timer? debounce;
  bool running = false, dirty = false, disposed = false;
  Map<int, LibraryChapterSummary>? last;
  Future<void> refresh() async {
    if (running) {
      dirty = true;
      return;
    }
    running = true;
    try {
      do {
        dirty = false;
        final result = await DatabaseWorker.instance
            .run<Map<int, LibraryChapterSummary>>('summary');
        // Reading progress is written to chapters on every page turn without
        // changing any count; re-emitting re-filtered the whole library.
        if (!disposed && !mapEquals(result, last)) {
          last = result;
          controller.add(result);
        }
      } while (dirty && !disposed);
    } catch (error, stack) {
      if (!disposed) controller.addError(error, stack);
    } finally {
      running = false;
    }
  }

  void changed() {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 250), refresh);
  }

  // The summary only counts finished downloads, but a running download
  // writes its progress to the same table many times a chapter, and each
  // write used to recompute the whole library. Recompute only when the set
  // of finished downloads changes.
  List<int>? finishedDownloads;
  Timer? downloadsDebounce;
  Future<void> checkDownloads() async {
    final ids = await downloadRepository.getDownloadedIds();
    if (disposed) return;
    ids.sort();
    if (finishedDownloads != null && listEquals(ids, finishedDownloads)) {
      return;
    }
    finishedDownloads = ids;
    changed();
  }

  final chapters = chapterRepository.watchAnyChange().listen((_) => changed());
  final downloads = downloadRepository.watchAnyChange().listen((_) {
    downloadsDebounce?.cancel();
    downloadsDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(checkDownloads().catchError((Object _) => changed()));
    });
  });
  ref.onDispose(() {
    disposed = true;
    debounce?.cancel();
    downloadsDebounce?.cancel();
    chapters.cancel();
    downloads.cancel();
    controller.close();
  });
  unawaited(refresh());
  return controller.stream;
});

LibraryChapterSummary summaryFor(
  Map<int, LibraryChapterSummary>? rows,
  int? id,
) => rows?[id] ?? const LibraryChapterSummary();
