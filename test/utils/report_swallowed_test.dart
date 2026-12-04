import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/log/report_swallowed.dart';

void main() {
  setUp(SwallowedErrors.resetForTest);
  tearDown(SwallowedErrors.resetForTest);

  test('records the error and context without throwing', () {
    final stack = StackTrace.current;
    reportSwallowed(const FormatException('bad'), stack, context: 'parse');

    expect(SwallowedErrors.total, 1);
    final entry = SwallowedErrors.recent.single;
    expect(entry.error, contains('bad'));
    expect(entry.context, 'parse');
    expect(entry.stack, same(stack));
  });

  test('works without a stack trace or context', () {
    reportSwallowed(StateError('x'), null);
    expect(SwallowedErrors.total, 1);
    expect(SwallowedErrors.recent.single.context, isNull);
  });

  test('keeps counting after the per-site log cap and bounds the buffer', () {
    final calls = SwallowedErrors.maxRecent + 20;
    for (var i = 0; i < calls; i++) {
      reportSwallowed(StateError('loop $i'), null, context: 'hot loop');
    }

    expect(SwallowedErrors.total, calls);
    expect(SwallowedErrors.recent, hasLength(SwallowedErrors.maxRecent));
    // Oldest entries are dropped first.
    expect(SwallowedErrors.recent.last.error, contains('loop ${calls - 1}'));
    expect(SwallowedErrors.recent.first.error, contains('loop 20'));
  });

  test('an error whose toString throws is still swallowed', () {
    expect(() => reportSwallowed(_Throwing(), null), returnsNormally);
  });
}

class _Throwing {
  @override
  String toString() => throw StateError('toString failed');
}
