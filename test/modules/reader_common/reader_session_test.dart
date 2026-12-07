import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/reader_common/reader_chapter_navigation.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';

/// A reader with chapters 1..[count] in reading order, recording what the
/// session asks of it.
class FakeHost extends ReaderSessionHost {
  FakeHost({int count = 3})
    : chapters = [
        for (var i = 1; i <= count; i++)
          Chapter(id: i, mangaId: 1, name: 'Chapter $i'),
      ];

  final List<Chapter> chapters;
  final commits = <(int?, ReaderPosition)>[];
  final history = <(int?, int)>[];
  final timeOnlyWrites = <int?>[];
  final opened = <(int?, bool)>[];
  final preloaded = <int?>[];
  final toolbar = <bool>[];

  bool allowPreload = true;
  bool preloadResult = true;
  Object? openError;
  Completer<void>? historyGate;

  int _index(Chapter c) => chapters.indexWhere((e) => e.id == c.id);

  @override
  bool hasNextChapter(Chapter from) => _index(from) < chapters.length - 1;
  @override
  bool hasPreviousChapter(Chapter from) => _index(from) > 0;
  @override
  Chapter nextChapter(Chapter from) => chapters[_index(from) + 1];
  @override
  Chapter previousChapter(Chapter from) => chapters[_index(from) - 1];

  @override
  void commitProgress(Chapter chapter, ReaderPosition position) =>
      commits.add((chapter.id, position));

  @override
  Future<void> writeHistory(
    Chapter chapter, {
    required int elapsedSeconds,
    bool timeOnly = false,
  }) async {
    final gate = historyGate;
    if (gate != null) await gate.future;
    history.add((chapter.id, elapsedSeconds));
    if (timeOnly) timeOnlyWrites.add(chapter.id);
  }

  @override
  void openChapter(Chapter target, {required bool fromEnd}) {
    if (openError != null) throw openError!;
    opened.add((target.id, fromEnd));
  }

  @override
  Future<bool> preloadAllowed() async => allowPreload;

  @override
  Future<bool> preloadChapter(Chapter next) async {
    preloaded.add(next.id);
    return preloadResult;
  }

  @override
  void onToolbarVisibilityChanged(bool visible) => toolbar.add(visible);
}

ReaderPosition page(int number, int of, {bool isRead = false}) =>
    ReaderPosition(done: number, total: of, encoded: '$number', isRead: isRead);

void main() {
  late FakeHost host;
  late DateTime now;
  late List<String> errors;

  ReaderSession session({int chapter = 1}) => ReaderSession(
    host: host,
    chapter: host.chapters[chapter - 1],
    clock: () => now,
    onError: (e, _, context) => errors.add('$context: $e'),
  );

  setUp(() {
    host = FakeHost();
    now = DateTime(2026, 1, 1, 12);
    errors = [];
  });

  tearDown(ReaderChapterNavigation.reset);

  group('position', () {
    test('page turns are remembered but not saved', () async {
      final s = session();
      await s.updatePosition(page(2, 20));
      await s.updatePosition(page(3, 20));
      expect(s.position!.encoded, '3');
      expect(host.commits, isEmpty);
    });

    test('a position that finishes the chapter is saved once', () async {
      final s = session();
      await s.updatePosition(page(19, 20, isRead: true));
      await s.updatePosition(page(20, 20, isRead: true));
      expect(host.commits.map((c) => c.$2.encoded), ['19']);
      expect(host.commits.single.$1, 1);
    });

    test('saving writes the position, but not the same one twice', () async {
      final s = session();
      await s.updatePosition(page(5, 20), save: true);
      await s.updatePosition(page(5, 20), save: true);
      await s.updatePosition(page(6, 20), save: true);
      expect(host.commits.map((c) => c.$2.encoded), ['5', '6']);
    });

    test('a failing save is reported, not thrown', () async {
      final failing = _ThrowingCommitHost();
      final s = ReaderSession(
        host: failing,
        chapter: failing.chapters.first,
        onError: (e, _, context) => errors.add(context),
      );
      await s.updatePosition(page(1, 2), save: true);
      expect(errors, ['save position']);
    });
  });

  group('history', () {
    test('opening writes the entry with no reading time', () async {
      await session().start();
      expect(host.history, [(1, 0)]);
    });

    test('closing saves the last position and the time read', () async {
      final s = session();
      await s.start();
      await s.updatePosition(page(7, 20));
      now = now.add(const Duration(minutes: 2));
      await s.close();
      expect(host.commits.single.$2.encoded, '7');
      expect(host.history, [(1, 0), (1, 120)]);
      expect(s.isClosed, isTrue);
    });

    test('time in the background does not count', () async {
      final s = session();
      await s.start();
      now = now.add(const Duration(seconds: 30));
      s.pause();
      now = now.add(const Duration(hours: 1));
      s.resume();
      now = now.add(const Duration(seconds: 15));
      expect(s.readingTime, const Duration(seconds: 45));
      await s.close();
      expect(host.history.last, (1, 45));
    });

    test('flushing writes the time so far and starts counting again', () async {
      final s = session();
      await s.start();
      now = now.add(const Duration(seconds: 40));
      await s.flushHistory();
      now = now.add(const Duration(seconds: 5));
      await s.close();
      expect(host.history, [(1, 0), (1, 40), (1, 5)]);
    });

    test('writes run one at a time, in order', () async {
      host.historyGate = Completer();
      final s = session();
      unawaited(s.start());
      now = now.add(const Duration(seconds: 10));
      final closed = s.close();
      await Future<void>.delayed(Duration.zero);
      expect(host.history, isEmpty);
      host.historyGate!.complete();
      await closed;
      expect(host.history, [(1, 0), (1, 10)]);
    });

    test('a failed write is reported and later writes still run', () async {
      final failing = _ThrowingHistoryHost();
      final s = ReaderSession(
        host: failing,
        chapter: failing.chapters.first,
        onError: (e, _, context) => errors.add(context),
      );
      await s.start();
      await s.close();
      expect(errors, ['history', 'history']);
      expect(failing.calls, 2);
    });

    test('closing for another chapter only adds the time', () async {
      // The replacing reader opened its chapter's entry first; writing this
      // chapter as the latest read would move the entry back to it.
      final s = session();
      await s.start();
      now = now.add(const Duration(seconds: 20));
      await s.close(replaced: true);
      expect(host.history, [(1, 0), (1, 20)]);
      expect(host.timeOnlyWrites, [1]);
    });

    test('closing twice writes once', () async {
      final s = session();
      await s.close();
      await s.close();
      expect(host.history, [(1, 0)]);
    });
  });

  group('fetching the next chapter ahead', () {
    test('starts at 70% of the chapter, once', () async {
      final s = session();
      await s.updatePosition(page(13, 20));
      expect(host.preloaded, isEmpty);
      await s.updatePosition(page(14, 20));
      await s.updatePosition(page(15, 20));
      expect(host.preloaded, [2]);
    });

    test('not on the last chapter', () async {
      await session(chapter: 3).updatePosition(page(20, 20));
      expect(host.preloaded, isEmpty);
    });

    test('not when the connection does not allow it', () async {
      host.allowPreload = false;
      await session().updatePosition(page(20, 20));
      expect(host.preloaded, isEmpty);
    });

    test('asks again while the reader cannot fetch it yet', () async {
      host.preloadResult = false;
      final s = session();
      await s.updatePosition(page(14, 20));
      host.preloadResult = true;
      await s.updatePosition(page(15, 20));
      await s.updatePosition(page(16, 20));
      expect(host.preloaded, [2, 2]);
    });

    test('a failed fetch is reported, not thrown', () async {
      final failing = _ThrowingPreloadHost();
      final s = ReaderSession(
        host: failing,
        chapter: failing.chapters.first,
        onError: (e, _, context) => errors.add(context),
      );
      await s.updatePosition(page(20, 20));
      expect(errors, ['preload next chapter']);
    });

    test('never before the chapter has a length', () async {
      await session().updatePosition(page(0, 0));
      expect(host.preloaded, isEmpty);
    });
  });

  group('previous / next chapter', () {
    test('opens the neighbouring chapter and flags the switch', () {
      final s = session(chapter: 2);
      expect(s.goToNextChapter(), isTrue);
      expect(host.opened, [(3, false)]);
      expect(ReaderChapterNavigation.consume(), isTrue);
      expect(s.goToPreviousChapter(fromEnd: true), isTrue);
      expect(host.opened.last, (1, true));
    });

    test('does nothing past either end', () {
      expect(session(chapter: 1).goToPreviousChapter(), isFalse);
      expect(session(chapter: 3).goToNextChapter(), isFalse);
      expect(host.opened, isEmpty);
      expect(ReaderChapterNavigation.isNavigatingToChapter, isFalse);
    });

    test('a failed switch clears the flag again', () {
      host.openError = StateError('no navigator');
      expect(() => session().goToNextChapter(), throwsStateError);
      expect(ReaderChapterNavigation.isNavigatingToChapter, isFalse);
    });

    test('continuing in place moves position and history along', () async {
      final s = session();
      await s.start();
      await s.updatePosition(page(18, 20));
      now = now.add(const Duration(seconds: 90));
      await s.continueInto(host.chapters[1]);
      expect(s.chapter.id, 2);
      expect(s.position, isNull);
      expect(host.commits.single.$1, 1);
      expect(host.history, [(1, 0), (1, 90), (2, 0)]);

      // The new chapter is saved and fetched ahead on its own.
      await s.updatePosition(page(20, 20, isRead: true));
      expect(host.commits.last.$1, 2);
      expect(host.preloaded, [2, 3]);
    });

    test('continuing into the same chapter changes nothing', () async {
      final s = session();
      await s.continueInto(host.chapters.first);
      expect(host.history, isEmpty);
    });
  });

  group('toolbars', () {
    test('hidden at first and toggled by a tap', () {
      final s = session();
      expect(s.isToolbarVisible, isFalse);
      s.toggleToolbar();
      expect(s.isToolbarVisible, isTrue);
      s.toggleToolbar();
      expect(host.toolbar, [true, false]);
    });

    test('notifies listeners and the host only on a change', () {
      final s = session();
      var notified = 0;
      s.toolbarVisible.addListener(() => notified++);
      s.hideToolbar();
      s.showToolbar();
      s.showToolbar();
      expect(notified, 1);
      expect(host.toolbar, [true]);
    });

    test('can start shown', () {
      final s = ReaderSession(
        host: host,
        chapter: host.chapters.first,
        toolbarVisible: true,
      );
      expect(s.isToolbarVisible, isTrue);
    });

    test('ignored after closing', () async {
      final s = session();
      await s.close();
      s.showToolbar();
      expect(host.toolbar, isEmpty);
      expect(s.goToNextChapter(), isFalse);
    });
  });
}

class _ThrowingCommitHost extends FakeHost {
  @override
  void commitProgress(Chapter chapter, ReaderPosition position) =>
      throw StateError('database closed');
}

class _ThrowingHistoryHost extends FakeHost {
  int calls = 0;
  @override
  Future<void> writeHistory(
    Chapter chapter, {
    required int elapsedSeconds,
    bool timeOnly = false,
  }) async {
    calls++;
    throw StateError('database closed');
  }
}

class _ThrowingPreloadHost extends FakeHost {
  @override
  Future<bool> preloadChapter(Chapter next) async =>
      throw StateError('source offline');
}
