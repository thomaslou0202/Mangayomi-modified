import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/history/providers/isar_providers.dart';
import 'package:mangayomi/modules/library/providers/library_summary_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_entry_utils.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:shiori/shiori.dart';

/// Whether libraries open on the "Continue" row.
class ContinueShelfState extends Notifier<bool> {
  @override
  bool build() => settingsRepository.current.showContinueShelf ?? true;

  void set(bool value) {
    state = value;
    settingsRepository.update((s) => s.showContinueShelf = value);
  }
}

final continueShelfProvider = NotifierProvider<ContinueShelfState, bool>(
  ContinueShelfState.new,
);

/// A series to pick up again: where the reader stopped, and how far through
/// the series that is.
class ContinueEntry {
  const ContinueEntry({
    required this.manga,
    required this.chapter,
    required this.progress,
  });

  final Manga manga;
  final Chapter chapter;

  /// Read chapters over all chapters, 0 to 1.
  final double progress;
}

/// The series to offer under "Continue": the most recently read first, each
/// once, only those still in the library, at most [limit].
///
/// [chapterById] and [mangaById] are resolved in one batch by the caller,
/// so building the shelf costs two reads rather than two per row.
///
/// [progressOf] answers how far through a series is; by default it loads the
/// series' chapters, which the shelf avoids by passing the library summary.
List<ContinueEntry> continueEntries(
  List<History> history, {
  required Map<int, Chapter> chapterById,
  required Map<int, Manga> mangaById,
  int limit = 12,
  double Function(Manga manga)? progressOf,
}) {
  int when(History h) => int.tryParse(h.date ?? '') ?? 0;
  final sorted = [...history]..sort((a, b) => when(b).compareTo(when(a)));
  final seen = <int>{};
  final out = <ContinueEntry>[];
  for (final h in sorted) {
    final chapter = chapterById[h.chapterId];
    final manga = mangaById[chapter?.mangaId ?? h.mangaId];
    if (chapter == null || manga == null || manga.id == null) continue;
    if (!(manga.favorite ?? false) || !seen.add(manga.id!)) continue;
    out.add(
      ContinueEntry(
        manga: manga,
        chapter: chapter,
        progress: progressOf?.call(manga) ?? _progressFromChapters(manga),
      ),
    );
    if (out.length == limit) break;
  }
  return out;
}

double _progressFromChapters(Manga manga) {
  final chapters = manga.chapters.toList();
  final read = chapters.where((c) => c.isRead ?? false).length;
  return chapters.isEmpty ? 0 : read / chapters.length;
}

/// How many of the most recent history rows the shelf looks at. Enough to
/// fill it many times over; reading every row ever recorded is not.
const _historyWindow = 200;

/// The shelf's entries for one media, worked out off the build.
///
/// The shelf used to read every history row's chapter and manga
/// synchronously, then load each series' whole chapter list for its progress
/// bar, every time the library rebuilt. Now the recent rows are read
/// asynchronously and progress comes from the library summary, which the
/// library already keeps in the background.
/// The shelf's titles and chapters, from reading history alone.
///
/// Kept apart from progress: the library summary changes with every chapter
/// written (a refresh, a sync), and re-reading 200 chapters and their titles
/// each time was a large part of what stalled the library while it updated.
final _continueBaseProvider = FutureProvider.autoDispose
    .family<List<ContinueEntry>, ItemType>((ref, itemType) async {
      final rows = await ref.watch(
        getAllHistoryStreamProvider(itemType: itemType).future,
      );
      int when(History h) => int.tryParse(h.date ?? '') ?? 0;
      final recent = ([...rows]..sort((a, b) => when(b).compareTo(when(a))))
          .take(_historyWindow)
          .toList();
      final chapterIds = recent.map((h) => h.chapterId).nonNulls.toList();
      final chapterById = {
        for (final c in (await chapterRepository.getAllByIdsAsync(
          chapterIds,
        )).nonNulls)
          c.id!: c,
      };
      final mangaIds = chapterById.values
          .map((c) => c.mangaId)
          .nonNulls
          .toSet()
          .toList();
      final mangaById = {
        for (final m in (await mangaRepository.getAllByIdsAsync(
          mangaIds,
        )).nonNulls)
          m.id!: m,
      };
      return continueEntries(
        recent,
        chapterById: chapterById,
        mangaById: mangaById,
        progressOf: (_) => 0,
      );
    });

/// The shelf's entries for one media, worked out off the build.
///
/// The recent rows are read asynchronously and progress comes from the
/// library summary, which the library already keeps in the background.
final continueEntriesProvider = Provider.autoDispose
    .family<AsyncValue<List<ContinueEntry>>, ItemType>((ref, itemType) {
      final summaries = ref.watch(librarySummaryProvider).asData?.value;
      return ref
          .watch(_continueBaseProvider(itemType))
          .whenData(
            (entries) => [
              for (final e in entries)
                ContinueEntry(
                  manga: e.manga,
                  chapter: e.chapter,
                  progress: () {
                    final summary = summaryFor(summaries, e.manga.id);
                    if (summary.total == 0) return 0.0;
                    return (summary.total - summary.unread) / summary.total;
                  }(),
                ),
            ],
          );
    });

/// "Continue" at the top of a library: the series in progress for this
/// media, one tap from the reader. Renders nothing when there is none.
class ContinueShelf extends ConsumerWidget {
  const ContinueShelf({super.key, required this.itemType});

  final ItemType itemType;

  static const double _coverWidth = 96;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(continueShelfProvider)) return const SizedBox.shrink();
    // The last answer stays up while a new one is worked out, so the shelf
    // does not blink away on every library change.
    final entries = ref.watch(continueEntriesProvider(itemType)).value;
    if (entries == null || entries.isEmpty) return const SizedBox.shrink();

    final tokens = context.shiori;
    final text = tokens.text;
    // A cover, then two lines of title and one of chapter under it,
    // measured in the fonts and text size they are drawn in: an estimate
    // from the font sizes alone fell a few pixels short of a two-line title.
    // Each style is merged into the ambient one, as Text does, so the
    // measure uses the theme's font family and not the default one.
    final scaler = MediaQuery.textScalerOf(context);
    final ambient = DefaultTextStyle.of(context).style;
    double linesOf(TextStyle style, int count) {
      final painter = TextPainter(
        text: TextSpan(
          text: List.filled(count, 'Hg').join('\n'),
          style: ambient.merge(style),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final tileHeight =
        _coverWidth / coverAspect +
        ShioriSpace.s4 +
        linesOf(text.card, 2) +
        linesOf(text.meta, 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ShioriSectionHeader(
          title: context.l10n.continue_reading,
          overline: true,
        ),
        SizedBox(
          height: tileHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: ShioriSpace.s16),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const SizedBox(width: ShioriSpace.s12),
            itemBuilder: (context, i) {
              final e = entries[i];
              return SizedBox(
                width: _coverWidth,
                child: ShioriCoverTile(
                  subtitle: e.chapter.name,
                  cover: ShioriCover(
                    image: resolveCoverImage(e.manga, ref),
                    title: e.manga.name ?? '',
                    progress: e.progress,
                    onTap: () => e.chapter.pushToReaderView(context),
                    onLongPress: () =>
                        context.push('/manga-reader/detail', extra: e.manga.id),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: ShioriSpace.s8),
      ],
    );
  }
}
