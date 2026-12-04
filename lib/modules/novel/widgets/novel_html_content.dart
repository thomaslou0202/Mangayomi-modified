import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/novel/widgets/novel_illustration.dart';
import 'package:mangayomi/modules/widgets/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/headers.dart';
import 'package:mangayomi/utils/utils.dart';
import 'package:mangayomi/providers/general_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';

import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/modules/novel/utils/novel_blocks.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:shiori/shiori.dart';

Color parseNovelColor(String hex, {Color? fallback}) {
  try {
    String hexColor = hex.trim().replaceAll('#', '');
    if (hexColor.length == 6) {
      return Color(int.parse('FF$hexColor', radix: 16));
    } else if (hexColor.length == 8) {
      return Color(int.parse(hexColor, radix: 16));
    }
  } catch (_) {
    // Not a valid hex colour; the caller falls back to the default.
  }
  // shiori: the book's own styles, set against whatever page colour the reader chose
  return fallback ?? Colors.grey;
}

TextAlign getNovelTextAlign(NovelTextAlign textAlign) {
  switch (textAlign) {
    case NovelTextAlign.left:
      return TextAlign.left;
    case NovelTextAlign.center:
      return TextAlign.center;
    case NovelTextAlign.right:
      return TextAlign.right;
    case NovelTextAlign.block:
      return TextAlign.justify;
  }
}

/// Renders styled HTML content for the novel reader, including EPUB embedded
/// images and TTS paragraph/word highlighting.
class NovelHtmlContent extends ConsumerWidget {
  final String htmlData;
  final Chapter? chapter;
  final String? chapterUrl;
  final String? fontFamily;
  final int fontSize;
  final double lineHeight;
  final int padding;
  final TextAlign textAlign;
  final bool removeExtraSpacing;
  final Color textColor;
  final Color backgroundColor;
  final bool showTts;
  final ({int paragraph, int wordStart, int wordEnd}) tts;
  final EpubNovel? epubBook;

  const NovelHtmlContent({
    super.key,
    required this.htmlData,
    this.chapter,
    this.chapterUrl,
    required this.fontFamily,
    required this.fontSize,
    required this.lineHeight,
    required this.padding,
    required this.textAlign,
    required this.removeExtraSpacing,
    required this.textColor,
    required this.backgroundColor,
    required this.showTts,
    required this.tts,
    required this.epubBook,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocks = _parsed(htmlData);
    final accent = context.shiori.color.accentInk;
    final base = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize.toDouble(),
      height: lineHeight,
      color: textColor,
    );
    final margin = removeExtraSpacing ? 4.0 : 8.0;
    final spoken = showTts ? tts.paragraph : -1;
    return ColoredBox(
      color: backgroundColor,
      child: Padding(
        padding: EdgeInsets.all(padding.toDouble()),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final block in blocks)
              switch (block) {
                NovelTextBlock() => _textBlock(
                  context,
                  block,
                  base,
                  margin,
                  accent,
                  spoken: spoken >= 0 && block.ttsIndex == spoken,
                ),
                NovelImageBlock() =>
                  _image(context, ref, block) ?? const SizedBox.shrink(),
                NovelRuleBlock() => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: ColoredBox(
                    color: textColor.withValues(alpha: 0.3),
                    child: const SizedBox(height: 1),
                  ),
                ),
                NovelTableBlock() => _table(block, base),
              },
          ],
        ),
      ),
    );
  }

  Widget _textBlock(
    BuildContext context,
    NovelTextBlock block,
    TextStyle base,
    double margin,
    Color accent, {
    required bool spoken,
  }) {
    final heading = block.kind == NovelTextKind.heading;
    final style = heading
        ? base.copyWith(
            fontSize: fontSize * novelHeadingScale(block.level),
            fontWeight: FontWeight.bold,
          )
        : block.kind == NovelTextKind.quote
        ? base.copyWith(fontStyle: FontStyle.italic)
        : base;
    final pieces = novelPieces(
      block,
      wordStart: spoken ? tts.wordStart : -1,
      wordEnd: spoken ? tts.wordEnd : -1,
    );
    Widget text = _NovelText(
      marker: block.marker,
      pieces: pieces,
      style: style,
      wordStyle: TextStyle(
        backgroundColor: accent.withValues(alpha: 0.35),
        decoration: TextDecoration.underline,
        decorationColor: accent,
      ),
      textAlign: block.kind == NovelTextKind.preformatted
          ? TextAlign.start
          : textAlign,
      onLink: (url) =>
          context.push("/mangawebview", extra: {'url': url, 'title': url}),
    );
    switch (block.kind) {
      case NovelTextKind.quote:
        text = Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.only(left: 15),
          decoration: const BoxDecoration(
            border: Border(
              // shiori: the book's own styles, set against whatever page colour the reader chose
              left: BorderSide(color: Colors.grey, width: 4),
            ),
          ),
          child: text,
        );
      case NovelTextKind.preformatted:
        text = Container(
          padding: const EdgeInsets.all(8),
          // shiori: the book's own styles, set against whatever page colour the reader chose
          color: Colors.grey.withValues(alpha: 0.2),
          child: text,
        );
      default:
    }
    if (spoken) {
      text = Container(
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.10),
          border: Border(left: BorderSide(color: accent, width: 3)),
        ),
        child: text,
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: heading ? margin * 1.5 : margin),
      child: text,
    );
  }

  Widget _table(NovelTableBlock block, TextStyle base) {
    final columns = block.rows.map((r) => r.length).reduce(math.max);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Table(
        // shiori: the book's own styles, set against whatever page colour the reader chose
        border: TableBorder.all(color: Colors.grey, width: 0.5),
        children: [
          for (final row in block.rows)
            TableRow(
              children: [
                for (var i = 0; i < columns; i++)
                  Container(
                    padding: const EdgeInsets.all(8),
                    color: i < row.length && row[i].header
                        // shiori: the book's own styles, set against whatever page colour the reader chose
                        ? Colors.grey.withValues(alpha: 0.2)
                        : null,
                    child: Text(
                      i < row.length ? row[i].text : '',
                      style: i < row.length && row[i].header
                          ? base.copyWith(fontWeight: FontWeight.bold)
                          : base,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget? _image(BuildContext context, WidgetRef ref, NovelImageBlock block) {
    final src = block.src;
    ImageProvider? provider;
    if (epubBook != null) {
      final fileName = src.split("/").last;
      final image = epubBook!.images
          .firstWhereOrNull(
            (img) =>
                img.name.endsWith(fileName) ||
                img.name.contains(fileName.replaceAll('%20', ' ')),
          )
          ?.content;

      if (image != null) provider = MemoryImage(image);
    } else {
      final manga = chapter?.manga.value;
      if (manga == null || manga.source == null || manga.lang == null) {
        return null;
      }
      final source = getSource(
        manga.lang!,
        manga.source!,
        manga.sourceId,
        installedOnly: true,
      );
      final uri = resolveNovelImageUri(
        src: src,
        chapterUrl: chapterUrl ?? chapter?.url,
        sourceBaseUrl: source?.baseUrl,
      );
      if (uri == null) return null;
      final headers = novelImageHeaders(
        sourceHeaders: ref.read(
          headersProvider(
            source: manga.source!,
            lang: manga.lang!,
            sourceId: manga.sourceId,
          ),
        ),
        userAgent: ref.read(userAgentStateProvider),
        chapterUri: resolveNovelImageUri(
          src: chapterUrl ?? chapter?.url ?? '',
          chapterUrl: source?.baseUrl,
          sourceBaseUrl: source?.baseUrl,
        ),
      );
      // Reuse the app's image transport for source headers, normal WebView
      // session cookies and disk caching, just as the manga reader does.
      provider = CustomExtendedNetworkImageProvider(
        uri.toString(),
        headers: headers,
      );
    }
    if (provider == null) return null;
    return NovelIllustration(
      image: provider,
      semanticLabel: block.alt,
      errorLabel: context.l10n.image_loading_error,
      retryLabel: context.l10n.retry,
    );
  }
}

// Rebuilds (a TTS word moving, a setting changing) reuse the parsed chapter;
// paged mode keeps a few neighbouring pages around.
final _parsedCache = <String, List<NovelBlock>>{};

List<NovelBlock> _parsed(String html) {
  final cached = _parsedCache.remove(html);
  if (cached != null) return _parsedCache[html] = cached;
  final blocks = parseNovelBlocks(html);
  _parsedCache[html] = blocks;
  if (_parsedCache.length > 16) _parsedCache.remove(_parsedCache.keys.first);
  return blocks;
}

/// One block's text. Stateful only to own its links' tap recognizers.
class _NovelText extends StatefulWidget {
  final String? marker;
  final List<NovelPiece> pieces;
  final TextStyle style;
  final TextStyle wordStyle;
  final TextAlign textAlign;
  final ValueChanged<String> onLink;

  const _NovelText({
    required this.marker,
    required this.pieces,
    required this.style,
    required this.wordStyle,
    required this.textAlign,
    required this.onLink,
  });

  @override
  State<_NovelText> createState() => _NovelTextState();
}

class _NovelTextState extends State<_NovelText> {
  final _recognizers = <TapGestureRecognizer>[];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  TapGestureRecognizer _recognizer(String url) {
    final r = TapGestureRecognizer()..onTap = () => widget.onLink(url);
    _recognizers.add(r);
    return r;
  }

  TextStyle _styleOf(NovelSpan span, bool spoken) {
    final style = TextStyle(
      fontWeight: span.bold ? FontWeight.bold : null,
      fontStyle: span.italic ? FontStyle.italic : null,
      fontFamily: span.code ? 'monospace' : null,
      fontSize: span.small ? widget.style.fontSize! * 0.8 : null,
      decoration: TextDecoration.combine([
        if (span.underline || span.link != null) TextDecoration.underline,
        if (span.strike) TextDecoration.lineThrough,
      ]),
      // shiori: the book's own styles, set against whatever page colour the reader chose
      color: span.link != null ? Colors.blue : null,
    );
    return spoken ? style.merge(widget.wordStyle) : style;
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final rubySize = widget.style.fontSize! * 0.5;
    return Text.rich(
      TextSpan(
        style: widget.style,
        children: [
          if (widget.marker != null) TextSpan(text: widget.marker),
          for (final piece in widget.pieces)
            if (piece.span.lineBreak)
              const TextSpan(text: '\n')
            else if (piece.span.ruby != null)
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The column's baseline is its first child's: the
                    // reading's, which dropped the annotated text below the
                    // rest of the line.
                    IgnoreBaseline(
                      child: Text(
                        piece.span.ruby!,
                        style: widget.style.copyWith(
                          fontSize: rubySize,
                          height: 1,
                        ),
                      ),
                    ),
                    Text(
                      piece.text,
                      style: widget.style
                          .merge(_styleOf(piece.span, piece.spoken))
                          .copyWith(height: 1),
                    ),
                  ],
                ),
              )
            else
              TextSpan(
                text: piece.text,
                style: _styleOf(piece.span, piece.spoken),
                recognizer: piece.span.link == null
                    ? null
                    : _recognizer(piece.span.link!),
              ),
        ],
      ),
      textAlign: widget.textAlign,
    );
  }
}

/// Bottom strip showing scroll percentage or current page/spread label in the
/// novel reader when enabled.
class NovelScrollProgressBanner extends StatelessWidget {
  final Stream<double> rebuildStream;
  final bool isContinuous;
  final NovelPaginationResult? Function() cachedPagination;
  final PageMode effectivePageMode;
  final int Function() currentSpreadIndex;
  final double Function() offset;
  final double Function() maxOffset;

  const NovelScrollProgressBanner({
    super.key,
    required this.rebuildStream,
    required this.isContinuous,
    required this.cachedPagination,
    required this.effectivePageMode,
    required this.currentSpreadIndex,
    required this.offset,
    required this.maxOffset,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: rebuildStream,
      builder: (context, asyncSnapshot) {
        return Consumer(
          builder: (context, ref, child) {
            final customBackgroundColor = ref.watch(
              novelReaderThemeStateProvider,
            );
            final customTextColor = ref.watch(
              novelReaderTextColorStateProvider,
            );
            final pagination = cachedPagination();
            final String displayLabel;
            if (!isContinuous &&
                pagination != null &&
                pagination.pageCount > 0) {
              displayLabel = effectivePageMode == PageMode.doublePage
                  ? pagination.pageLabelForSpread(currentSpreadIndex())
                  : pagination.pageLabelForIndex(currentSpreadIndex());
            } else {
              final curMax = maxOffset();
              final scrollPercentage = curMax > 0
                  ? ((offset() / curMax) * 100).clamp(0, 100).toInt()
                  : 0;
              displayLabel = '$scrollPercentage %';
            }
            return Row(
              children: [
                Expanded(
                  child: Container(
                    color: Color(
                      int.parse(
                        'FF${customBackgroundColor.replaceAll('#', '')}',
                        radix: 16,
                      ),
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(ShioriSpace.s4),
                        child: Text(
                          displayLabel,
                          style: TextStyle(
                            color: Color(
                              int.parse(
                                'FF${customTextColor.replaceAll('#', '')}',
                                radix: 16,
                              ),
                            ),
                            fontSize: context.shiori.text.row.fontSize,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
