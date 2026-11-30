import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:mangayomi/models/settings.dart';

/// Where a settings row's per-key stamps ride on the wire: inside `data`,
/// because the server keeps `data` as an opaque blob but strips unknown
/// fields beside it. Versions without stamps ignore the key.
const settingsStampsWireKey = '_syncKeyStamps';

class SettingsMerge {
  /// The merged `Settings.toJson()`.
  final Map<String, dynamic> json;
  final String? stampsJson;
  final int updatedAt;

  /// A pulled value replaced one of this device's.
  final bool remoteWon;

  const SettingsMerge({
    required this.json,
    required this.stampsJson,
    required this.updatedAt,
    required this.remoteWon,
  });
}

/// Merges a pulled settings row into this device's key by key: whichever side
/// changed a key last wins it. Returns null when nothing needs writing.
///
/// A row from a version without stamps counts every key it holds as changed at
/// its `updatedAt`, and is ignored unless newer than this device's row, as
/// whole-row sync did.
///
/// When this device holds a newer key than the pulled row, its `updatedAt`
/// moves to [now] so the next sync uploads the merged row; the server keeps
/// whichever whole row arrived with the newest time. Otherwise `updatedAt`
/// stays: taking the pulled row's would upload what just arrived.
SettingsMerge? mergeSettings({
  required Map<String, dynamic> local,
  required String? localStampsJson,
  required int localUpdatedAt,
  required Map<String, dynamic> remote,
  required Map<String, int>? remoteStamps,
  required int remoteUpdatedAt,
  required int now,
}) {
  if (remoteStamps == null && localUpdatedAt >= remoteUpdatedAt) return null;
  const eq = DeepCollectionEquality();
  final stamps = decodeSettingStamps(localStampsJson);
  final merged = Map<String, dynamic>.of(local);
  var remoteWon = false;
  var localAhead = false;
  var stampsChanged = false;

  final keys = {...remote.keys, ...?remoteStamps?.keys, ...stamps.keys};
  for (final key in keys) {
    if (deviceLocalSettingsKeys.contains(key)) continue;
    final theirs = remoteStamps == null
        ? (remote.containsKey(key) ? remoteUpdatedAt : null)
        : remoteStamps[key] ?? 0;
    // A stampless row says nothing about keys it does not hold.
    if (theirs == null) continue;
    final ours = stamps[key] ?? 0;
    if (theirs > ours) {
      // A stamped key missing from the row was set to null there.
      final value = remote[key];
      if (!eq.equals(merged[key], value)) remoteWon = true;
      if (remote.containsKey(key)) {
        merged[key] = value;
      } else {
        merged.remove(key);
      }
      stamps[key] = theirs;
      stampsChanged = true;
    } else if (ours > theirs) {
      localAhead = true;
    }
  }

  final updatedAt = localAhead ? max(now, localUpdatedAt) : localUpdatedAt;
  if (!remoteWon && !stampsChanged && updatedAt == localUpdatedAt) return null;
  return SettingsMerge(
    json: merged,
    stampsJson: stampsChanged ? jsonEncode(stamps) : localStampsJson,
    updatedAt: updatedAt,
    remoteWon: remoteWon,
  );
}

/// This device's settings as the wire `data`: device-local keys removed, the
/// synced keys' stamps attached. [forcedUpdatedAt] ("upload only") stamps
/// every key with it so this row wins every key everywhere.
Map<String, dynamic> settingsToWireData(
  Settings settings, {
  int? forcedUpdatedAt,
}) {
  final json = settings.toJson()
    ..removeWhere((key, _) => deviceLocalSettingsKeys.contains(key));
  final stamps = forcedUpdatedAt != null
      ? {for (final key in json.keys) key: forcedUpdatedAt}
      : (decodeSettingStamps(settings.syncKeyStampsJson)
          ..removeWhere((key, _) => deviceLocalSettingsKeys.contains(key)));
  json[settingsStampsWireKey] = stamps;
  return json;
}
