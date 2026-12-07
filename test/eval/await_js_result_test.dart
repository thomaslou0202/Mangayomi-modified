import 'dart:async';

import 'package:flutter_qjs/flutter_qjs.dart' hide getJavascriptRuntime;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/js_runtime.dart';

// flutter_qjs's handlePromise polled with every 20 ms poll awaiting the next,
// so a call that ran for a minute or two left a future chain thousands deep.
// Completing it overflowed the Dart stack in the worker isolate and killed it.
// testWidgets runs on fake time, so two minutes of polling take no real time.

void main() {
  late JavascriptRuntime runtime;

  setUp(() => runtime = getJavascriptRuntime());

  tearDown(
    () => runZoned(
      () => disposeJsRuntime(runtime),
      // flutter_qjs prints a "reference leak" report from every dispose.
      zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
    ),
  );

  Future<JsEvalResult> callWaitingOnDart(Duration wait, {Object? error}) {
    runtime.onMessage(
      'slow',
      (dynamic _) => Future.delayed(wait, () {
        if (error != null) throw error;
        return 'done';
      }),
    );
    return runtime.evaluateAsync(
      '(async () => await sendMessage("slow", "[]"))()',
    );
  }

  testWidgets('a call that runs for minutes completes without overflowing', (
    tester,
  ) async {
    final evaluated = await callWaitingOnDart(const Duration(minutes: 2));
    JsEvalResult? result;
    unawaited(awaitJsResult(runtime, evaluated).then((r) => result = r));

    for (var i = 0; i < 125 && result == null; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    // The old poller's chain only unwound on the poll after completion.
    await tester.pump(const Duration(seconds: 1));

    expect(result?.stringResult, 'done');
  });

  testWidgets('a failing call still throws to the caller', (tester) async {
    final evaluated = await callWaitingOnDart(
      const Duration(seconds: 1),
      error: StateError('source failed'),
    );
    Object? error;
    unawaited(
      awaitJsResult(runtime, evaluated).then<void>(
        (_) {},
        onError: (Object e) => error = e,
      ),
    );

    for (var i = 0; i < 5 && error == null; i++) {
      await tester.pump(const Duration(seconds: 1));
    }

    expect(error, isNotNull);
  });
}
