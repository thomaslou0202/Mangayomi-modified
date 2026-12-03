import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_repository.dart';

Source? getSource(
  String lang,
  String name,
  int? sourceId, {
  bool installedOnly = false,
}) {
  // Looks the one source up instead of reading every installed source, code
  // and all (a Mihon source carries its whole APK), which every cover of a
  // new source used to do on the UI thread.
  bool usable(Source source) =>
      source.sourceCode != null &&
      (!installedOnly ||
          ((source.isActive ?? false) && (source.isAdded ?? false)));
  try {
    if (sourceId != null) {
      final byId = sourceRepository.getById(sourceId);
      if (byId != null && usable(byId)) return byId;
      // The exact id is gone - e.g. the same source got reinstalled from a
      // different repo (mangayomi-native vs. Mihon/ApkBridge), which
      // generates a different id for what's still the same source. Fall
      // back to matching by name+lang among what's actually installed,
      // same as when a manga was never bound to a source id at all.
    }
    return sourceRepository
        .findAllByNameAndLang(name, lang, installedOnly: installedOnly)
        .where(usable)
        .firstOrNull;
  } catch (_) {
    return null;
  }
}
