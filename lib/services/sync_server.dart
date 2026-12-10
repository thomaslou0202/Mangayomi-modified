import 'package:mangayomi/services/database_worker.dart';

// Riverpod-facing orchestration for the sync-server's `/api/sync/v1`
// protocol. The wire transport lives in SyncApiClient, applying a pulled
// response to local storage lives in SyncEntityApplier, and collecting local
// changes to upload lives in ChangedRows (services/sync/*) - this class only
// sequences those three pieces and turns their results into UI-facing state
// (toasts, progress, invalidated providers).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:crypto/crypto.dart';
import 'package:mangayomi/services/external_browser.dart';
import 'package:mangayomi/services/background_work/background_work.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/providers/blend_level_state_provider.dart';
import 'package:mangayomi/providers/flex_scheme_color_state_provider.dart';
import 'package:mangayomi/providers/floating_navigation_bar_state_provider.dart';
import 'package:mangayomi/providers/show_updates_badge_state_provider.dart';
import 'package:mangayomi/providers/pure_black_dark_mode_state_provider.dart';
import 'package:mangayomi/providers/theme_mode_state_provider.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/providers/security_state_provider.dart';
import 'package:mangayomi/providers/sync_progress_provider.dart';
import 'package:mangayomi/providers/sync_providers.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/sync/sync_api_client.dart';
import 'package:mangayomi/services/sync/sync_change_collector.dart';
import 'package:mangayomi/services/sync/sync_event_stream.dart';
import 'package:mangayomi/services/sync/sync_loop.dart';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/providers/tint_surfaces_state_provider.dart';
import 'package:mangayomi/utils/error_toast.dart';
part 'sync_server.g.dart';

/// Matches the server's SYNC.maxRowsPerEntity. A changed-row batch larger
/// than this for one entity is split across more than one request rather
/// than sent in one oversized body.
const _maxRowsPerEntity = 5000;

// Loopback port for the desktop OAuth callback. Only the protocol+hostname of
// a redirect_uri are checked server-side (see isAllowedRedirectUri in the
// sync-server repo), not the port, so this can be anything not already in use.
const _desktopOAuthCallbackPort = 48765;

/// Where the sync server sends the browser back after login: a loopback
/// server catches it on Windows and Linux, the app's own scheme everywhere
/// else. flutter_web_auth_2 takes a loopback address only on Windows and
/// Linux; macOS, counted as a desktop here, rejected it as a scheme (#1062).
/// The desktop HTTP callback must use the plugin's loopback-server flow;
/// its WebView flow only intercepts plain schemes and never binds a server.
/// Use the same IPv4 literal as that listener to avoid localhost resolving to ::1.
({String redirectUri, String callbackUrlScheme, bool useWebview})
syncOAuthCallback({required bool loopback}) => loopback
    ? (
        redirectUri: 'http://127.0.0.1:$_desktopOAuthCallbackPort/callback',
        callbackUrlScheme: 'http://127.0.0.1:$_desktopOAuthCallbackPort',
        useWebview: false,
      )
    : (
        redirectUri: 'mangayomi://oauth-callback',
        callbackUrlScheme: 'mangayomi',
        useWebview: true,
      );

@riverpod
class SyncServer extends _$SyncServer {
  Completer<void>? _syncIdle;
  bool _allowRestore = false;
  String _serverAtStart = '', _tokenAtStart = '';
  final http = MClient.init(reqcopyWith: {'useDartHttpClient': true});
  late final _apiClient = SyncApiClient(http);

  /// The server's `syncedAt` of the last round that finished. The saved
  /// `since` is held back below it while uploading (nextSyncCheckpoint), so a
  /// pushed event echoing this device's own upload would look newer than
  /// `since` and trigger a pointless second sync.
  int _serverSyncedAt = 0;
  int? _responseSyncedAt;

  /// Newest server time this device is known to have caught up to; a pushed
  /// change event at or below it carries nothing new.
  int get pushWatermark => max(
    _serverSyncedAt,
    ref.read(synchingProvider(syncId: syncId)).since ?? 0,
  );

  @override
  void build({required int syncId}) {
    ref.keepAlive();
  }

  // ------------------------------------------------------------------
  // Login. OAuth (PKCE) only - the server's own authorize/token endpoints,
  // opened in the browser the user chose. There is no password form: this app
  // talks to exactly one server it's paired with, not a third-party OAuth
  // provider, so the browser round trip is purely local - it's whichever
  // session is already logged into that server's website.
  // ------------------------------------------------------------------

  Future<(bool, String)> login(AppLocalizations l10n, String server) async {
    server = _normalizeServer(server);
    try {
      final verifier = _generatePkceVerifier();
      final challenge = _codeChallengeFromVerifier(verifier);
      final state = _generatePkceVerifier();
      final (:redirectUri, :callbackUrlScheme, :useWebview) = syncOAuthCallback(
        loopback: Platform.isWindows,
      );

      final authorizeUrl = Uri.parse('$server/api/oauth/authorize').replace(
        queryParameters: {
          'redirect_uri': redirectUri,
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'state': state,
        },
      );

      final resultUri = await ExternalBrowser.openOAuth(
        authorizeUrl.toString(),
        callbackUrlScheme: callbackUrlScheme,
        useWebview: useWebview,
      );
      final resultParams = resultUri?.queryParameters ?? const {};
      final code = resultParams['code'];
      // Confirms this callback answers the authorize call this same login()
      // just made, not a stray/replayed one.
      if (code == null || resultParams['state'] != state) {
        return (false, "Auth failed");
      }

      final tokenResponse = await http.post(
        Uri.parse('$server/api/oauth/token'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'code': code,
          'codeVerifier': verifier,
          'redirectUri': redirectUri,
        }),
      );
      if (tokenResponse.statusCode != 200) {
        return (false, "Auth failed");
      }
      final body = jsonDecode(tokenResponse.body) as Map<String, dynamic>;
      final accessToken = body['access_token'] as String?;
      final username = body['username'] as String?;
      if (accessToken == null || username == null) {
        return (false, "Auth failed");
      }

      ref
          .read(synchingProvider(syncId: syncId).notifier)
          .login(server, username, accessToken);
      botToast(l10n.sync_logged);
      return (true, "");
    } catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'sync_server');
      return (false, e.toString());
    }
  }

  String _normalizePkceSegment(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  String _generatePkceVerifier() {
    final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    return _normalizePkceSegment(bytes);
  }

  // Must match the server's challengeFromVerifier (lib/auth/oauth.ts):
  // SHA-256 of the verifier, base64url, unpadded.
  String _codeChallengeFromVerifier(String verifier) =>
      _normalizePkceSegment(sha256.convert(utf8.encode(verifier)).bytes);

  String _normalizeServer(String server) =>
      server.isNotEmpty && server[server.length - 1] == '/'
      ? server.substring(0, server.length - 1)
      : server;

  // ------------------------------------------------------------------
  // Public entry point
  // ------------------------------------------------------------------

  Future<bool> startSync(
    AppLocalizations? l10n,
    bool silent, {
    bool upload = false,
    bool download = false,
    bool bypassRestoreGuard = false,
  }) async {
    if (!ref.mounted) return false;
    if (ref.read(syncProgressProvider(syncId: syncId)).active) {
      if (!bypassRestoreGuard || _syncIdle == null) return false;
      // A restore first claims the guard; its upload waits for the old request
      // to notice that guard and finish instead of silently skipping the upload.
      await _syncIdle?.future;
      return startSync(
        l10n,
        silent,
        upload: upload,
        download: download,
        bypassRestoreGuard: true,
      );
    }
    // A restore in progress owns the sync server state until its own
    // post-restore upload runs (that call passes bypassRestoreGuard: true).
    // Anything else - the periodic timer or a manual trigger - must wait,
    // otherwise it could race the restore and pull stale data back down.
    if (!bypassRestoreGuard && ref.read(restoreSyncGuardProvider)) {
      if (!silent && l10n != null) {
        botToast(l10n.sync_restore_in_progress, second: 3);
      }
      return false;
    }
    if (!silent && l10n != null) {
      botToast(l10n.sync_starting, second: 2);
    }
    final progress = ref.read(syncProgressProvider(syncId: syncId).notifier);
    _allowRestore = bypassRestoreGuard;
    _serverAtStart = _getServer();
    _tokenAtStart = _getAccessToken();
    final idle = _syncIdle = Completer<void>();
    progress.begin();
    BackgroundWork.begin(BackgroundWorkKind.sync);
    try {
      if (!await _apiClient.checkVersion(_getServer())) {
        if (!silent && l10n != null) {
          botToast(l10n.sync_failed, second: 5);
        }
        return false;
      }
      if (!ref.mounted) return false;
      // Cheap safety net: covers a row created earlier in this same running
      // session, which the once-at-launch sweep in main.dart couldn't have
      // seen yet. See lib/utils/client_id.dart.
      await DatabaseWorker.instance.run<void>('backfill', null);
      if (!ref.mounted) return false;

      final notifier = ref.read(synchingProvider(syncId: syncId).notifier);
      final ok = upload
          ? await _forceUpload(notifier)
          : download
          ? await _fullDownload(notifier)
          : await _incrementalSync(notifier);

      if (!ok) {
        if (!silent && l10n != null) {
          botToast(l10n.sync_failed, second: 5);
        }
        return false;
      }
      // No invalidate here: the notifier's setters already hold the new
      // since/lastSync in memory, and the saves are still queued, so
      // re-reading the row got the old checkpoint back.
      if (!silent && l10n != null) {
        botToast(l10n.sync_finished, second: 2);
      }
      return true;
    } catch (error) {
      if (!silent) {
        botToast(error.toString(), second: 5);
      }
      return false;
    } finally {
      try {
        progress.finish();
        BackgroundWork.end(BackgroundWorkKind.sync);
      } finally {
        _syncIdle = null;
        idle.complete();
      }
    }
  }

  // ------------------------------------------------------------------
  // Incremental sync: the normal path. One request handles every entity at
  // once; a request pages on its own (via cursors/sessionToken/hasMore)
  // until every entity has fully caught up, then saves the new `since`.
  // ------------------------------------------------------------------

  Future<bool> _incrementalSync(Synching notifier) async {
    final prefs = ref.read(synchingProvider(syncId: syncId));
    return _syncLoop(
      notifier,
      since: prefs.since ?? 0,
      changed: await DatabaseWorker.instance.run<ChangedRows>(
        'collect',
        prefs.since ?? 0,
      ),
    );
  }

  /// Sends [changed] in chunks while paging through what the server has
  /// since [since], then saves the new `since`. With no [changed], it only
  /// pulls. The loop itself lives in runSyncLoop so tests drive the same code.
  Future<bool> _syncLoop(
    Synching notifier, {
    required int since,
    ChangedRows? changed,
  }) {
    final progress = ref.read(syncProgressProvider(syncId: syncId).notifier);
    return runSyncLoop(
      since: since,
      changed: changed,
      maxRowsPerEntity: _maxRowsPerEntity,
      post: _postSync,
      apply: _applyPulledEntities,
      canContinue: _canContinue,
      currentCheckpoint: () =>
          ref.read(synchingProvider(syncId: syncId)).since ?? 0,
      saveCheckpoint: (since, lastSync) {
        // Only a finished round reaches here; a page of one that later failed
        // must not mark the server's changes as already pulled.
        _serverSyncedAt = max(_serverSyncedAt, _responseSyncedAt ?? 0);
        notifier.setSince(since);
        notifier.setLastSync(lastSync);
      },
      onChunksPlanned: progress.addTotal,
      onChunkSent: () => progress.addDone(1),
      onResponse: (response) {
        _responseSyncedAt = response['syncedAt'] as int?;
        _trackDownloadProgress(progress, response);
      },
    );
  }

  bool _canContinue() =>
      ref.mounted &&
      (_allowRestore || !ref.read(restoreSyncGuardProvider)) &&
      _getServer() == _serverAtStart &&
      _getAccessToken() == _tokenAtStart;

  // Adds this response's contribution to the progress bar using docs/sync_api.md's totalCounts and per-page row counts.
  void _trackDownloadProgress(
    SyncProgress progress,
    Map<String, dynamic> response,
  ) {
    final totalCounts = response['totalCounts'] as Map?;
    if (totalCounts != null) {
      final sum = totalCounts.values.fold<int>(0, (a, b) => a + (b as int));
      progress.addTotal(sum);
    }
    progress.addDone(syncResponseRowCount(response));
  }

  // ------------------------------------------------------------------
  // "Upload only": local data should win. Every local row is sent, with its
  // wire `updatedAt` forced to now so it beats whatever the server holds,
  // batched like a normal upload. Deliberately does NOT delete anything on
  // the server that only exists there - diffing local against remote and
  // auto-deleting the difference would turn a client-side bug (or a fresh,
  // still-empty install) into a silent wipe of another device's data. This
  // narrows what the button promises versus the old server's full replace,
  // traded for not being a one-click way to destroy real data by accident.
  // ------------------------------------------------------------------

  Future<bool> _forceUpload(Synching notifier) async {
    final prefs = ref.read(synchingProvider(syncId: syncId));
    final now = DateTime.now().millisecondsSinceEpoch;
    return _syncLoop(
      notifier,
      since: prefs.since ?? 0,
      changed: await DatabaseWorker.instance.run<ChangedRows>(
        'collectAll',
        now,
      ),
    );
  }

  // ------------------------------------------------------------------
  // "Download only": pull everything the server has, merged in via the
  // normal newest-wins upsert rule (purely additive, never deletes). Same
  // reasoning as _forceUpload for why this isn't a literal mirror: wiping
  // local rows the server doesn't happen to know about is a real way to
  // lose data over one dropped page or a server-side gap, for no upside
  // over just leaving them alone.
  // ------------------------------------------------------------------

  Future<bool> _fullDownload(Synching notifier) =>
      _syncLoop(notifier, since: 0);

  // ------------------------------------------------------------------
  // Wire transport
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>?> _postSync(Map<String, dynamic> body) =>
      _apiClient.postSync(_getServer(), _getAccessToken(), body);

  String _getAccessToken() {
    if (!ref.mounted) return "";
    final syncPrefs = ref.read(synchingProvider(syncId: syncId));
    return syncPrefs.authToken ?? "";
  }

  String _getServer() {
    if (!ref.mounted) return "";
    final syncPrefs = ref.read(synchingProvider(syncId: syncId));
    return syncPrefs.server ?? "";
  }

  // ------------------------------------------------------------------
  // Applying a response's pulled entities to local storage, then
  // invalidating whatever app state depends on settings if they changed.
  // ------------------------------------------------------------------

  Future<void> _applyPulledEntities(Map<String, dynamic> response) async {
    final settingsChanged = await DatabaseWorker.instance.run<bool>(
      'apply',
      response,
    );
    if (settingsChanged) _invalidateSettingsDerivedProviders();
  }

  void _invalidateSettingsDerivedProviders() {
    if (!ref.mounted) return;
    ref.invalidate(followSystemThemeStateProvider);
    ref.invalidate(themeModeStateProvider);
    ref.invalidate(blendLevelStateProvider);
    ref.invalidate(flexSchemeColorStateProvider);
    ref.invalidate(pureBlackDarkModeStateProvider);
    ref.invalidate(tintSurfacesStateProvider);
    ref.invalidate(floatingNavigationBarStateProvider);
    ref.invalidate(showUpdatesBadgeStateProvider);
    ref.invalidate(l10nLocaleStateProvider);
    ref.invalidate(extensionsRepoStateProvider(ItemType.manga));
    ref.invalidate(extensionsRepoStateProvider(ItemType.anime));
    ref.invalidate(extensionsRepoStateProvider(ItemType.novel));
  }
}

/// Triggers auto sync if sync is enabled, user is logged in, autoSyncFrequency > 0,
/// and enough time has elapsed since lastSync.
///
/// [minIntervalMs] replaces the auto sync frequency as the wait since the last
/// sync; [ignoreLock] syncs even while the app is locked.
Future<void> autoSyncIfDue(
  dynamic ref, {
  int syncId = 1,
  int? minIntervalMs,
  bool ignoreLock = false,
}) async {
  if (!ignoreLock && !ref.read(appUnlockedStateProvider)) return;

  final syncPrefs = ref.read(synchingProvider(syncId: syncId));
  if (!syncPrefs.syncOn) return;
  final authToken = syncPrefs.authToken;
  if (authToken == null || authToken.isEmpty) return;

  final autoSyncFrequency = syncPrefs.autoSyncFrequency;
  if (autoSyncFrequency <= 0) return;

  final now = DateTime.now().millisecondsSinceEpoch;
  final lastSync = syncPrefs.lastSync ?? 0;
  final elapsedMs = now - lastSync;
  if (elapsedMs < (minIntervalMs ?? autoSyncFrequency * 1000)) return;

  if (ref.read(syncProgressProvider(syncId: syncId)).active) return;
  if (ref.read(restoreSyncGuardProvider)) return;

  await ref
      .read(syncServerProvider(syncId: syncId).notifier)
      .startSync(null, true);
}

/// Syncs as the app leaves or comes back to the screen, so where reading
/// stopped on one device is already on the server when the other one opens.
/// Waiting for the auto sync interval left the other device on old progress.
Future<void> handoffSync(dynamic ref, {required bool leaving}) async {
  if (leaving) {
    // Readers save their position on `paused`, which comes after `hidden`.
    await Future.delayed(const Duration(seconds: 1));
    await dbWriteQueue.whenIdle();
    // The app may have locked as it left; it was in use until now.
    return autoSyncIfDue(ref, minIntervalMs: 0, ignoreLock: true);
  }
  // A desktop window resumes on every refocus; this keeps that to one pull.
  return autoSyncIfDue(ref, minIntervalMs: 30 * 1000);
}

/// Listens to the sync server's change feed while the app is on screen, so a
/// reading position saved on another device is pulled within seconds.
///
/// It follows the auto-sync settings: no feed unless sync is on, logged in
/// and auto sync has an interval, since each event starts a sync the user
/// would otherwise only get from the timer. In the background the feed is
/// closed - a long-lived socket on Android keeps the radio awake - and
/// handoffSync pulls once when the app comes back.
class SyncPush {
  SyncPush(this._ref, {this.syncId = 1}) {
    _scheduler = SyncPushScheduler(
      watermark: () =>
          _ref.read(syncServerProvider(syncId: syncId).notifier).pushWatermark
              as int,
      isSyncing: () =>
          _ref.read(syncProgressProvider(syncId: syncId)).active as bool,
      runSync: () => autoSyncIfDue(_ref, syncId: syncId, minIntervalMs: 0),
      lastSyncAt: () =>
          (_ref.read(synchingProvider(syncId: syncId)).lastSync as int?) ?? 0,
    );
    _stream = SyncEventStream(
      clientFactory: MClient.plain,
      onSync: _scheduler.onSync,
      onConnected: ({required reconnect}) {
        // The first feed after launch is covered by the launch sync.
        if (reconnect || _resumed) _scheduler.requestSync();
        _resumed = false;
      },
    );
  }

  final dynamic _ref;
  final int syncId;
  late final SyncPushScheduler _scheduler;
  late final SyncEventStream _stream;
  bool _foreground = true;
  bool _resumed = false;

  /// Opens, keeps or closes the feed for the current sync settings. Cheap to
  /// call on every settings change: an unchanged server and login is a no-op.
  void update({bool? foreground}) {
    if (foreground == true && !_foreground) _resumed = true;
    _foreground = foreground ?? _foreground;
    final prefs = _ref.read(synchingProvider(syncId: syncId));
    final server = (prefs.server as String?) ?? '';
    final token = (prefs.authToken as String?) ?? '';
    final wanted =
        _foreground &&
        prefs.syncOn == true &&
        (prefs.autoSyncFrequency as int) > 0 &&
        server.isNotEmpty &&
        token.isNotEmpty;
    if (wanted) {
      _stream.start(
        server.endsWith('/') ? server.substring(0, server.length - 1) : server,
        token,
      );
    } else {
      dispose();
    }
  }

  void dispose() {
    _stream.stop();
    _scheduler.cancel();
  }
}

/// Rows one sync response carries, counted the way the server's totalCounts
/// counts them: every pulled entity page plus the deletions.
///
/// totalCounts includes the deletions, which arrive grouped by entity under
/// `tombstones`. Leaving them out kept the progress bar short of 100 % (it
/// stalled in the 90s) on any sync that carried deletions.
@visibleForTesting
int syncResponseRowCount(Map<String, dynamic> response) {
  const pagedKeys = [
    'categories',
    'manga',
    'chapters',
    'tracks',
    'histories',
    'updates',
  ];
  final pageRows = pagedKeys.fold<int>(
    0,
    (a, key) => a + ((response[key] as List?)?.length ?? 0),
  );
  final tombstones = response['tombstones'];
  final deletedRows = tombstones is Map
      ? tombstones.values.fold<int>(
          0,
          (a, ids) => a + (ids is List ? ids.length : 0),
        )
      : 0;
  return pageRows + deletedRows;
}
