/// Reading what a JS source reported when it went wrong.
///
/// `flutter_qjs` reports a failure by returning a `JsEvalResult` with `isError`
/// set. It does not throw. Code that ignores the returned value therefore
/// cannot tell a working source from a broken one, which is how a source that
/// failed to evaluate ended up looking like a source that returned nothing:
/// "Video list is empty" (#873).
library;

import 'package:flutter_qjs/js_eval_result.dart';
import 'package:mangayomi/eval/js_runtime.dart';

/// Whether [message] is the base class saying a source does not implement an
/// optional method, rather than the source going wrong.
///
/// `MProvider` throws `"<name> not implemented"` on purpose for anything a
/// source chooses not to define, and falling back to a default there is
/// correct. Everything else has to reach the reader.
bool isNotImplementedError(String message) =>
    message.contains('not implemented');

/// What to tell the reader when a source fails.
///
/// Names the source and repeats what it actually said. The old behaviour was
/// either silence or a JSON parse failure, neither of which says which source
/// broke, or why, or that the problem is the source at all.
String jsExtensionErrorMessage({
  required String sourceName,
  required String whileDoing,
  required String reported,
}) {
  final detail = jsLimitExplanation(reported) ?? reported.trim();
  return 'Extension "$sourceName" failed while $whileDoing'
      '${detail.isEmpty ? '' : ': $detail'}';
}

/// Plain words for a QuickJS limit from `js_runtime.dart` being hit, or null
/// when [reported] is an ordinary source error.
///
/// QuickJS only says "InternalError: interrupted" or "out of memory", which
/// reads like the app broke. The reader needs to know the source was stopped
/// on purpose, and that retrying the same source will not help.
String? jsLimitExplanation(String reported) {
  if (reported.contains('InternalError: interrupted')) {
    return 'it ran for more than ${jsRuntimeTimeout.inSeconds} seconds '
        'without finishing and was stopped (the source may be stuck in a loop)';
  }
  if (reported.contains('InternalError: out of memory')) {
    return 'it tried to use more than '
        '${jsRuntimeMemoryLimit ~/ (1024 * 1024)} MB of memory and was stopped';
  }
  if (reported.contains('InternalError: stack overflow')) {
    return 'it recursed too deeply and was stopped';
  }
  return null;
}

/// Turns an error that hit a QuickJS limit into one that says so, or returns
/// null so the caller rethrows the original untouched.
///
/// Awaited calls do not come back as an `isError` result: `handlePromise`
/// throws the engine's error (or completes with the rejected result) instead,
/// and services that fall back to a default on any failure would otherwise
/// hide a stopped source behind an empty list.
JsLimitExceededException? jsLimitException(
  Object error, {
  required String sourceName,
  required String whileDoing,
}) {
  final reported = _reportedText(error);
  if (jsLimitExplanation(reported) == null) return null;
  return JsLimitExceededException(
    jsExtensionErrorMessage(
      sourceName: sourceName,
      whileDoing: whileDoing,
      reported: reported,
    ),
  );
}

/// A source stopped by a QuickJS limit. Its own type so that code which falls
/// back to a default on any failure can let this one through.
class JsLimitExceededException implements Exception {
  final String message;
  const JsLimitExceededException(this.message);

  @override
  String toString() => message;
}

String _reportedText(Object error) {
  // A rejected promise arrives as the JsEvalResult itself; its toString() is
  // not the message.
  if (error is JsEvalResult) return error.stringResult;
  return error.toString();
}
