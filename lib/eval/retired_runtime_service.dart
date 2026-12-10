import 'package:flutter/widgets.dart' show Locale;
import 'package:mangayomi/eval/interface.dart';
import 'package:mangayomi/eval/model/filter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// Stands in for a source whose runtime the app no longer ships (LNReader,
/// Aidoku).
/// Such sources may still be installed, or come back from a backup or another
/// device, so building their service must not crash: the synchronous calls
/// the UI makes for headers, filters and preferences answer empty, and every
/// network call fails with a message that says to migrate.
class RetiredRuntimeService implements ExtensionService {
  RetiredRuntimeService(this.source);

  @override
  late Source source;

  Never _retired() => throw RetiredRuntimeException(
    source.name ?? '',
    runtime: source.sourceCodeLanguage.runtimeName,
  );

  @override
  String get sourceBaseUrl => source.baseUrl ?? '';
  @override
  bool get supportsLatest => false;
  @override
  void dispose() {}
  @override
  Map<String, String> getHeaders() => {};
  @override
  FilterList getFilterList() => FilterList([]);
  @override
  List<SourcePreference> getSourcePreferences() => [];
  @override
  Future<MPages> getPopular(int page) async => _retired();
  @override
  Future<MPages> getLatestUpdates(int page) async => _retired();
  @override
  Future<MPages> search(String query, int page, List filters) async =>
      _retired();
  @override
  Future<MManga> getDetail(String url) async => _retired();
  @override
  Future<List<PageUrl>> getPageList(String url) async => _retired();
  @override
  Future<List<Video>> getVideoList(String url) async => _retired();
  @override
  Future<String> getHtmlContent(String name, String url) async => _retired();
  @override
  Future<String> cleanHtmlContent(String html) async => _retired();
}

class RetiredRuntimeException implements Exception {
  RetiredRuntimeException(this.sourceName, {required this.runtime});
  final String sourceName;
  final String runtime;

  @override
  String toString() {
    var locale = const Locale('en');
    try {
      final l = settingsRepository.current.locale;
      if (l?.languageCode != null) {
        locale = Locale(l!.languageCode!, l.countryCode);
      }
    } catch (_) {
      // No settings in this isolate: English it is.
    }
    try {
      return lookupAppLocalizations(locale)
          .source_runtime_retired(sourceName, runtime);
    } catch (_) {
      return lookupAppLocalizations(const Locale('en'))
          .source_runtime_retired(sourceName, runtime);
    }
  }
}
