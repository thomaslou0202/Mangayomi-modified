import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/reader_common/reader_chapter_navigation.dart';
import 'package:mangayomi/modules/reader_common/utils/next_chapter_preload.dart';
import 'package:mangayomi/utils/log/report_swallowed.dart';

/// Where a reader is inside the current chapter.
///
/// Each reader measures progress in its own unit (a page, scrolled pixels,
/// playback milliseconds), so the session only needs [done] of [total] to
/// decide when to fetch ahead, and the [encoded] form the reader saves on the
/// chapter (`Chapter.lastPageRead`). Whether that counts as read stays the
/// reader's call: the manga, novel and anime readers use different rules.
@immutable
class ReaderPosition {
  const ReaderPosition({
    required this.done,
    required this.total,
    required this.encoded,
    this.isRead = false,
    this.duration,
  });

  /// How far into the chapter the reader is, in the reader's own unit.
  final num done;

  /// The chapter's length in the same unit; 0 while it is still unknown.
  final num total;

  /// What is saved as the chapter's position.
  final String encoded;

  /// Whether this position finishes the chapter.
  final bool isRead;

  /// The episode length an anime player saves alongside the position.
  final String? duration;

  bool _sameProgressAs(ReaderPosition other) =>
      encoded == other.encoded &&
      isRead == other.isRead &&
      duration == other.duration;

  @override
  String toString() =>
      'ReaderPosition($done/$total, "$encoded", read: $isRead)';
}

/// What a [ReaderSession] needs from the reader it runs in.
///
/// Every chapter-specific call takes the chapter it is about, because a
/// session can move to another chapter in place (the continuous novel mode)
/// and each chapter has its own controller. Kept free of Riverpod and Isar so
/// the session is unit-testable; the readers adapt their controllers
/// (`ChapterControllerMixin`) to it.
abstract class ReaderSessionHost {
  bool hasNextChapter(Chapter from);
  bool hasPreviousChapter(Chapter from);
  Chapter nextChapter(Chapter from);
  Chapter previousChapter(Chapter from);

  /// Saves [position] on [chapter], e.g. through `commitProgress`.
  void commitProgress(Chapter chapter, ReaderPosition position);

  /// Writes the history entry for [chapter], adding [elapsedSeconds] of
  /// reading time, e.g. through `setHistoryUpdate`. [timeOnly] adds the time
  /// but leaves the entry on the chapter it shows.
  Future<void> writeHistory(
    Chapter chapter, {
    required int elapsedSeconds,
    bool timeOnly = false,
  });

  /// Replaces the reader with one for [target] (`pushReplacement`).
  void openChapter(Chapter target, {required bool fromEnd});

  /// Whether fetching ahead may use the current connection.
  Future<bool> preloadAllowed() => nextChapterPreloadAllowed();

  /// Fetches [next] ahead. Returns false when it cannot be done yet (e.g. the
  /// page list is still loading), so the session asks again on the next
  /// position update. Readers that do not fetch ahead keep this default.
  Future<bool> preloadChapter(Chapter next) async => true;

  /// The toolbars were shown or hidden: the place to apply the system UI that
  /// goes with it (immersive mode while reading fullscreen).
  void onToolbarVisibilityChanged(bool visible) {}
}

/// One reading session of the manga, novel or anime reader: the current
/// chapter and position, the history entry and reading time, fetching the
/// next chapter ahead, moving to the previous or next chapter, and whether
/// the toolbars are shown.
///
/// The three readers each kept their own copy of this, so a fix (the chapter
/// switch flag, the 70% preload, serialising history writes) had to be made
/// three times and the copies drifted apart: only the manga reader reset the
/// chapter switch flag when the replacement failed, only the novel reader
/// serialised its history writes.
class ReaderSession {
  ReaderSession({
    required this._host,
    required this._chapter,
    bool toolbarVisible = false,
    DateTime Function()? clock,
    void Function(Object error, StackTrace stack, String context)? onError,
  }) : _clock = clock ?? DateTime.now,
       _onError = onError ?? _reportError,
       _toolbarVisible = ValueNotifier(toolbarVisible);

  final ReaderSessionHost _host;
  final DateTime Function() _clock;
  final void Function(Object, StackTrace, String) _onError;

  static void _reportError(Object error, StackTrace stack, String context) =>
      reportSwallowed(error, stack, context: 'reader session: $context');

  // ---------------------------------------------------------------------------
  // Current chapter and position
  // ---------------------------------------------------------------------------

  Chapter _chapter;

  /// The chapter being read.
  Chapter get chapter => _chapter;

  ReaderPosition? _position;

  /// The latest position reported through [updatePosition], if any.
  ReaderPosition? get position => _position;

  ReaderPosition? _lastCommitted;
  bool _readCommitted = false;

  bool _closed = false;
  bool get isClosed => _closed;

  /// Records [position] and saves it when it finishes the chapter or [save]
  /// is set (leaving the reader, switching chapters).
  ///
  /// Ordinary updates arrive on every page turn or scroll frame, so they only
  /// save once the chapter becomes read, and only once: rewriting the chapter
  /// on each frame floods the database write queue. Also fetches the next
  /// chapter ahead when due; the returned future completes after that check.
  Future<void> updatePosition(ReaderPosition position, {bool save = false}) {
    if (_closed) return Future.value();
    _position = position;
    _commit(position, save: save);
    return _preloadNextIfDue(position);
  }

  void _commit(ReaderPosition position, {required bool save}) {
    final last = _lastCommitted;
    if (save) {
      if (last != null && last._sameProgressAs(position)) return;
    } else if (!position.isRead || _readCommitted) {
      return;
    }
    _lastCommitted = position;
    if (position.isRead) _readCommitted = true;
    try {
      _host.commitProgress(_chapter, position);
    } catch (e, st) {
      _onError(e, st, 'save position');
    }
  }

  // ---------------------------------------------------------------------------
  // History and reading time
  // ---------------------------------------------------------------------------

  DateTime? _activeSince;
  Duration _readingTime = Duration.zero;
  Future<void> _pendingHistory = Future.value();

  /// Reading time on [chapter] since it was opened or last written to
  /// history, excluding paused time.
  Duration get readingTime {
    final since = _activeSince;
    return since == null
        ? _readingTime
        : _readingTime + _clock().difference(since);
  }

  /// Opens the session: starts the reading clock and writes the history
  /// entry, so the chapter shows in history while it is being read.
  Future<void> start() {
    if (_closed) return _pendingHistory;
    resume();
    return _queueHistory(_chapter, 0);
  }

  /// Stops the reading clock, e.g. while the app is in the background.
  void pause() {
    final since = _activeSince;
    if (since == null) return;
    _readingTime += _clock().difference(since);
    _activeSince = null;
  }

  /// Restarts the reading clock after [pause].
  void resume() {
    if (_closed) return;
    _activeSince ??= _clock();
  }

  /// Writes the reading time so far to [chapter]'s history entry and restarts
  /// the count.
  Future<void> flushHistory() {
    final seconds = _takeReadingTime();
    return _queueHistory(_chapter, seconds);
  }

  int _takeReadingTime() {
    final seconds = readingTime.inSeconds;
    _readingTime = Duration.zero;
    if (_activeSince != null) _activeSince = _clock();
    return seconds;
  }

  /// History writes run one after another: each reads the entry and writes it
  /// back, so two at once (leaving one chapter while entering the next) could
  /// lose reading time or leave the older chapter as the latest read.
  Future<void> _queueHistory(
    Chapter chapter,
    int elapsedSeconds, {
    bool timeOnly = false,
  }) {
    return _pendingHistory = _pendingHistory
        .then(
          (_) => _host.writeHistory(
            chapter,
            elapsedSeconds: elapsedSeconds,
            timeOnly: timeOnly,
          ),
        )
        .catchError((Object e, StackTrace st) => _onError(e, st, 'history'));
  }

  // ---------------------------------------------------------------------------
  // Fetching the next chapter ahead
  // ---------------------------------------------------------------------------

  int? _preloadedFor;

  Future<void> _preloadNextIfDue(ReaderPosition position) async {
    final current = _chapter;
    if (!nextChapterPreloadDue(position.done, position.total) ||
        _preloadedFor == current.id) {
      return;
    }
    // Claimed before the awaits below so the following updates, which come
    // on every frame, do not start a second fetch.
    _preloadedFor = current.id;
    try {
      if (!_host.hasNextChapter(current)) return;
      final next = _host.nextChapter(current);
      if (!await _host.preloadAllowed() || _closed) return;
      final done = await _host.preloadChapter(next);
      if (!done && _preloadedFor == current.id) _preloadedFor = null;
    } catch (e, st) {
      _onError(e, st, 'preload next chapter');
    }
  }

  // ---------------------------------------------------------------------------
  // Previous / next chapter
  // ---------------------------------------------------------------------------

  bool get hasNextChapter => _host.hasNextChapter(_chapter);
  bool get hasPreviousChapter => _host.hasPreviousChapter(_chapter);

  /// Replaces the reader with the next chapter. Returns false, doing nothing,
  /// on the last chapter.
  bool goToNextChapter({bool fromEnd = false}) =>
      _goToChapter(next: true, fromEnd: fromEnd);

  /// Replaces the reader with the previous chapter. Returns false, doing
  /// nothing, on the first chapter. [fromEnd] opens it at its last page.
  bool goToPreviousChapter({bool fromEnd = false}) =>
      _goToChapter(next: false, fromEnd: fromEnd);

  bool _goToChapter({required bool next, required bool fromEnd}) {
    if (_closed) return false;
    if (next ? !hasNextChapter : !hasPreviousChapter) return false;
    final target = next
        ? _host.nextChapter(_chapter)
        : _host.previousChapter(_chapter);
    // Tells the disposing reader to leave fullscreen to its replacement.
    ReaderChapterNavigation.markNavigatingToChapter();
    try {
      _host.openChapter(target, fromEnd: fromEnd);
    } catch (_) {
      // A failed replacement never disposes this reader, which is what
      // would clear the flag; left set, it would keep the next real close
      // from restoring the system UI.
      ReaderChapterNavigation.reset();
      rethrow;
    }
    return true;
  }

  /// Moves the session to [next] without replacing the reader (the
  /// continuous novel mode scrolling into another chapter): saves the
  /// position on the chapter being left, writes its reading time, and opens
  /// [next]'s history entry.
  Future<void> continueInto(Chapter next) {
    if (_closed || next.id == _chapter.id) return _pendingHistory;
    final position = _position;
    if (position != null) _commit(position, save: true);
    _queueHistory(_chapter, _takeReadingTime());
    _chapter = next;
    _position = null;
    _lastCommitted = null;
    _readCommitted = false;
    return _queueHistory(next, 0);
  }

  // ---------------------------------------------------------------------------
  // Toolbars
  // ---------------------------------------------------------------------------

  final ValueNotifier<bool> _toolbarVisible;

  /// Whether the reader's top and bottom bars are shown.
  ValueListenable<bool> get toolbarVisible => _toolbarVisible;

  bool get isToolbarVisible => _toolbarVisible.value;

  void setToolbarVisible(bool visible) {
    if (_closed || _toolbarVisible.value == visible) return;
    _toolbarVisible.value = visible;
    _host.onToolbarVisibilityChanged(visible);
  }

  void toggleToolbar() => setToolbarVisible(!_toolbarVisible.value);

  void hideToolbar() => setToolbarVisible(false);

  void showToolbar() => setToolbarVisible(true);

  // ---------------------------------------------------------------------------
  // Closing
  // ---------------------------------------------------------------------------

  /// Ends the session when the reader closes or is replaced: saves the last
  /// position, writes the reading time to history and releases the toolbar
  /// notifier. The returned future completes once every history write is
  /// done; the reader does not have to wait for it.
  ///
  /// [replaced] says another chapter's reader took this one's place. That
  /// reader is built before this one is disposed, so its session has already
  /// moved the history entry to its chapter; writing this chapter there again
  /// put the entry back on the chapter just left. Only the time is added then.
  Future<void> close({bool replaced = false}) {
    if (_closed) return _pendingHistory;
    final position = _position;
    if (position != null) _commit(position, save: true);
    pause();
    final seconds = _takeReadingTime();
    _closed = true;
    _toolbarVisible.dispose();
    return _queueHistory(_chapter, seconds, timeOnly: replaced);
  }
}
