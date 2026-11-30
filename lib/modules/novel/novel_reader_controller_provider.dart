import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_reader_settings_mixin.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'novel_reader_controller_provider.g.dart';

@riverpod
class NovelReaderController extends _$NovelReaderController
    with ChapterControllerMixin, ChapterReaderSettingsMixin {
  @override
  void build({required Chapter chapter}) {
    _sessionChapter = chapterRepository.resolveForReading(chapter);
    ref.onDispose(chapterRepository.retainForReading(this.chapter));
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

  void setChapterOffset(double newOffset, double maxOffset, bool save) {
    final progress = maxOffset != 0 ? newOffset / maxOffset : 0.0;
    final isRead = progress >= 0.9;
    if (isRead || save) {
      commitProgress(isRead: isRead, position: progress.toString());
    }
  }
}
