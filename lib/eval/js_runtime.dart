import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_qjs/flutter_qjs.dart' hide getJavascriptRuntime;
import 'package:mangayomi/utils/native_resources.dart';

// Limits for every QuickJS engine an extension runs in. Without them a broken
// or hostile source could loop forever or allocate until the worker isolate
// (and on Android the whole app) was killed, and nothing told the reader why.
// They are constants on purpose rather than settings: no reader can pick a
// sensible number, and a source that needs more than this is broken.

/// Native stack for the engine. Deep recursion past it is a JS
/// `InternalError: stack overflow`, not a crash of the worker thread.
const jsRuntimeStackSize = 4 * 1024 * 1024;

/// Heap the engine may allocate. Generous: LNReader sources build a cheerio
/// DOM of a whole chapter page inside the engine, which is tens of MB at most.
/// Past it the allocation fails with `InternalError: out of memory` and the
/// engine stays usable.
const jsRuntimeMemoryLimit = 256 * 1024 * 1024;

/// How long one synchronous stretch of JS may run before it is interrupted
/// with `InternalError: interrupted`. flutter_qjs restarts the clock on every
/// evaluate() and every pending job, so time spent awaiting HTTP in Dart does
/// not count; only JS that never yields does. The clock is C `clock()`, which
/// on Linux and Android is CPU time of the whole process, so a busy app hits
/// the limit sooner than the wall clock says. Hence the wide margin: real
/// sources finish a stretch in well under a second.
const jsRuntimeTimeout = Duration(seconds: 20);

/// Replaces [jsRuntimeTimeout] for runtimes created afterwards, so a test can
/// prove a loop is interrupted without burning 20 s of CPU.
@visibleForTesting
Duration? debugJsRuntimeTimeoutOverride;

/// [NativeResources] kind for a QuickJS engine.
const quickJsResourceKind = 'quickjs';

// Marks runtimes that have been counted and not yet freed. An Expando rather
// than a Set so that tracking does not itself keep a leaked runtime's Dart
// object alive, and so a second dispose of the same runtime is not counted
// twice (the engine id is only a hashCode, which can collide).
final Expando<bool> _counted = Expando('liveQuickJsRuntime');

/// Creates the QuickJS runtime every JS-based extension path uses. Free it
/// with [disposeJsRuntime], never `runtime.dispose()` directly, or the live
/// count in [NativeResources] (and the leak test built on it) goes wrong.
JavascriptRuntime getJavascriptRuntime({
  Map<String, dynamic>? extraArgs = const {},
}) {
  final JavascriptRuntime runtime = QuickJsRuntime2(
    stackSize: jsRuntimeStackSize,
    memoryLimit: jsRuntimeMemoryLimit,
    timeout: (debugJsRuntimeTimeoutOverride ?? jsRuntimeTimeout).inMilliseconds,
  );
  runtime.enableHandlePromises();
  _counted[runtime] = true;
  NativeResources.acquired(quickJsResourceKind);
  return runtime;
}

/// Frees a runtime from [getJavascriptRuntime]: the QuickJS engine (native
/// memory, several MB with a source loaded) and the message handlers the
/// runtime registers in a static map, which hold on to the service and its
/// source code. Services used to drop the runtime without this, and the
/// worker makes a service per request, so the engines piled up.
void disposeJsRuntime(JavascriptRuntime runtime) {
  JavascriptRuntime.channelFunctionsRegistered.remove(
    runtime.getEngineInstanceId(),
  );
  try {
    runtime.dispose();
  } finally {
    if (_counted[runtime] == true) {
      _counted[runtime] = null;
      NativeResources.released(quickJsResourceKind);
    }
  }
}

/// QuickJS engines alive in this isolate.
int get liveJsRuntimes => NativeResources.liveOf(quickJsResourceKind);

/// Waits for an async extension call, driving the engine's job queue until it
/// settles. Use it instead of flutter_qjs's `handlePromise`, which polls by
/// having every 20 ms poll await the next one: a call that ran a minute (a
/// slow source paging through a chapter) built a chain thousands of futures
/// deep, and completing it overflowed the Dart stack. That error was uncaught,
/// so it killed the worker isolate, and the next request sent to it hung until
/// the pool's three-minute timeout. A periodic timer polls without the chain.
Future<JsEvalResult> awaitJsResult(
  JavascriptRuntime runtime,
  JsEvalResult evaluated,
) async {
  final pending = evaluated.rawResult;
  // QuickJsRuntime2 hands async results over as a Dart Future; anything else
  // keeps the library's own handling.
  if (pending is! Future) return runtime.handlePromise(evaluated);
  final pump = Timer.periodic(
    const Duration(milliseconds: 20),
    (_) => runtime.executePendingJob(),
  );
  try {
    final value = await pending;
    return JsEvalResult('$value', pending);
  } finally {
    pump.cancel();
  }
}
