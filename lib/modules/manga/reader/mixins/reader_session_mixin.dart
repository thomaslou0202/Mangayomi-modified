import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/manga/reader/mixins/reader_memory_management.dart';
import 'package:mangayomi/modules/manga/reader/mixins/reader_prefetch_mixin.dart';
import 'package:mangayomi/modules/manga/reader/providers/reader_controller_provider.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';
import 'package:mangayomi/modules/reader_common/utils/next_chapter_preload.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/router/push_router.dart';
import 'package:mangayomi/utils/system_ui.dart';

/// Runs the manga reader's [ReaderSession]: the reader reports its page and
/// chapter changes, the session does the rest (saving the position, history
/// and reading time, fetching the next chapter's first images, switching
/// chapters, the toolbars).
///
/// The reader can scroll into another chapter without being replaced, and
/// each chapter has its own [ReaderController], so the host looks up the
/// controller of the chapter the session asks about rather than using the
/// active one: a history write queued for the chapter just left runs after
/// the reader has moved on.
mixin ReaderSessionMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, ReaderMemoryManagement, ReaderPrefetchMixin<T>
    implements ReaderSessionHost {
  late final ReaderSession readerSession = ReaderSession(
    host: this,
    chapter: activeChapterForPrefetch,
  );

  final Map<int?, ReaderController> _sessionControllers = {};
  bool _sessionClosing = false;

  ReaderController _controllerFor(Chapter chapter) {
    final active = activeReaderControllerForPrefetch;
    if (active.chapter.id == chapter.id) return active;
    return _sessionControllers[chapter.id] ?? active;
  }

  /// Opens the session for the chapter the reader starts on.
  void startReaderSession() {
    _sessionControllers[activeChapterForPrefetch.id] =
        activeReaderControllerForPrefetch;
    unawaited(readerSession.start());
  }

  /// Reports that the reader is on page [pageIndex] of [controller]'s
  /// chapter; [save] saves it even when the chapter is not finished.
  void reportReaderPage(
    ReaderController controller,
    int pageIndex,
    List pageUrls, {
    bool save = false,
  }) {
    unawaited(
      readerSession.updatePosition(
        controller.pagePosition(pageIndex, pageUrls),
        save: save,
      ),
    );
  }

  /// Moves the session to [next] when the reader scrolls into it. The
  /// returned future completes once the history writes for the chapter left
  /// behind are done: its controller must stay alive until then.
  Future<void> continueReaderSessionInto(
    Chapter next,
    ReaderController nextController,
  ) {
    _sessionControllers[next.id] = nextController;
    return readerSession.continueInto(next);
  }

  /// Ends the session from `dispose`, after [saveLastPage] reports the page
  /// the reader is leaving on. [keepAlive] is released once the last history
  /// write is done, so the chapter's controller outlives it.
  void closeReaderSession(
    KeepAliveLink? keepAlive, {
    required void Function() saveLastPage,
    required bool replaced,
  }) {
    // Set first: the last page also reaches the preload check, and a fetch
    // started now would outlive the reader.
    _sessionClosing = true;
    saveLastPage();
    unawaited(
      readerSession
          .close(replaced: replaced)
          .whenComplete(() => keepAlive?.close()),
    );
  }

  @override
  bool hasNextChapter(Chapter from) => _controllerFor(from).hasNextChapter;

  @override
  bool hasPreviousChapter(Chapter from) =>
      _controllerFor(from).hasPreviousChapter;

  @override
  Chapter nextChapter(Chapter from) => _controllerFor(from).getNextChapter();

  @override
  Chapter previousChapter(Chapter from) =>
      _controllerFor(from).getPrevChapter();

  @override
  void commitProgress(Chapter chapter, ReaderPosition position) =>
      _controllerFor(chapter).savePagePosition(position);

  @override
  Future<void> writeHistory(
    Chapter chapter, {
    required int elapsedSeconds,
    bool timeOnly = false,
  }) =>
      _controllerFor(chapter)
          .setHistoryUpdate(elapsedSeconds: elapsedSeconds, timeOnly: timeOnly);

  @override
  void openChapter(Chapter target, {required bool fromEnd}) =>
      pushReplacementMangaReaderView(
        context: context,
        chapter: target,
        fromEnd: fromEnd,
      );

  @override
  Future<bool> preloadAllowed() async =>
      !_sessionClosing && mounted && await nextChapterPreloadAllowed();

  @override
  Future<bool> preloadChapter(Chapter next) async {
    if (!mounted) return true;
    return warmUpChapter(next);
  }

  @override
  void onToolbarVisibilityChanged(bool visible) {
    if (!mounted) return;
    setState(() {});
    if (!ref.read(fullScreenReaderStateProvider)) return;
    if (visible) {
      restoreSystemUI();
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
    }
  }
}
