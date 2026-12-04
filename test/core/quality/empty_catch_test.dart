import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Empty catch blocks left in lib/. This number may only go down.
///
/// The one remaining block is inside the minified third-party
/// URLSearchParams polyfill in lib/eval/lnreader/js_polyfills.dart, which is
/// JavaScript source kept verbatim as a Dart string.
///
/// An empty `catch (_) {}` drops the error without a trace, which is what made
/// several cache and extension failures impossible to diagnose. Call
/// `reportSwallowed` (lib/utils/log/report_swallowed.dart) instead, or, if the
/// exception is genuinely expected, keep the catch and put a comment inside it
/// saying why. When you remove an empty catch, lower this number to match.
const _maxEmptyCatches = 1;

// `catch (e)`, `catch (e, st)`, followed by a body with nothing but
// whitespace. A comment inside the braces counts as a deliberate, explained
// catch and is not matched.
final _emptyCatch = RegExp(r'catch\s*\([^)]*\)\s*\{\s*\}');

/// Number of empty catch blocks in [source], ignoring whole-line comments
/// (commented-out code and doc comments that quote `catch (_) {}`).
int countEmptyCatches(String source) {
  var count = 0;
  for (final match in _emptyCatch.allMatches(source)) {
    // Only the line holding `catch` decides: dropping every comment line up
    // front would also empty out catches whose body is just an explanatory
    // comment, which are exactly the ones this test asks for.
    final lineStart = source.lastIndexOf('\n', match.start) + 1;
    final line = source.substring(lineStart, match.start);
    if (line.trimLeft().startsWith('//')) continue;
    count++;
  }
  return count;
}

bool _isScanned(String path) {
  final normalized = p.posix.joinAll(p.split(path));
  if (!normalized.endsWith('.dart')) return false;
  if (normalized.endsWith('.g.dart') || normalized.endsWith('.freezed.dart')) {
    return false;
  }
  // Generated or vendored code that is not edited by hand.
  const skipped = [
    'lib/l10n/generated/',
    'lib/src/rust/',
    'lib/services/http/rhttp/',
  ];
  return !skipped.any(normalized.contains);
}

void main() {
  test('countEmptyCatches only counts empty, uncommented catch blocks', () {
    expect(countEmptyCatches('try { a(); } catch (_) {}'), 1);
    expect(countEmptyCatches('try { a(); } catch (e, st) {\n  \n}'), 1);
    expect(countEmptyCatches('try {} on FormatException catch (e) {}'), 1);
    expect(
      countEmptyCatches('try { a(); } catch (_) {\n  // expected: why\n}'),
      0,
    );
    expect(
      countEmptyCatches('try { a(); } catch (e, st) {\n  report(e, st);\n}'),
      0,
    );
    expect(countEmptyCatches('//   } catch (_) {}'), 0);
    expect(countEmptyCatches('/// Use this instead of `catch (_) {}`.'), 0);
  });

  test('empty catch blocks in lib/ never increase', () {
    final found = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !_isScanned(entity.path)) continue;
      final count = countEmptyCatches(entity.readAsStringSync());
      if (count > 0) found.add('${p.normalize(entity.path)}: $count');
    }
    final total = found.fold<int>(
      0,
      (sum, line) => sum + int.parse(line.split(': ').last),
    );

    expect(
      total,
      lessThanOrEqualTo(_maxEmptyCatches),
      reason:
          'New empty catch blocks were added. Call reportSwallowed(e, st, '
          'context: ...) instead, or explain inside the catch why the error '
          'can be ignored:\n${found.join('\n')}',
    );
    expect(
      total,
      _maxEmptyCatches,
      reason:
          'Empty catch blocks went down to $total. Lower _maxEmptyCatches in '
          'test/core/quality/empty_catch_test.dart to $total so they cannot '
          'come back.',
    );
  });
}
