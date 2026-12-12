import 'package:mangayomi/modules/webview/comments.dart';
import 'package:mangayomi/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_header_action.dart';
import 'package:mangayomi/modules/more/providers/algorithm_weights_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/services/discovery/bangumi_comments.dart';
import 'package:mangayomi/services/discovery/media_lookup_context.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:shiori/shiori.dart';

/// A place a title leads to from its detail page.
class DetailExploreAction {
  const DetailExploreAction({
    required this.icon,
    required this.label,
    required this.description,
    required this.onPressed,
  });

  final IconData icon;
  final String label;

  /// What is found there, under its name.
  final String description;
  final VoidCallback onPressed;
}

/// Explore quick action button under the manga detail cover.
class DetailExploreButton extends StatelessWidget {
  const DetailExploreButton({super.key, required this.manga});

  final Manga manga;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return DetailHeaderAction(
      icon: Symbols.explore_rounded,
      label: l10n.group_explore,
      onPressed: () => showShioriSheet<void>(
        context,
        title: l10n.group_explore,
        builder: (_) => DetailExplorePlaces(manga: manga),
      ),
    );
  }
}

/// The places [manga] leads to, worked out when the sheet opens.
class DetailExplorePlaces extends ConsumerWidget {
  const DetailExplorePlaces({super.key, required this.manga});

  final Manga manga;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final router = GoRouter.of(context);
    DetailExploreAction recommendations(MediaLookupContext media) =>
        DetailExploreAction(
          icon: Symbols.auto_awesome_rounded,
          label: l10n.recommendations,
          description: l10n.explore_recommendations_subtitle,
          onPressed: () => router.push(
            "/recommendations",
            extra: (media, ref.read(algorithmWeightsStateProvider)),
          ),
        );
    final related = DetailExploreAction(
      icon: Symbols.account_tree_rounded,
      label: l10n.related_titles,
      description: l10n.explore_related_subtitle,
      onPressed: () =>
          router.push("/related", extra: (manga.name!, manga.itemType)),
    );

    final local = manga.isLocalArchive ?? false;
    final absoluteUrl = resolveCommentsPageUrl(
      link: manga.link,
      isLocalArchive: local,
    );
    final commentsUrl =
        absoluteUrl ??
        (local
            ? null
            : resolveCommentsPageUrl(
                link: manga.link,
                baseUrl: getSource(
                  manga.lang ?? '',
                  manga.source ?? '',
                  manga.sourceId,
                )?.baseUrl,
                isLocalArchive: local,
              ));
    final commentsTarget = pickCommentsTarget(
      source: ref.watch(commentsSourceStateProvider),
      extensionUrl: commentsUrl,
      title: manga.name,
    );
    final commentsTitle = '${manga.name ?? ''} · ${l10n.comments}';
    void openComments(String url) => router.push(
      '/mangawebview',
      extra: {'url': url, 'title': commentsTitle, 'focusComments': true},
    );
    final comments = commentsTarget == null
        ? null
        : DetailExploreAction(
            icon: Icons.chat_bubble_outline,
            label: l10n.comments,
            description: commentsTarget == CommentsTarget.bangumi
                ? l10n.comments_source_bangumi
                : '',
            onPressed: () => switch (commentsTarget) {
              CommentsTarget.extensionPage => openComments(commentsUrl!),
              CommentsTarget.bangumi => _openBangumiComments(
                manga,
                l10n,
                openComments,
              ),
            },
          );

    if (manga.itemType != ItemType.anime) {
      return DetailExploreList(
        actions: [
          recommendations(MediaLookupContext.fromManga(manga)),
          related,
          ?comments,
        ],
      );
    }
    return StreamBuilder(
      stream: trackRepository.watchByMangaId(manga.id!),
      builder: (context, snapshot) {
        final tracks = snapshot.data ?? const <Track>[];
        Track? sequelTrack;
        for (final track in tracks) {
          final mediaId = track.mediaId;
          if (mediaId != null &&
              mediaId > 0 &&
              (track.syncId == TrackerProviders.myAnimeList.syncId ||
                  track.syncId == TrackerProviders.anilist.syncId)) {
            sequelTrack ??= track;
          }
        }
        final media = MediaLookupContext.fromManga(manga, tracks: tracks);
        return DetailExploreList(
          actions: [
            recommendations(media),
            related,
            ?comments,
            DetailExploreAction(
              icon: Symbols.format_list_numbered_rounded,
              label: l10n.watch_order,
              description: l10n.explore_watch_order_subtitle,
              onPressed: () =>
                  router.push("/watchOrder", extra: (media, null as Track?)),
            ),
            if (sequelTrack != null)
              DetailExploreAction(
                icon: Symbols.playlist_play_rounded,
                label: l10n.sequels,
                description: l10n.explore_sequels_subtitle,
                onPressed: () =>
                    router.push("/watchOrder", extra: (media, sequelTrack)),
              ),
          ],
        );
      },
    );
  }
}

/// Looks [manga] up on Bangumi, then opens its comments page. The sheet has
/// already closed by now, so progress and failure are told by toast.
Future<void> _openBangumiComments(
  Manga manga,
  AppLocalizations l10n,
  void Function(String url) open,
) async {
  final dismiss = botToast(l10n.comments_bangumi_searching, second: 15);
  try {
    final url = await findBangumiCommentsUrl(
      title: manga.name ?? '',
      itemType: manga.itemType,
    );
    dismiss();
    if (url == null) {
      botToast(l10n.comments_bangumi_not_found, tone: ShioriToastTone.warning);
      return;
    }
    open(url);
  } catch (e) {
    dismiss();
    botToast(
      '${l10n.comments_bangumi_failed}\n$e',
      tone: ShioriToastTone.error,
    );
  }
}

/// The places to go, each a full row: its icon, its name, what is there, and a chevron.
class DetailExploreList extends StatelessWidget {
  const DetailExploreList({super.key, required this.actions});

  final List<DetailExploreAction> actions;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: ShioriSpace.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              ShioriSettingRow(
                icon: action.icon,
                title: action.label,
                subtitle: action.description,
                trailing: const Icon(Symbols.chevron_forward_rounded),
                onTap: () {
                  Navigator.pop(context);
                  action.onPressed();
                },
              ),
          ],
        ),
      ),
    );
  }
}
