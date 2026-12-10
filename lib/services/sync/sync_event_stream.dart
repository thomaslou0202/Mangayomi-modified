// Client side of the sync-server's change feed, `GET /api/sync/v1/events`
// (docs/sync_api.md, "Change events (SSE)" in the sync-server repo). The
// server pushes `event: sync` with `{"syncedAt": N}` after it commits a
// change, so another device's reading position arrives in seconds instead of
// after the next auto-sync interval or a resume.
//
// Like SyncApiClient this knows nothing about Isar or Riverpod: it only turns
// (server, token) into callbacks, and takes its HTTP client and timings as
// parameters so tests can drive it with a fake stream instead of a server.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:mangayomi/utils/error_toast.dart';

/// One dispatched Server-Sent Event.
class SseEvent {
  const SseEvent({required this.event, required this.data, this.retry});

  final String event;
  final String data;

  /// The `retry:` reconnection delay the server asked for, when the event
  /// block carried one.
  final Duration? retry;
}

/// Splits a `text/event-stream` body into events, following the WHATWG
/// parsing rules the server relies on: `:` lines are comments (the 25 s
/// heartbeat), a blank line dispatches, `data:` lines join with `\n`, and a
/// single space after the colon is dropped. A block with only `retry:` still
/// yields an event (with empty [SseEvent.event]) so the caller learns the
/// delay; the server sends `retry: 5000` alone right after connecting.
class SseParser {
  String _event = '';
  final _data = <String>[];
  Duration? _retry;
  bool _hasData = false;

  /// Feeds one line (without its terminator) and returns the event it
  /// completes, if any.
  SseEvent? addLine(String line) {
    if (line.isEmpty) return _dispatch();
    if (line.startsWith(':')) return null;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        _event = value;
      case 'data':
        _data.add(value);
        _hasData = true;
      case 'retry':
        final ms = int.tryParse(value);
        if (ms != null) _retry = Duration(milliseconds: ms);
    }
    return null;
  }

  SseEvent? _dispatch() {
    final retry = _retry;
    final result = _hasData || retry != null
        ? SseEvent(
            event: _hasData ? (_event.isEmpty ? 'message' : _event) : '',
            data: _data.join('\n'),
            retry: retry,
          )
        : null;
    _event = '';
    _data.clear();
    _retry = null;
    _hasData = false;
    return result;
  }
}

/// Decodes the `syncedAt` of a `sync` event, or null for anything else.
int? syncedAtOf(SseEvent event) {
  if (event.event != 'sync') return null;
  try {
    final body = jsonDecode(event.data);
    if (body is Map && body['syncedAt'] is int) return body['syncedAt'] as int;
  } on FormatException {
    // A malformed payload is dropped; the next event or reconnect still syncs.
  }
  return null;
}

/// Keeps one connection to the change feed open and reconnects when it drops.
///
/// 401 means the stored login no longer works, so it stops instead of
/// hammering the server; the next [start] (a new login, or the app coming
/// back to the foreground) tries again. Any other failure, including 429
/// (this account already has 10 feeds open), waits and retries, doubling the
/// wait up to [maxBackoff] so a server that keeps refusing is not polled
/// every few seconds forever.
class SyncEventStream {
  SyncEventStream({
    required this.onSync,
    required this.onConnected,
    http.Client Function()? clientFactory,
    this.baseRetry = const Duration(seconds: 5),
    this.maxBackoff = const Duration(minutes: 5),
    this.idleTimeout = const Duration(seconds: 75),
  }) : _clientFactory = clientFactory ?? http.Client.new;

  /// A `sync` event arrived carrying the server's commit time.
  final void Function(int syncedAt) onSync;

  /// The feed (re)opened. [reconnect] is true when an earlier connection of
  /// this same [start] had dropped: events sent in the gap were missed.
  final void Function({required bool reconnect}) onConnected;

  final http.Client Function() _clientFactory;
  final Duration baseRetry;
  final Duration maxBackoff;

  /// The server pings every 25 s; nothing for this long means the socket
  /// died without a close (sleeping laptop, switched network).
  final Duration idleTimeout;

  http.Client? _client;
  StreamSubscription<String>? _subscription;
  Timer? _retryTimer;
  Timer? _idleTimer;

  /// Bumped by [start]/[stop] so callbacks of an abandoned connection
  /// (a request still in flight when the user logged out) do nothing.
  int _generation = 0;
  String _server = '', _token = '';
  Duration _retry = Duration.zero;
  int _failures = 0;
  bool _everConnected = false;

  bool get isRunning => _server.isNotEmpty;

  /// Opens the feed for [server] with [token]. Calling it again with the same
  /// pair while running is a no-op, so lifecycle and settings listeners can
  /// call it freely.
  void start(String server, String token) {
    if (isRunning && server == _server && token == _token) return;
    stop();
    _server = server;
    _token = token;
    _retry = baseRetry;
    _connect(_generation);
  }

  void stop() {
    _generation++;
    _server = '';
    _token = '';
    _failures = 0;
    _everConnected = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _closeConnection();
  }

  void _closeConnection() {
    _idleTimer?.cancel();
    _idleTimer = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    // Closing the client is what aborts a response body that is still open.
    _client?.close();
    _client = null;
  }

  Future<void> _connect(int generation) async {
    final client = _client = _clientFactory();
    try {
      final request =
          http.Request('GET', Uri.parse('$_server/api/sync/v1/events'))
            ..headers.addAll({
              'Accept': 'text/event-stream',
              'Cache-Control': 'no-cache',
              'Cookie': 'id=$_token',
            });
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (generation != _generation) return;
      if (response.statusCode == 401) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        stop();
        return;
      }
      if (response.statusCode != 200) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        _scheduleReconnect(generation);
        return;
      }

      final reconnect = _everConnected;
      _everConnected = true;
      _failures = 0;
      final parser = SseParser();
      _resetIdleTimer(generation);
      _subscription = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (generation != _generation) return;
              _resetIdleTimer(generation);
              final event = parser.addLine(line);
              if (event == null) return;
              if (event.retry != null) _retry = event.retry!;
              final syncedAt = syncedAtOf(event);
              if (syncedAt != null) onSync(syncedAt);
            },
            onError: (Object _) => _scheduleReconnect(generation),
            onDone: () => _scheduleReconnect(generation),
            cancelOnError: true,
          );
      onConnected(reconnect: reconnect);
    } catch (error, stackTrace) {
      if (generation != _generation) return;
      recordError(error, stack: stackTrace, source: 'sync_event_stream');
      _scheduleReconnect(generation);
    }
  }

  void _resetIdleTimer(int generation) {
    _idleTimer?.cancel();
    _idleTimer = Timer(idleTimeout, () => _scheduleReconnect(generation));
  }

  void _scheduleReconnect(int generation) {
    if (generation != _generation || _retryTimer != null) return;
    _closeConnection();
    // Each failed attempt in a row doubles the wait; a successful connect
    // resets it, so a feed that dropped after a while is back within the
    // server's `retry` delay.
    final wait = _retry * pow(2, min(_failures, 6)).toInt();
    _failures++;
    _retryTimer = Timer(wait > maxBackoff ? maxBackoff : wait, () {
      _retryTimer = null;
      if (generation == _generation) _connect(generation);
    });
  }
}

/// Decides when a pushed `sync` event turns into a real sync.
///
/// The server also notifies the device that made the change, so an event no
/// newer than [watermark] - what this device already has - is its own echo
/// and is dropped. Several events close together (a reader saving page after
/// page on the other device) collapse into one sync after [debounce]. While a
/// sync is already running the pending event waits for it rather than being
/// dropped: that sync may have read the server before the pushed change
/// committed, and is then checked against the watermark it leaves behind.
class SyncPushScheduler {
  SyncPushScheduler({
    required this.watermark,
    required this.isSyncing,
    required this.runSync,
    required this.lastSyncAt,
    this.debounce = const Duration(seconds: 2),
  });

  final int Function() watermark;
  final bool Function() isSyncing;
  final Future<void> Function() runSync;

  /// When the last sync finished (ms since epoch), for [requestSync].
  final int Function() lastSyncAt;
  final Duration debounce;

  int? _pendingSyncedAt;
  int? _forceAfter;
  Timer? _timer;

  void onSync(int syncedAt) {
    if (syncedAt <= watermark()) return;
    _pendingSyncedAt = max(_pendingSyncedAt ?? 0, syncedAt);
    _arm();
  }

  /// Syncs once regardless of the watermark: after a reconnect, events sent
  /// while the feed was down are gone. A sync that finishes after this call -
  /// the resume sync handoffSync already started - covers the gap, so then
  /// this does nothing instead of pulling a second time.
  void requestSync({DateTime? now}) {
    _forceAfter ??= (now ?? DateTime.now()).millisecondsSinceEpoch;
    _arm();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pendingSyncedAt = null;
    _forceAfter = null;
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(debounce, _fire);
  }

  Future<void> _fire() async {
    _timer = null;
    if (isSyncing()) {
      _arm();
      return;
    }
    final pending = _pendingSyncedAt;
    final forceAfter = _forceAfter;
    final due =
        (forceAfter != null && lastSyncAt() < forceAfter) ||
        (pending != null && pending > watermark());
    _pendingSyncedAt = null;
    _forceAfter = null;
    if (!due) return;
    try {
      await runSync();
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'sync_push');
    }
  }
}
