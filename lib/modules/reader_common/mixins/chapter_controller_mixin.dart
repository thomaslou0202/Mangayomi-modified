import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/repositories/history_repository.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';

/// Shared navigation and history logic used by [ReaderController],
/// [NovelReaderController], and [AnimeStreamController].
///
/// Concrete classes must satisfy the single abstract member [chapter].
/// The Riverpod-generated base class already exposes the build parameter as a
/// getter, so no extra boilerplate is needed in normal cases.
///
/// [incognitoMode] and [getIsarSetting] are concrete in the mixin but can be
/// overridden — [ReaderController] overrides [getIsarSetting] to add caching.
mixin ChapterControllerMixin {
  // ---------------------------------------------------------------------------
  // Contract – provided by the Riverpod-generated superclass
  // ---------------------------------------------------------------------------

  /// The current chapter or episode.
  Chapter get chapter;

  /// The notifier's own [Ref].
  Ref get ref;

  // ---------------------------------------------------------------------------
  // Basic helpers
  // ---------------------------------------------------------------------------

  Manga getManga() => chapter.manga.value!;

  // Declared as a getter so concrete classes can override with a `final` field
  // (which is more efficient since incognito status never changes mid-session).
  bool get incognitoMode => settingsRepository.current.incognitoMode!;

  bool get hasNextChapter {
    final idx = getChapterIndex();
    return idx.$1 < getChaptersLength(idx.$2) - 1;
  }

  bool get hasPreviousChapter => getChapterIndex().$1 > 0;

  Settings getIsarSetting() => settingsRepository.current;

  String getMangaName() => getManga().name!;
  String getSourceName() => getManga().source!;
  String getChapterTitle() => chapter.displayName!;

  // ---------------------------------------------------------------------------
  // Chapter / episode navigation
  // ---------------------------------------------------------------------------

  (int, bool) getChapterIndex() => _chapterIndexWithOffset(0);
  Chapter getPrevChapter() => _chapterWithOffset(-1);
  Chapter getNextChapter() => _chapterWithOffset(1);

  /// Finds this [chapter] in either the filtered list or the raw list and
  /// returns [index + offset]. The boolean indicates whether the filtered list
  /// was used (true) or the full list (false).
  (int, bool) _chapterIndexWithOffset(int offset) {
    final manga = getManga();

    int? findIn(List<Chapter> list) {
      for (var i = 0; i < list.length; i++) {
        if (list[i].id == chapter.id) return i + offset;
      }
      return null;
    }

    final index = findIn(manga.getChapterListForReading(current: chapter));
    if (index != null) return (index, true);
    // Fallback to raw list if chapter was filtered out.
    final all = _fallbackChapters();
    return (findIn(all)!, false);
  }

  Chapter _chapterWithOffset(int offset) {
    final idx = _chapterIndexWithOffset(offset);
    final list = idx.$2
        ? getManga().getChapterListForReading(current: chapter)
        : _fallbackChapters();
    if (idx.$1 < 0 || idx.$1 >= list.length) {
      throw RangeError('No chapter at offset $offset from ${chapter.id}');
    }
    return list[idx.$1];
  }

  int getChaptersLength(bool isInFilterList) => isInFilterList
      ? getManga().getChapterListForReading(current: chapter).length
      : _fallbackChapters().length;

  List<Chapter> _fallbackChapters() =>
      getManga().isLinovelib ? [chapter] : getManga().chapters.toList();

  // ---------------------------------------------------------------------------
  // Progress
  // ---------------------------------------------------------------------------

  /// Records progress on [chapter]: the one place manga pages, novel scroll
  /// positions and episode playback positions are saved, so finishing a
  /// chapter does the same in every reader - marking same-numbered duplicates
  /// read (when that setting is on) and updating trackers. Each reader used to
  /// do its own subset: novels updated neither.
  ///
  /// [position] is the reader's own encoding of where it is (a page number, a
  /// scroll fraction, milliseconds). No-op in incognito mode.
  void commitProgress({
    required bool isRead,
    required String position,
    String? duration,
  }) {
    if (incognitoMode) return;
    final current = chapter;
    final newlyRead = isRead && !(current.isRead ?? false);
    final now = DateTime.now().millisecondsSinceEpoch;
    current
      ..isRead = (current.isRead ?? false) || isRead
      ..lastPageRead = position
      ..updatedAt = now;
    if (duration != null) current.duration = duration;
    final duplicates =
        newlyRead && ref.read(autoReadDuplicateChaptersStateProvider)
        ? _unreadDuplicates(now)
        : const <Chapter>[];
    chapterRepository.writeTransactionAsync(() async {
      await chapterRepository.putAsync(current);
      if (duplicates.isNotEmpty) {
        await chapterRepository.putAllAsync(duplicates);
      }
    });
    if (newlyRead) {
      current.updateTrackChapterRead(ref);
      onChapterRead();
    }
  }

  /// Called once when [chapter] becomes read through [commitProgress].
  @protected
  void onChapterRead() {}

  /// Unread chapters carrying [chapter]'s number (another scanlator's copy),
  /// marked read as of [now].
  List<Chapter> _unreadDuplicates(int now) {
    final manga = chapter.manga.value;
    if (manga == null) return const [];
    final recognition = ChapterRecognition();
    final number = recognition.parseChapterNumber(manga.name!, chapter.name!);
    return [
      for (final c in manga.chapters)
        if (c.id != chapter.id &&
            !(c.isRead ?? false) &&
            recognition.parseChapterNumber(manga.name!, c.name!) == number)
          c
            ..isRead = true
            ..lastPageRead = '1'
            ..updatedAt = now,
    ];
  }

  // ---------------------------------------------------------------------------
  // History
  // ---------------------------------------------------------------------------

  /// Writes a history entry for the current chapter/episode and bumps the
  /// parent manga/anime's [lastRead] timestamp.
  ///
  /// [elapsedSeconds] accumulates watch/reading time; pass 0 to skip that
  /// field (the caller is responsible for tracking wall-clock deltas).
  /// [timeOnly] only adds the time, leaving the entry on its chapter.
  Future<void> setHistoryUpdate({
    int elapsedSeconds = 0,
    bool timeOnly = false,
  }) async {
    if (incognitoMode) return;
    if (timeOnly) return _addReadingTime(elapsedSeconds);
    // Final history saving may outlive provider disposal (it awaits two writes).
    final release = chapterRepository.retainForReading(chapter);
    try {
      final manga = getManga();

      final m = chapter.manga.value!;
      m.lastRead = DateTime.now().millisecondsSinceEpoch;
      await mangaRepository.save(m);

      final isEmpty = historyRepository.isEmptyForManga(manga.id);

      final History history;
      if (isEmpty) {
        history = History(
          mangaId: manga.id,
          date: DateTime.now().millisecondsSinceEpoch.toString(),
          itemType: manga.itemType,
          chapterId: chapter.id,
        )..chapter.value = chapter;
      } else {
        history = historyRepository.findFirstByMangaId(manga.id)!
          ..chapterId = chapter.id
          ..chapter.value = chapter
          ..date = DateTime.now().millisecondsSinceEpoch.toString();
      }

      if (elapsedSeconds > 0) {
        history.readingTimeSeconds =
            (history.readingTimeSeconds ?? 0) + elapsedSeconds;
      }
      await historyRepository.save(history);
    } finally {
      release();
    }
  }

  Future<void> _addReadingTime(int elapsedSeconds) async {
    if (elapsedSeconds <= 0) return;
    final history = historyRepository.findFirstByMangaId(getManga().id);
    // No entry means the history was cleared while reading: nothing to add to.
    if (history == null) return;
    history.readingTimeSeconds =
        (history.readingTimeSeconds ?? 0) + elapsedSeconds;
    await historyRepository.save(history);
  }
}
