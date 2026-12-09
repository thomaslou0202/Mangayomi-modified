import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/eval/interface.dart';
import 'package:mangayomi/eval/lib.dart';
import 'package:mangayomi/models/source.dart';

/// Keeps a few extension services alive between calls in one isolate, so a
/// run of requests to the same source does not rebuild its QuickJS engine and
/// re-evaluate the whole extension every time.
///
/// The extension worker used to make a service per request and dispose it
/// right after. For a JavaScript or LNReader source that meant a new QuickJS
/// runtime, the bridge setup and a full parse of the source for every page of
/// a catalogue or every chapter opened, even when the same source was asked
/// again a second later.
///
/// What is kept, and for how long, is bounded on purpose: each engine holds
/// several MB of native memory the Dart GC cannot see. At most [capacity]
/// services stay warm (least recently used goes first), and one left unused
/// for [idleTimeout] is disposed, so a worker that goes quiet gives all of its
/// native memory back.
///
/// Only QuickJS-backed services are kept ([isWarmable]). The others either do
/// not own an engine (Mihon talks to a proxy) or must not leave the root
/// isolate (Aidoku), and keep the old one-service-per-call behaviour.
class WarmServiceCache {
  WarmServiceCache({
    this.capacity = defaultCapacity,
    this.idleTimeout = defaultIdleTimeout,
    ExtensionService Function(Source source, String proxyServer)? create,
  }) : assert(capacity > 0),
       _create = create ?? getExtensionService;

  /// Warm services per worker. The pool has four workers, so this bounds the
  /// app to eight warm engines: enough for the source being browsed and one
  /// more (a download running in the background, say), without the memory of
  /// every source visited in a session.
  static const defaultCapacity = 2;

  /// How long a warm service may sit unused before its engine is freed.
  /// Long enough to cover paging through a catalogue or reading chapter after
  /// chapter, short enough that a source opened once does not hold memory for
  /// the rest of the session.
  static const defaultIdleTimeout = Duration(minutes: 2);

  final int capacity;
  final Duration idleTimeout;
  final ExtensionService Function(Source source, String proxyServer) _create;

  // Insertion order is recency: the first entry is the least recently used.
  final LinkedHashMap<String, _WarmEntry> _idle = LinkedHashMap();

  /// Whether services for [source] are worth keeping warm.
  static bool isWarmable(Source source) =>
      source.sourceCodeLanguage == SourceCodeLanguage.javascript ||
      source.sourceCodeLanguage == SourceCodeLanguage.lnreader;

  /// Warm services waiting for their next call.
  @visibleForTesting
  int get length => _idle.length;

  /// Runs [action] with a service for [source], reusing a warm one when the
  /// source is unchanged.
  ///
  /// [fingerprint] is anything else a warm service would have captured when
  /// it was built and that must start a fresh one when it changes: the
  /// source's preferences (a source may read them once, in its constructor)
  /// and network settings (its HTTP clients are built once per engine).
  ///
  /// A call that throws discards its service rather than keeping it: the
  /// error may be the engine hitting a QuickJS limit, and an engine stopped
  /// mid-way is not one to hand to the next call.
  Future<T> run<T>(
    Source source,
    String proxyServer,
    Future<T> Function(ExtensionService service) action, {
    String fingerprint = '',
  }) async {
    if (!isWarmable(source)) {
      final service = _create(source, proxyServer);
      try {
        return await action(service);
      } finally {
        service.dispose();
      }
    }
    final key = _keyFor(source, proxyServer, fingerprint);
    // Taken out of the map while in use, so a second call for the same source
    // that overlaps this one builds its own service instead of sharing an
    // engine mid-call. The pool sends a worker one call at a time, so that
    // only happens on the root-isolate path, if ever.
    final entry = _idle.remove(key)?..cancelTimer();
    final service = entry?.service ?? _create(source, proxyServer);
    final T result;
    try {
      result = await action(service);
    } catch (_) {
      service.dispose();
      rethrow;
    }
    _checkIn(key, source.id, service);
    return result;
  }

  /// Disposes every warm service. For when the isolate shuts down.
  void clear() {
    final entries = _idle.values.toList();
    _idle.clear();
    for (final entry in entries) {
      entry.cancelTimer();
      entry.service.dispose();
    }
  }

  void _checkIn(String key, int? sourceId, ExtensionService service) {
    // A service built for an older version of this source (or older settings)
    // will never match a key again; free it now rather than wait out the idle
    // timer while it holds an engine.
    final stale = _idle.entries
        .where((e) => e.key != key && e.value.sourceId == sourceId)
        .map((e) => e.key)
        .toList();
    for (final staleKey in stale) {
      _evict(staleKey);
    }

    // Two overlapping calls for the same source each built a service; keep
    // the one just used and free the other.
    _evict(key);

    final entry = _WarmEntry(service, sourceId);
    _idle[key] = entry;
    entry.timer = Timer(idleTimeout, () {
      // Only if the entry is still this one: it may have been taken by a call
      // and put back with a fresh timer meanwhile.
      if (identical(_idle[key], entry)) _evict(key);
    });

    while (_idle.length > capacity) {
      _evict(_idle.keys.first);
    }
  }

  void _evict(String key) {
    final entry = _idle.remove(key);
    if (entry == null) return;
    entry.cancelTimer();
    entry.service.dispose();
  }

  /// Everything the service bakes into its engine when it is built: the
  /// source code, and the source JSON a JavaScript source sees as
  /// `this.source` (base URL, API URL, additional params and so on).
  static String _keyFor(Source source, String proxyServer, String fingerprint) {
    final sourceJson = jsonEncode(source.toMSource().toJson());
    return [
      source.id,
      source.version,
      source.sourceCodeLanguage.index,
      source.sourceCode?.hashCode,
      sourceJson.hashCode,
      proxyServer,
      fingerprint,
    ].join('|');
  }
}

class _WarmEntry {
  _WarmEntry(this.service, this.sourceId);

  final ExtensionService service;
  final int? sourceId;
  Timer? timer;

  void cancelTimer() {
    timer?.cancel();
    timer = null;
  }
}
