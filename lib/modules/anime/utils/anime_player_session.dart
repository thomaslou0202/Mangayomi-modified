import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/anime/providers/anime_player_controller_provider.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';

/// Adapts the episode's [AnimeStreamController] to the [ReaderSession] the
/// player runs: saving the playback position, the history entry and the
/// watch time. The player used to keep its own copy of that (a stopwatch, a
/// save on pausing and leaving, a history write next to each) which the
/// manga and novel readers each did their own way.
///
/// A player plays one episode and is replaced for the next, so every call
/// goes to the same controller whatever chapter the session passes.
class AnimePlayerSessionHost extends ReaderSessionHost {
  AnimePlayerSessionHost(this._controller, {required this._openEpisode});

  final AnimeStreamController _controller;
  final void Function(Chapter episode) _openEpisode;

  @override
  bool hasNextChapter(Chapter from) => _controller.hasNextEpisode;

  @override
  bool hasPreviousChapter(Chapter from) => _controller.hasPreviousEpisode;

  @override
  Chapter nextChapter(Chapter from) => _controller.getNextEpisode();

  @override
  Chapter previousChapter(Chapter from) => _controller.getPrevEpisode();

  @override
  void commitProgress(Chapter chapter, ReaderPosition position) =>
      _controller.savePlaybackPosition(position);

  @override
  Future<void> writeHistory(
    Chapter chapter, {
    required int elapsedSeconds,
    bool timeOnly = false,
  }) => _controller.setHistoryUpdate(
    elapsedSeconds: elapsedSeconds,
    timeOnly: timeOnly,
  );

  @override
  void openChapter(Chapter target, {required bool fromEnd}) =>
      _openEpisode(target);

  /// The player does not fetch the next episode ahead: a video stream is far
  /// larger than a chapter's first pages, and its links often expire before
  /// they are played. Saying no here also spares the connectivity lookup the
  /// default would make once the episode is 70% through.
  @override
  Future<bool> preloadAllowed() async => false;
}
