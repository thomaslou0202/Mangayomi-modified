import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_reader_settings_mixin.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/more/providers/incognito_mode_state_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/modules/more/settings/downloads/providers/downloads_state_provider.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/services/download_manager/delete_after_reading.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'reader_controller_provider.g.dart';

@riverpod
class CurrentIndex extends _$CurrentIndex {
  @override
  int build(Chapter chapter) {
    final incognitoMode = ref.watch(incognitoModeStateProvider);
    if (incognitoMode) return 0;
    return ref
        .read(readerControllerProvider(chapter: chapter).notifier)
        .getPageIndex();
  }

  void setCurrentIndex(int currentIndex) {
    state = currentIndex;
  }
}

BoxFit getBoxFit(ScaleType scaleType) {
  return switch (scaleType) {
    ScaleType.fitHeight => BoxFit.fitHeight,
    ScaleType.fitWidth => BoxFit.fitWidth,
    ScaleType.fitScreen => BoxFit.contain,
    ScaleType.originalSize => BoxFit.cover,
    ScaleType.smartFit => BoxFit.contain,
    _ => BoxFit.cover,
  };
}

@riverpod
class ReaderController extends _$ReaderController
    with ChapterControllerMixin, ChapterReaderSettingsMixin {
  @override
  KeepAliveLink build({required Chapter chapter}) {
    _sessionChapter = chapterRepository.resolveForReading(chapter);
    ref.onDispose(chapterRepository.retainForReading(this.chapter));
    _keepAliveLink = ref.keepAlive();
    return _keepAliveLink!;
  }

  Chapter? _sessionChapter;
  @override
  Chapter get chapter => _sessionChapter ?? super.chapter;

  KeepAliveLink? _keepAliveLink;
  KeepAliveLink? get keepAliveLink => _keepAliveLink;

  // Keep incognitoMode as a final field so it is read from Isar only once.
  @override
  final bool incognitoMode = settingsRepository.current.incognitoMode!;

  @override
  ReaderMode get defaultReaderMode => ref.read(defaultReadingModeStateProvider);

  @override
  void onSettingsMutated() => _cachedIsContinuousLike = null;

  // ---------------------------------------------------------------------------
  // Page tracking
  // ---------------------------------------------------------------------------

  int? _cachedPageLength;
  int getCachedPageLength([List fallback = const []]) {
    return _cachedPageLength ??= getPageLength(fallback);
  }

  bool? _cachedIsContinuousLike;
  bool getCachedIsContinuousLike() {
    return _cachedIsContinuousLike ??= getReaderMode().isVerticalContinuous;
  }

  /// The page to reopen [chapter] at: the page number saved on the chapter,
  /// which syncs, so another device resumes there too. Pages used to be kept
  /// in a per-device list in Settings, rewriting the whole Settings row on
  /// page turns; that list is read only for chapters saved before.
  ///
  /// A read chapter resumes too, like in the novel reader: it used to always
  /// reopen at page 1, so 繼續 on a chapter being reread lost the page.
  /// Finishing it again saves "1", so a fully read chapter still starts over.
  int getPageIndex() {
    if (incognitoMode) return 0;
    final page = int.tryParse(chapter.lastPageRead ?? '') ?? 0;
    // "1" is also every chapter's default, so it does not override the list.
    if (page > 1) return page - 1;
    // Read chapters ignored the old list, so its entries for them are stale.
    if (chapter.isRead!) return 0;
    return getIsarSetting().chapterPageIndexList
            ?.where((e) => e.chapterId == chapter.id)
            .firstOrNull
            ?.index ??
        0;
  }

  int getPageLength(List pages) {
    return pages.length;
  }

  /// Where page [pageIndex] (0-based) is in [chapter], for the reader's
  /// [ReaderSession]. The session decides when it is saved: once when the
  /// chapter becomes read, and on leaving. It used to be this controller's
  /// job too (deduplicating page turns, deferring the save), a copy of what
  /// the novel and anime readers each did their own way.
  ReaderPosition pagePosition(
    int pageIndex, [
    List pageUrlsFallback = const [],
  ]) {
    final pageLength = getCachedPageLength(pageUrlsFallback);
    final isRead =
        pageLength > 0 &&
        (getCachedIsContinuousLike()
            ? (pageIndex + 2) >= pageLength - 1
            : (pageIndex + 2) >= pageLength);
    return ReaderPosition(
      done: pageIndex + 1,
      total: pageLength,
      encoded: isRead ? '1' : (pageIndex + 1).toString(),
      isRead: isRead,
    );
  }

  /// Saves [position] (from [pagePosition]) on [chapter]. A chapter already
  /// read keeps its state ([commitProgress] never unmarks it), but its page is
  /// saved so rereading resumes where it was left.
  void savePagePosition(ReaderPosition position) {
    if (incognitoMode || !ref.mounted) return;
    // Page count still unknown: there is no meaningful page to keep.
    if (position.total == 0) return;
    commitProgress(isRead: position.isRead, position: position.encoded);
    _forgetLegacyPage();
  }

  /// Drops [chapter]'s entry from the old per-device page list once its page
  /// is on the chapter, so a stale entry cannot win over page 1 later.
  void _forgetLegacyPage() {
    final id = chapter.id;
    if (!(getIsarSetting().chapterPageIndexList?.any(
          (e) => e.chapterId == id,
        ) ??
        false)) {
      return;
    }
    settingsRepository.updateLocalState(
      (s) => s.chapterPageIndexList = [
        for (final saved
            in s.chapterPageIndexList ?? const <ChapterPageIndex>[])
          if (saved.chapterId != id) saved,
      ],
    );
  }

  @override
  void onChapterRead() {
    if (!ref.read(deleteDownloadAfterReadingStateProvider)) return;
    chapterToDeleteAfterReading(
      getManga().getChapterListForReading(),
      chapter,
      slot: ref.read(deleteAfterReadingSlotStateProvider),
      deleteBookmarked: ref.read(deleteBookmarkedAfterReadingStateProvider),
    )?.deleteDownloadedFiles();
  }
}
