import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_reader_settings_mixin.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/modules/reader_common/reader_session.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'novel_reader_controller_provider.g.dart';

@riverpod
class NovelReaderController extends _$NovelReaderController
    with ChapterControllerMixin, ChapterReaderSettingsMixin {
  @override
  void build({required Chapter chapter}) {
    _sessionChapter = chapterRepository.resolveForReading(chapter);
    ref.onDispose(chapterRepository.retainForReading(this.chapter));
    holdForSession();
  }

  KeepAliveLink? _keepAliveLink;

  /// Keeps this controller alive while the reader's session may still save
  /// or write history through it.
  ///
  /// The reader only `ref.read`s it, so as an auto-dispose provider it was
  /// disposed soon after opening, and a save that needed its `ref` later
  /// (marking the chapter read at 90%, or on leaving) threw instead.
  void holdForSession() => _keepAliveLink ??= ref.keepAlive();

  /// Lets the controller go once the session is done with its chapter.
  void releaseForSession() {
    _keepAliveLink?.close();
    _keepAliveLink = null;
  }

  Chapter? _sessionChapter;
  @override
  Chapter get chapter => _sessionChapter ?? super.chapter;

  // Keep incognitoMode as a final field (read once, not on every access).
  @override
  final bool incognitoMode = settingsRepository.current.incognitoMode!;

  @override
  ReaderMode get defaultReaderMode => ReaderMode.verticalContinuous;

  // ---------------------------------------------------------------------------
  // Scroll-position tracking
  // ---------------------------------------------------------------------------

  /// The position [offset] of [maxOffset] scrolled pixels stands for: the
  /// fraction scrolled is what is saved, and 90% counts as read.
  ReaderPosition novelPosition(double offset, double maxOffset) {
    final progress = maxOffset != 0 ? offset / maxOffset : 0.0;
    return ReaderPosition(
      done: offset,
      total: maxOffset,
      encoded: progress.toString(),
      isRead: progress >= 0.9,
    );
  }

  /// Saves [position] on the chapter. When and how often is the
  /// [ReaderSession]'s call.
  void saveNovelPosition(ReaderPosition position) =>
      commitProgress(isRead: position.isRead, position: position.encoded);
}
