import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/novel/novel_reader_controller_provider.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/modules/novel/widgets/novel_html_content.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:shiori/shiori.dart';

/// Encapsulates discrete-page/double-page spread pagination caching,
/// mode-transition progress preservation, and Text-to-Speech (TTS)
/// synchronization for the Novel Reader.
mixin NovelPaginationAndTtsMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  // ── Host State Contract ───────────────────────────────────────────────────
  Chapter get chapter;
  EpubNovel? get epubBook;
  NovelReaderController get readerController;
  ScrollController get scrollController;
  StreamController<double> get rebuildDetail;
  double get offset;
  set offset(double value);
  double get maxOffset;
  set maxOffset(double value);
  bool get scrolled;
  set scrolled(bool value);
  bool get scrollRestoreScheduled;
  set scrollRestoreScheduled(bool value);

  /// Reports the reading position to the reader's session.
  void reportNovelPosition(double offset, double maxOffset, {bool save});

  // ── Pagination State ──────────────────────────────────────────────────────
  PageMode? lastEffectivePageMode;
  ReaderMode? lastReaderMode;
  late final PageController spreadController = PageController();
  int currentSpreadIndex = 0;
  NovelPaginationResult? cachedPagination;
  String? _cachedPaginationHtml;
  double? _cachedPaginationWidth;
  double? _cachedPaginationHeight;
  int? _cachedPaginationFontSize;
  double? _cachedPaginationLineHeight;
  int? _cachedPaginationPadding;
  String? _cachedPaginationFontFamily;
  bool? _cachedPaginationRemoveExtraSpacing;
  TextAlign? _cachedPaginationTextAlign;

  // ── TTS State ─────────────────────────────────────────────────────────────
  bool get ttsSupported => !Platform.isLinux;
  bool showTts = false;
  String? currentHtmlContent;

  /// How long the current chapter takes to read, worked out once when its
  /// text arrives, for the time left beside the progress slider.
  double? chapterMinutes;
  final ValueNotifier<({int paragraph, int wordStart, int wordEnd})>
  ttsProgress = ValueNotifier((paragraph: -1, wordStart: -1, wordEnd: -1));
  int ttsTotalBlocks = 0;
  StreamSubscription<int>? _ttsIndexSub;
  StreamSubscription<TtsState>? _ttsStateSub;
  StreamSubscription<TtsWordProgress>? _ttsWordSub;

  void initTtsSubscriptions() {
    _ttsIndexSub = NovelTtsService.instance.paragraphIndexStream.listen((i) {
      ttsProgress.value = (paragraph: i, wordStart: -1, wordEnd: -1);
      scrollToTtsParagraph(i);
      if (lastEffectivePageMode == PageMode.doublePage &&
          cachedPagination != null) {
        final targetSpread = cachedPagination!.spreadForBlock(i);
        if (spreadController.hasClients && targetSpread != currentSpreadIndex) {
          currentSpreadIndex = targetSpread;
          spreadController.animateToPage(
            targetSpread,
            duration: ShioriMotion.enter,
            curve: Curves.easeInOut,
          );
        }
      }
    });
    _ttsStateSub = NovelTtsService.instance.stateStream.listen((s) {
      if (s == TtsState.stopped) {
        ttsProgress.value = (paragraph: -1, wordStart: -1, wordEnd: -1);
      }
    });
    _ttsWordSub = NovelTtsService.instance.wordProgressStream.listen((wp) {
      ttsProgress.value = (
        paragraph: wp.paragraphIndex,
        wordStart: wp.startOffset,
        wordEnd: wp.endOffset,
      );
    });
  }

  int ttsStartIndex(
    int paragraphCount, {
    required bool continuous,
    required bool doublePage,
  }) => ttsStartParagraph(
    paragraphCount,
    pagination: continuous ? null : cachedPagination,
    page: doublePage ? currentSpreadIndex * 2 : currentSpreadIndex,
    progress: maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0,
  );

  void updatePaginatedOffsetBeforeDispose(ReaderMode readerMode) {
    if (!readerMode.isContinuous &&
        cachedPagination != null &&
        cachedPagination!.pageCount > 0) {
      final progress = lastEffectivePageMode == PageMode.doublePage
          ? cachedPagination!.progressForSpread(currentSpreadIndex)
          : cachedPagination!.progressForPage(currentSpreadIndex);
      offset = progress * (maxOffset > 0 ? maxOffset : 100);
      maxOffset = (maxOffset > 0 ? maxOffset : 100);
    }
  }

  void disposePaginationAndTts() {
    spreadController.dispose();
    _ttsIndexSub?.cancel();
    _ttsStateSub?.cancel();
    _ttsWordSub?.cancel();
    ttsProgress.dispose();
    NovelTtsService.instance.stop();
  }

  void scrollToTtsParagraph(int index) {
    if (!scrollController.hasClients || ttsTotalBlocks <= 0) return;
    final maxScroll = scrollController.position.maxScrollExtent;
    final targetOffset = (index / ttsTotalBlocks) * maxScroll;
    scrollController.animateTo(
      targetOffset.clamp(0.0, maxScroll),
      duration: ShioriMotion.enter,
      curve: Curves.easeInOut,
    );
  }

  void syncPaginationModeTransition({
    required PageMode effectivePageMode,
    required ReaderMode readerMode,
    required ValueNotifier<bool> autoScroll,
    required VoidCallback stopAutoScroll,
    required VoidCallback startAutoScroll,
  }) {
    final prevEffectiveMode = lastEffectivePageMode ?? effectivePageMode;
    final prevReaderMode = lastReaderMode ?? readerMode;
    if (prevEffectiveMode != effectivePageMode ||
        prevReaderMode != readerMode) {
      if (!readerMode.isContinuous) {
        autoScroll.value = false;
        stopAutoScroll();
        final double progress;
        if (prevReaderMode.isContinuous) {
          progress = maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0;
        } else if (cachedPagination != null &&
            cachedPagination!.pageCount > 0) {
          progress = prevEffectiveMode == PageMode.doublePage
              ? cachedPagination!.progressForSpread(currentSpreadIndex)
              : cachedPagination!.progressForPage(currentSpreadIndex);
        } else {
          progress = maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0;
        }
        cachedPagination = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (cachedPagination != null && spreadController.hasClients) {
            final targetSpread = effectivePageMode == PageMode.doublePage
                ? cachedPagination!.spreadForProgress(progress)
                : cachedPagination!.pageForProgress(progress);
            currentSpreadIndex = targetSpread;
            spreadController.jumpToPage(targetSpread);
          }
        });
      } else {
        final progress =
            cachedPagination != null && cachedPagination!.pageCount > 0
            ? (prevEffectiveMode == PageMode.doublePage
                  ? cachedPagination!.progressForSpread(currentSpreadIndex)
                  : cachedPagination!.progressForPage(currentSpreadIndex))
            : (maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (scrollController.hasClients) {
            final targetOffset =
                progress * scrollController.position.maxScrollExtent;
            scrollController.jumpTo(targetOffset);
            if (autoScroll.value) {
              startAutoScroll();
            }
          }
        });
      }
      lastEffectivePageMode = effectivePageMode;
      lastReaderMode = readerMode;
    }
  }

  Widget buildPaginatedSpreadView({
    required PageMode effectivePageMode,
    required String htmlData,
    required int fontSize,
    required double lineHeight,
    required int padding,
    required String? fontFamily,
    required bool removeExtraSpacing,
    required TextAlign textAlignEnum,
    required Color parsedTextColor,
    required Color parsedBackgroundColor,
    required ({int paragraph, int wordStart, int wordEnd}) tts,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDouble = effectivePageMode == PageMode.doublePage;
        final singlePageWidth = isDouble
            ? (constraints.maxWidth - 1.0) / 2
            : constraints.maxWidth;
        final pageHeight = constraints.maxHeight;

        if (cachedPagination == null ||
            _cachedPaginationWidth != singlePageWidth ||
            _cachedPaginationHeight != pageHeight ||
            _cachedPaginationFontSize != fontSize ||
            _cachedPaginationLineHeight != lineHeight ||
            _cachedPaginationPadding != padding ||
            _cachedPaginationHtml != htmlData ||
            _cachedPaginationFontFamily != fontFamily ||
            _cachedPaginationRemoveExtraSpacing != removeExtraSpacing ||
            _cachedPaginationTextAlign != textAlignEnum) {
          cachedPagination = NovelPaginator.paginate(
            htmlContent: htmlData,
            pageWidth: singlePageWidth,
            pageHeight: pageHeight,
            fontSize: fontSize.toDouble(),
            lineHeight: lineHeight,
            padding: padding.toDouble(),
            fontFamily: fontFamily,
            removeExtraSpacing: removeExtraSpacing,
            textAlign: textAlignEnum,
          );
          _cachedPaginationWidth = singlePageWidth;
          _cachedPaginationHeight = pageHeight;
          _cachedPaginationFontSize = fontSize;
          _cachedPaginationLineHeight = lineHeight;
          _cachedPaginationPadding = padding;
          _cachedPaginationHtml = htmlData;
          _cachedPaginationFontFamily = fontFamily;
          _cachedPaginationRemoveExtraSpacing = removeExtraSpacing;
          _cachedPaginationTextAlign = textAlignEnum;
        }

        if (!scrollRestoreScheduled) {
          scrollRestoreScheduled = true;
          final progress = double.tryParse(chapter.lastPageRead ?? '') ?? 0.0;
          final targetIndex = isDouble
              ? cachedPagination!.spreadForProgress(progress)
              : cachedPagination!.pageForProgress(progress);
          currentSpreadIndex = targetIndex;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (spreadController.hasClients) {
              spreadController.jumpToPage(targetIndex);
              scrolled = true;
            }
          });
        }

        final pagination = cachedPagination!;
        final totalCount = isDouble
            ? pagination.spreadCount
            : pagination.pageCount;

        return Container(
          color: parsedBackgroundColor,
          child: PageView.builder(
            controller: spreadController,
            // Keeps the page on each side built: a page is laid out from its
            // HTML when it is created, and creating the next one on the
            // first frames of a swipe made the page stall before it moved.
            allowImplicitScrolling: true,
            itemCount: totalCount,
            onPageChanged: (pageIndex) {
              currentSpreadIndex = pageIndex;
              final progress = isDouble
                  ? pagination.progressForSpread(pageIndex)
                  : pagination.progressForPage(pageIndex);
              offset = progress * (maxOffset > 0 ? maxOffset : 100);
              maxOffset = (maxOffset > 0 ? maxOffset : 100);
              reportNovelPosition(offset, maxOffset, save: true);
              rebuildDetail.add(offset);
            },
            itemBuilder: (context, index) {
              if (isDouble) {
                final leftHtml = pagination.leftPageForSpread(index);
                final rightHtml = pagination.rightPageForSpread(index);

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ClipRect(
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: NovelHtmlContent(
                            chapter: chapter,
                            htmlData: leftHtml,
                            fontFamily: fontFamily,
                            fontSize: fontSize,
                            lineHeight: lineHeight,
                            padding: padding,
                            textAlign: textAlignEnum,
                            removeExtraSpacing: removeExtraSpacing,
                            textColor: parsedTextColor,
                            backgroundColor: parsedBackgroundColor,
                            showTts: showTts,
                            tts: tts,
                            epubBook: epubBook,
                          ),
                        ),
                      ),
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 0.5,
                      color: context.shiori.color.hairline,
                    ),
                    Expanded(
                      child: rightHtml != null
                          ? ClipRect(
                              child: SingleChildScrollView(
                                physics: const NeverScrollableScrollPhysics(),
                                child: NovelHtmlContent(
                                  chapter: chapter,
                                  htmlData: rightHtml,
                                  fontFamily: fontFamily,
                                  fontSize: fontSize,
                                  lineHeight: lineHeight,
                                  padding: padding,
                                  textAlign: textAlignEnum,
                                  removeExtraSpacing: removeExtraSpacing,
                                  textColor: parsedTextColor,
                                  backgroundColor: parsedBackgroundColor,
                                  showTts: showTts,
                                  tts: tts,
                                  epubBook: epubBook,
                                ),
                              ),
                            )
                          : Container(color: parsedBackgroundColor),
                    ),
                  ],
                );
              } else {
                final pageHtml = pagination.pageForIndex(index);
                return ClipRect(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: NovelHtmlContent(
                      chapter: chapter,
                      htmlData: pageHtml,
                      fontFamily: fontFamily,
                      fontSize: fontSize,
                      lineHeight: lineHeight,
                      padding: padding,
                      textAlign: textAlignEnum,
                      removeExtraSpacing: removeExtraSpacing,
                      textColor: parsedTextColor,
                      backgroundColor: parsedBackgroundColor,
                      showTts: showTts,
                      tts: tts,
                      epubBook: epubBook,
                    ),
                  ),
                );
              }
            },
          ),
        );
      },
    );
  }
}

/// The paragraph TTS starts from: the first one on [page] when the chapter is
/// paginated, otherwise the one at [progress] - the inverse of how TTS
/// scrolls to a paragraph, so reading starts where the reader already is
/// instead of at the chapter's first paragraph.
int ttsStartParagraph(
  int paragraphCount, {
  NovelPaginationResult? pagination,
  int page = 0,
  double progress = 0,
}) {
  if (paragraphCount <= 0) return 0;
  final pages = pagination?.blockToPageMap;
  if (pages != null && pages.isNotEmpty) {
    final onOrAfter = [
      for (final e in pages.entries)
        if (e.value >= page) e.key,
    ];
    if (onOrAfter.isEmpty) return paragraphCount - 1;
    return onOrAfter.reduce(math.min).clamp(0, paragraphCount - 1);
  }
  return (progress * paragraphCount).floor().clamp(0, paragraphCount - 1);
}
