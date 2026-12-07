import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/novel/novel_reader_controller_provider.dart';
import 'package:mangayomi/modules/reader_common/reader_chapter_navigation.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';
import 'package:mangayomi/modules/reader_common/utils/next_chapter_preload.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/router/push_router.dart';
import 'package:mangayomi/services/get_html_content.dart';
import 'package:mangayomi/utils/log/report_swallowed.dart';
import 'package:mangayomi/utils/system_ui.dart';

/// Runs the novel reader's [ReaderSession]: the reader reports its scroll
/// position and chapter changes, the session does the rest (saving the
/// position, history and reading time, fetching the next chapter's text,
/// switching chapters, the toolbars).
///
/// The continuous mode scrolls into another chapter without replacing the
/// reader, and each chapter has its own [NovelReaderController], so the host
/// looks up the controller of the chapter the session asks about rather than
/// using the active one: a history write queued for the chapter just left
/// runs after the reader has moved on.
mixin NovelReaderSessionMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T>
    implements ReaderSessionHost {
  /// The controller of the chapter being read.
  NovelReaderController get readerController;

  /// Whether the reader shows the chapters as one continuous scroll, which
  /// fetches the following chapter itself.
  bool get isContinuousReading;

  late final ReaderSession readerSession;

  final Map<int?, NovelReaderController> _sessionControllers = {};
  bool _sessionClosing = false;

  NovelReaderController _controllerFor(Chapter chapter) {
    final active = readerController;
    if (active.chapter.id == chapter.id) return active;
    return _sessionControllers[chapter.id] ?? active;
  }

  /// Opens the session for [chapter], the one the reader starts on. Called
  /// from `initState` once [readerController] is set.
  void startReaderSession(Chapter chapter) {
    _sessionControllers[chapter.id] = readerController;
    readerSession = ReaderSession(host: this, chapter: chapter);
    unawaited(readerSession.start());
  }

  /// Reports that the reader is [offset] of [maxOffset] pixels into the
  /// chapter; [save] saves it even when the chapter is not finished.
  void reportNovelPosition(
    double offset,
    double maxOffset, {
    bool save = false,
  }) {
    unawaited(
      readerSession.updatePosition(
        readerController.novelPosition(offset, maxOffset),
        save: save,
      ),
    );
  }

  /// Moves the session to [next] when the continuous mode scrolls into it.
  /// [leaving] is where the reader left the previous chapter, saved on it.
  void continueReaderSessionInto(
    Chapter next,
    NovelReaderController nextController, {
    required ReaderPosition leaving,
  }) {
    final left = readerSession.chapter;
    final leftController = _controllerFor(left);
    unawaited(readerSession.updatePosition(leaving, save: true));
    nextController.holdForSession();
    _sessionControllers[next.id] = nextController;
    // The chapter left behind keeps its controller until its history write
    // is done, unless the reader scrolled straight back into it.
    unawaited(
      readerSession.continueInto(next).whenComplete(() {
        if (_sessionClosing || readerSession.chapter.id == left.id) return;
        if (identical(_sessionControllers[left.id], leftController)) {
          _sessionControllers.remove(left.id);
        }
        leftController.releaseForSession();
      }),
    );
  }

  /// Ends the session from `dispose`, after reporting the position the
  /// reader is leaving at. The controllers are let go once the last history
  /// write is done.
  void closeReaderSession(double offset, double maxOffset) {
    // Set first: the last position also reaches the preload check, and a
    // fetch started now would outlive the reader.
    _sessionClosing = true;
    reportNovelPosition(offset, maxOffset, save: true);
    final controllers = {..._sessionControllers.values, readerController};
    final replaced = ReaderChapterNavigation.isNavigatingToChapter;
    unawaited(
      readerSession.close(replaced: replaced).whenComplete(() {
        for (final controller in controllers) {
          controller.releaseForSession();
        }
      }),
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
      _controllerFor(chapter).saveNovelPosition(position);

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
      pushReplacementMangaReaderView(context: context, chapter: target);

  @override
  Future<bool> preloadAllowed() async =>
      !_sessionClosing && mounted && await nextChapterPreloadAllowed();

  /// In the single-chapter modes (scroll and pages), fetches the next
  /// chapter's text so turning to it does not wait on the source. The
  /// continuous mode fetches ahead on its own, and a local EPUB chapter
  /// opens from disk without waiting.
  @override
  Future<bool> preloadChapter(Chapter next) async {
    if (!mounted || isContinuousReading) return true;
    if (next.id == null || (next.archivePath ?? '').isNotEmpty) return true;
    try {
      final content = await ref.read(
        getHtmlContentProvider(chapter: next).future,
      );
      rememberPrefetchedHtmlContent(next.id!, content);
    } catch (e, st) {
      reportSwallowed(e, st, context: 'novel reader: prefetch next chapter');
    }
    return true;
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
