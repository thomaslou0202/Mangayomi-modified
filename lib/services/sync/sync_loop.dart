// One incremental round against the sync-server's `/api/sync/v1`: upload the
// collected local changes in chunks while paging through whatever the server
// has since `since`, then move the checkpoint. Lifted out of SyncServer so the
// same loop the app runs can be driven against an in-memory server in tests
// (test/services/sync/two_device_sync_simulation_test.dart) - a copy of the
// loop in the test would keep passing even after the real one regressed.
//
// Knows nothing about Riverpod, Isar or HTTP: the caller supplies the
// transport, how to apply a response, and where the checkpoint is kept.
import 'package:mangayomi/services/sync/sync_change_collector.dart';
import 'package:mangayomi/services/sync/sync_checkpoint.dart';

/// Sends [changed] in chunks of at most [maxRowsPerEntity] rows per entity
/// while paging through what the server has since [since], then saves the new
/// checkpoint through [saveCheckpoint] and acknowledges the uploaded
/// deletions. With no [changed], it only pulls. Returns false as soon as
/// [post] fails or [canContinue] says to stop; the checkpoint then stays put,
/// so the next round replays the same window.
Future<bool> runSyncLoop({
  required int since,
  required ChangedRows? changed,
  required int maxRowsPerEntity,
  required Future<Map<String, dynamic>?> Function(Map<String, dynamic> body)
  post,
  required Future<void> Function(Map<String, dynamic> response) apply,
  required bool Function() canContinue,
  required int Function() currentCheckpoint,
  required void Function(int since, int lastSync) saveCheckpoint,
  void Function(int chunkCount)? onChunksPlanned,
  void Function()? onChunkSent,
  void Function(Map<String, dynamic> response)? onResponse,
}) async {
  final syncStartedAt = DateTime.now().millisecondsSinceEpoch;
  final chunks = changed?.chunked(maxRowsPerEntity) ?? const [];
  onChunksPlanned?.call(chunks.length);

  Map<String, String?>? cursors;
  String? sessionToken;
  var chunkIndex = 0;

  while (true) {
    if (!canContinue()) return false;
    final hasChunk = chunkIndex < chunks.length;
    final body = <String, dynamic>{
      'since': since,
      'sessionToken': ?sessionToken,
      'cursors': ?cursors,
      if (hasChunk) ...chunks[chunkIndex],
    };
    if (hasChunk) chunkIndex += 1;

    final response = await post(body);
    if (response == null || !canContinue()) return false;
    if (hasChunk) onChunkSent?.call();
    onResponse?.call(response);

    await apply(response);
    sessionToken = response['sessionToken'] as String?;
    cursors = decodeSyncCursors(response['cursors']);
    final hasMore = response['hasMore'] == true;

    if (chunkIndex >= chunks.length && !hasMore) {
      final syncedAt = response['syncedAt'] as int?;
      if (syncedAt != null) {
        // Edits made while uploading must still be eligible next time.
        saveCheckpoint(
          nextSyncCheckpoint(
            serverTime: syncedAt,
            snapshotTime: changed?.collectedAt ?? syncStartedAt,
            previousCheckpoint: currentCheckpoint(),
            uploadedChanges: changed != null,
          ),
          DateTime.now().millisecondsSinceEpoch,
        );
        await changed?.clearUploaded();
      }
      return true;
    }
  }
}

Map<String, String?>? decodeSyncCursors(Object? raw) {
  if (raw is! Map) return null;
  return raw.map((key, value) => MapEntry(key as String, value as String?));
}
