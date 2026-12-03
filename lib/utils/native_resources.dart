/// Live counts of native resources (QuickJS engines and the like) that the
/// Dart garbage collector cannot see.
///
/// Forgetting to free one raises no Dart error; it just keeps native memory
/// until the process exits. Extension services are created per request, so a
/// single missed `dispose()` turns into a steady climb that only shows up as
/// RSS on a device. Counting acquisitions and releases makes that leak
/// testable (the count must return to zero) and visible in the memory overlay.
///
/// Counts are per isolate, since statics are. Extension workers report their
/// own count to the root isolate after each call (see [reportRemote]), so the
/// overlay can show the whole app rather than only the root isolate.
class NativeResources {
  NativeResources._();

  static final Map<String, int> _live = {};
  static final Map<Object, int> _remote = {};

  /// Records that one resource of [kind] was allocated in this isolate.
  static void acquired(String kind) {
    _live[kind] = (_live[kind] ?? 0) + 1;
  }

  /// Records that one resource of [kind] was freed in this isolate.
  ///
  /// Never goes below zero: callers guard against double frees themselves,
  /// and a negative count would hide a real leak elsewhere.
  static void released(String kind) {
    final current = _live[kind] ?? 0;
    if (current <= 1) {
      _live.remove(kind);
    } else {
      _live[kind] = current - 1;
    }
  }

  /// Live resources of [kind] in this isolate.
  static int liveOf(String kind) => _live[kind] ?? 0;

  /// All live resources in this isolate.
  static int get liveHere => _live.values.fold(0, (a, b) => a + b);

  /// Stores the latest count another isolate reported, keyed by whatever
  /// identifies it on this side (the worker object).
  static void reportRemote(Object reporter, int count) {
    if (count <= 0) {
      _remote.remove(reporter);
    } else {
      _remote[reporter] = count;
    }
  }

  /// Drops a reporter whose isolate is gone; its memory went with it.
  static void forgetRemote(Object reporter) => _remote.remove(reporter);

  /// What other isolates last reported, summed.
  static int get liveRemote => _remote.values.fold(0, (a, b) => a + b);

  /// This isolate plus the last reports from the others.
  static int get liveTotal => liveHere + liveRemote;
}
