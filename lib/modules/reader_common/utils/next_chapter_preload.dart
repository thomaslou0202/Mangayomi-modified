import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// How far into a chapter the reader gets before the next one is fetched
/// ahead (first images of a manga chapter, the text of a novel chapter), so
/// turning to it does not wait on the source. Late enough that a chapter the
/// reader abandons early costs nothing.
const nextChapterPreloadProgress = 0.7;

/// Whether [done] of [total] (pages read, or pixels scrolled) has reached
/// [nextChapterPreloadProgress].
bool nextChapterPreloadDue(num done, num total) =>
    total > 0 && done / total >= nextChapterPreloadProgress;

/// Whether [connectivity] is a connection that is not metered by the carrier.
bool isUnmeteredConnection(List<ConnectivityResult> connectivity) =>
    connectivity.contains(ConnectivityResult.wifi) ||
    connectivity.contains(ConnectivityResult.ethernet);

/// Whether fetching ahead may use this connection. Follows the "only on
/// Wi-Fi" download setting: fetching ahead is a download the reader did not
/// ask for, so on mobile data it waits until the reader really turns the page.
bool nextChapterPreloadAllowedOn(
  List<ConnectivityResult> connectivity, {
  required bool wifiOnly,
}) => !wifiOnly || isUnmeteredConnection(connectivity);

/// [nextChapterPreloadAllowedOn] for the current setting and connection.
Future<bool> nextChapterPreloadAllowed() async {
  final wifiOnly = settingsRepository.current.downloadOnlyOnWifi ?? false;
  if (!wifiOnly) return true;
  return nextChapterPreloadAllowedOn(
    await Connectivity().checkConnectivity(),
    wifiOnly: wifiOnly,
  );
}
