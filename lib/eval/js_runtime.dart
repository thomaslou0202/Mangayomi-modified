import 'package:flutter_qjs/flutter_qjs.dart' hide getJavascriptRuntime;
import 'package:mangayomi/utils/native_resources.dart';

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
  final JavascriptRuntime runtime = QuickJsRuntime2(stackSize: 1024 * 1024 * 4);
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
