import 'package:flutter_riverpod/misc.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';
import 'package:mangayomi/modules/more/settings/player/providers/player_state_provider.dart';
import 'package:mangayomi/services/aniskip.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';
import 'package:mangayomi/utils/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'anime_player_controller_provider.g.dart';

final fullscreenProvider = StateProvider<bool>(() => false);

@riverpod
class AnimeStreamController extends _$AnimeStreamController
    with ChapterControllerMixin {
  @override
  KeepAliveLink build({required Chapter episode}) {
    _sessionEpisode = chapterRepository.resolveForReading(episode);
    ref.onDispose(chapterRepository.retainForReading(this.episode));
    _keepAliveLink = ref.keepAlive();
    return _keepAliveLink!;
  }

  Chapter? _sessionEpisode;
  @override
  Chapter get episode => _sessionEpisode ?? super.episode;

  KeepAliveLink? _keepAliveLink;
  KeepAliveLink? get keepAliveLink => _keepAliveLink;

  // Bridge the mixin's `chapter` contract to the `episode` build parameter.
  @override
  Chapter get chapter => episode;

  // Keep incognitoMode as a final field (read once, not on every access).
  @override
  final bool incognitoMode = settingsRepository.current.incognitoMode!;

  // ---------------------------------------------------------------------------
  // Anime-flavoured aliases (preserve the existing public API)
  // ---------------------------------------------------------------------------

  (int, bool) getEpisodeIndex() => getChapterIndex();

  Chapter getPrevEpisode() => getPrevChapter();
  Chapter getNextEpisode() => getNextChapter();

  bool get hasPreviousEpisode => hasPreviousChapter;
  bool get hasNextEpisode => hasNextChapter;

  int getEpisodesLength(bool isInFilterList) =>
      getChaptersLength(isInFilterList);

  // ---------------------------------------------------------------------------
  // Playback position
  // ---------------------------------------------------------------------------

  Duration getCurrentPosition() {
    if (incognitoMode) return Duration.zero;
    final position = episode.lastPageRead ?? '0';
    return Duration(
      milliseconds: episode.isRead!
          ? 0
          : int.parse(position.isEmpty ? "0" : position),
    );
  }

  /// Where [position] of [totalDuration] is in the episode, for the player's
  /// [ReaderSession]. It counts as watched once past the "mark episode as
  /// seen" percentage. The session decides when it is saved: once when the
  /// episode becomes watched, and on pausing or leaving. The player used to
  /// decide that itself, and only ever saved on pausing or leaving.
  ReaderPosition playbackPosition(Duration position, Duration? totalDuration) {
    final total = totalDuration ?? Duration.zero;
    final markEpisodeAsSeenType = ref.read(markEpisodeAsSeenTypeStateProvider);
    final isWatched =
        total > Duration.zero &&
        position > Duration.zero &&
        position.inSeconds >=
            ((total.inSeconds * markEpisodeAsSeenType) / 100).ceil();
    return ReaderPosition(
      done: position.inMilliseconds,
      total: total.inMilliseconds,
      encoded: position.inMilliseconds.toString(),
      isRead: isWatched,
      duration: total > Duration.zero ? total.inMilliseconds.toString() : null,
    );
  }

  /// The terminal playback position once the episode has ended. Some
  /// backends emit `completed` before their final position event, so the
  /// known total duration is the deterministic terminal position; without
  /// one, the last saved position is kept.
  ReaderPosition completedPosition(Duration totalDuration) {
    final position = totalDuration > Duration.zero
        ? totalDuration
        : Duration(milliseconds: int.tryParse(episode.lastPageRead ?? '') ?? 0);
    return playbackPosition(position, totalDuration);
  }

  /// Saves [position] (from [playbackPosition]) on the episode. An episode
  /// already watched keeps its state: rewatching it must not move it back to
  /// unwatched or forget that it was finished.
  void savePlaybackPosition(ReaderPosition position) {
    if (episode.isRead! || incognitoMode) return;
    commitProgress(
      isRead: position.isRead,
      position: position.encoded,
      duration: position.duration,
    );
  }

  // ---------------------------------------------------------------------------
  // AniSkip
  // ---------------------------------------------------------------------------

  (int, int)? _getTrackId() {
    final malId = trackRepository.getMediaIdBySyncAndManga(
      1,
      episode.manga.value!.id!,
    );
    final aniId = trackRepository.getMediaIdBySyncAndManga(
      2,
      episode.manga.value!.id!,
    );
    return switch (malId) {
      != null => (malId, 1),
      == null => switch (aniId) {
        != null => (aniId, 2),
        _ => null,
      },
      _ => null,
    };
  }

  Future<List<Results>?> getAniSkipResults(
    Function(List<Results>) result,
  ) async {
    await Future.delayed(const Duration(milliseconds: 300));
    final id = _getTrackId();
    if (id != null) {
      final res = await ref
          .read(aniSkipProvider.notifier)
          .getResult(
            id,
            ChapterRecognition().parseEpisodeNumber(
              episode.manga.value!.name!,
              episode.name!,
            ),
            0,
          );
      result.call(res ?? []);
      return res;
    }
    return null;
  }
}
