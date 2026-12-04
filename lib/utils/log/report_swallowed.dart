import 'package:flutter/foundation.dart';
import 'package:mangayomi/utils/log/logger.dart';

/// One error that was caught and deliberately not rethrown.
class SwallowedError {
  const SwallowedError({
    required this.error,
    required this.stack,
    required this.context,
    required this.time,
  });

  final String error;
  final StackTrace? stack;
  final String? context;
  final DateTime time;
}

/// In-memory record of errors handed to [reportSwallowed].
///
/// Kept separate from [AppLogger] because the log file only exists when the
/// user enabled logs; this ring buffer is always there so a debug screen (or a
/// test) can still see what was swallowed during this session.
class SwallowedErrors {
  SwallowedErrors._();

  static const maxRecent = 50;

  // A catch inside a per-frame or per-page loop can fire thousands of times.
  // Logging every occurrence would flood logs.txt (which is truncated at
  // 100 KB) and push out the useful lines, so each call site is written out
  // only for its first few occurrences and counted after that.
  static const maxLoggedPerSite = 5;

  static final List<SwallowedError> _recent = [];
  static final Map<String, int> _perSite = {};
  static int _total = 0;

  /// Most recent swallowed errors, oldest first.
  static List<SwallowedError> get recent => List.unmodifiable(_recent);

  /// Number of [reportSwallowed] calls in this isolate since start (or reset).
  static int get total => _total;

  @visibleForTesting
  static void resetForTest() {
    _recent.clear();
    _perSite.clear();
    _total = 0;
  }
}

/// Records an exception that the caller catches and intentionally does not
/// rethrow, without changing the caller's control flow.
///
/// Use this instead of an empty `catch (_) {}`: the old empty blocks left no
/// trace at all, so failures such as a cache file that could not be deleted or
/// a source filter list that failed to parse were invisible when debugging.
/// If an exception is genuinely expected and uninteresting, keep the catch but
/// write a comment inside it explaining why;
/// `test/core/quality/empty_catch_test.dart` only lets the number of empty
/// catch blocks go down.
///
/// Never throws. Safe to call from worker isolates (the entry stays local to
/// that isolate).
void reportSwallowed(Object error, StackTrace? stack, {String? context}) {
  try {
    SwallowedErrors._total++;
    final text = error.toString();
    final site = '${context ?? ''}|${error.runtimeType}';
    final seen = (SwallowedErrors._perSite[site] ?? 0) + 1;
    SwallowedErrors._perSite[site] = seen;

    SwallowedErrors._recent.add(
      SwallowedError(
        error: text,
        stack: stack,
        context: context,
        time: DateTime.now(),
      ),
    );
    if (SwallowedErrors._recent.length > SwallowedErrors.maxRecent) {
      SwallowedErrors._recent.removeAt(0);
    }

    if (seen > SwallowedErrors.maxLoggedPerSite) return;
    final where = context == null ? '' : '[$context] ';
    final suppressed = seen == SwallowedErrors.maxLoggedPerSite
        ? ' (further occurrences from this site are not logged)'
        : '';
    final message = 'Swallowed: $where$text$suppressed';
    debugPrint(message);
    AppLogger.log(
      stack == null ? message : '$message\n$stack',
      logLevel: LogLevel.warning,
    );
  } catch (_) {
    // Reporting must never turn a handled error into an unhandled one.
  }
}
