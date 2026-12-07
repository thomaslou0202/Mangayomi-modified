import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/novel_blocks.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/services/get_html_content.dart';
import 'package:mangayomi/services/novel_content.dart';

// Fixed seeds keep CI deterministic; each seed is its own test so a failure
// or timeout names the seed that reproduces it. Set NOVEL_FUZZ_SEED to rerun
// one seed, or NOVEL_FUZZ_CASES to explore more locally.
const _baseSeed = 20261207;
final _cases =
    int.tryParse(Platform.environment['NOVEL_FUZZ_CASES'] ?? '') ?? 150;

// A case taking longer than this means something went superlinear on a few
// KB of input; the test timeout is the backstop for a true hang.
const _caseLimit = Duration(seconds: 5);

const _tags = [
  'p',
  'div',
  'span',
  'b',
  'i',
  'em',
  'strong',
  'u',
  's',
  'a',
  'h1',
  'h3',
  'h6',
  'blockquote',
  'pre',
  'code',
  'ul',
  'ol',
  'li',
  'table',
  'tr',
  'td',
  'th',
  'ruby',
  'rt',
  'rp',
  'small',
  'sup',
  'section',
  'font',
  'center',
  'script',
  'style',
  'iframe',
  'template',
  'noscript',
  'svg',
  'math',
  'select',
  'textarea',
  'title',
  'html',
  'body',
  'head',
  'xmp',
  'plaintext',
  'x-custom',
];

const _voids = ['br', 'hr', 'img', 'wbr', 'input', 'meta', 'link'];

const _entities = [
  '&amp;',
  '&lt;',
  '&gt;',
  '&quot;',
  '&apos;',
  '&nbsp;',
  '&hellip;',
  '&ldquo;',
  '&rsquo;',
  '&mdash;',
  '&#8220;',
  '&#x2019;',
  '&#0;',
  '&#13;',
  '&#xD800;',
  '&#xDFFF;',
  '&#x10FFFF;',
  '&#x110000;',
  '&#1114112;',
  '&#99999999999999999999;',
  '&#x;',
  '&#;',
  '&#-1;',
  '&bogus;',
  '&amp;lt;',
  '&amp;#1114112;',
  '&amp;#x110000;',
  '&',
  '&#',
  '&lt',
  '\\&quot;',
];

const _texts = [
  '第一章',
  '「你好」',
  '獲得<技能>',
  'a < b > c',
  'Hello',
  '😀👨‍👩‍👧',
  '​',
  '\u0000',
  '﻿',
  '\ud800',
  '\udfff',
  'ｱｲｳ',
  'مرحبا',
  '\u202e反向',
  '\\n',
  '\\t',
  '\\"',
  "\\'",
  '\n',
  '\t',
  '   ',
  '<!--',
  '-->',
  '<![CDATA[',
  ']]>',
  '<?php',
  '</',
  '<',
  '>',
  '"',
  "'",
  '=',
  '/>',
  'é',
  'ｅ́',
];

class _Gen {
  final Random r;
  final b = StringBuffer();
  _Gen(int seed) : r = Random(seed);

  T pick<T>(List<T> list) => list[r.nextInt(list.length)];

  String attrs() {
    final out = StringBuffer();
    for (var i = r.nextInt(3); i > 0; i--) {
      final name = pick([
        'src',
        'data-src',
        'alt',
        'href',
        'style',
        'class',
        'data-tts-index',
        'data-aa',
        'id',
        'onclick',
        'x',
        '"',
        '',
      ]);
      final value = pick([
        'p.jpg',
        '',
        ' ',
        'javascript:alert(1)',
        '-1',
        '99999999999999999999',
        'a"b',
        "a'b",
        '<>',
        '&amp;',
        '&#x110000;',
        'readerViewContent',
        '1e3',
        'data:image/png;base64,AAAA',
        '../../etc/passwd',
      ]);
      switch (r.nextInt(4)) {
        case 0:
          out.write(' $name');
        case 1:
          out.write(' $name=$value');
        case 2:
          out.write(" $name='$value'");
        default:
          out.write(' $name="$value"');
      }
    }
    return out.toString();
  }

  void text() {
    switch (r.nextInt(5)) {
      case 0:
        b.write(pick(_entities));
      case 1:
        b.write(String.fromCharCode(r.nextInt(0x3000)));
      default:
        b.write(pick(_texts));
    }
  }

  /// Random markup with [budget] nodes, tags left open about a third of the
  /// time and stray closers sprinkled in.
  void fragment(int budget, int depth) {
    while (budget-- > 0) {
      switch (r.nextInt(10)) {
        case 0 || 1 || 2:
          text();
        case 3:
          b.write('<${pick(_voids)}${attrs()}${r.nextBool() ? '/' : ''}>');
        case 4:
          b.write('</${pick(_tags)}>');
        default:
          if (depth > 12) {
            text();
            continue;
          }
          final tag = pick(_tags);
          b.write('<$tag${attrs()}>');
          final inner = r.nextInt(budget + 1);
          fragment(inner, depth + 1);
          budget -= inner;
          if (r.nextInt(3) != 0) b.write('</$tag>');
      }
    }
  }

  /// One of the shapes that most often breaks HTML handling, else random.
  String document() {
    switch (r.nextInt(8)) {
      case 0: // Very deep nesting, half the time never closed.
        final tag = pick(['div', 'span', 'b', 'blockquote', 'li', 'p']);
        final depth = 200 + r.nextInt(1800);
        b.write('<$tag>' * depth);
        text();
        if (r.nextBool()) b.write('</$tag>' * depth);
      case 1: // One huge line with no breaks or tags.
        final unit = pick(_texts);
        b.write('<p>${unit * (20000 ~/ (unit.length + 1))}</p>');
      case 2: // Entity soup.
        for (var i = 200 + r.nextInt(800); i > 0; i--) {
          b.write(pick(_entities));
        }
      case 3: // Thousands of unclosed tags of mixed kinds.
        for (var i = 500 + r.nextInt(1500); i > 0; i--) {
          b.write('<${pick(_tags)}${attrs()}>');
          if (r.nextInt(4) == 0) text();
        }
      case 4: // Thousands of <br> and empty paragraphs.
        for (var i = 1000 + r.nextInt(3000); i > 0; i--) {
          b.write(pick(['<br>', '<br/>', '<p></p>', '<p> </p>', '&nbsp;']));
        }
      default:
        fragment(50 + r.nextInt(400), 0);
    }
    return b.toString();
  }
}

/// The whole path a chapter takes to the screen. Returns a summary only so
/// the work cannot be optimised away.
int _render(String raw, Random r) {
  final title = r.nextBool() ? '測試之書' : '';
  final html = removeNovelBookTitle(
    buildNovelHtml(decodeNovelHtmlResponse(raw)),
    bookTitle: title,
    chapterTitle: '$title 第一章',
  );
  expect(html, isA<String>());
  final (indexed, _) = NovelTtsService.instance.indexHtml(html);
  final blocks = parseNovelBlocks(indexed);
  var pieces = 0;
  for (final block in blocks.whereType<NovelTextBlock>()) {
    final start = r.nextInt(50) - 5;
    pieces += novelPieces(
      block,
      wordStart: start,
      wordEnd: start + r.nextInt(20),
    ).length;
  }
  final pages = NovelPaginator.paginate(
    htmlContent: indexed,
    pageWidth: 360,
    pageHeight: 640,
    fontSize: 16,
    lineHeight: 1.5,
  );
  expect(pages.pageCount, greaterThanOrEqualTo(1));
  return blocks.length + pieces + pages.pageCount;
}

void _runSeed(int seed) {
  final raw = _Gen(seed).document();
  final watch = Stopwatch()..start();
  try {
    _render(raw, Random(seed));
  } catch (e, s) {
    fail(
      'NOVEL_FUZZ_SEED=$seed threw $e\n'
      'input (${raw.length} chars): '
      '${raw.length > 400 ? '${raw.substring(0, 400)}…' : raw}\n$s',
    );
  }
  expect(
    watch.elapsed,
    lessThan(_caseLimit),
    reason: 'NOVEL_FUZZ_SEED=$seed took ${watch.elapsedMilliseconds}ms',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('novel HTML fuzz', () {
    final only = int.tryParse(Platform.environment['NOVEL_FUZZ_SEED'] ?? '');
    final seeds = only != null
        ? [only]
        : [for (var i = 0; i < _cases; i++) _baseSeed + i];
    for (final seed in seeds) {
      test(
        'seed $seed',
        () => _runSeed(seed),
        timeout: const Timeout(Duration(seconds: 60)),
      );
    }
  });

  group('novel HTML edge cases', () {
    final cases = {
      'empty': '',
      'whitespace only': ' \n\t ',
      'quote-wrapped JSON string': r'"<p>a\"b<\/p>\n"',
      'lone quote': '"',
      'unterminated comment': '<p>a<!-- never closed',
      'unterminated tag': '<p class="x',
      'unterminated attribute': '<img src="',
      'bare ampersands': '& && &; &#; &#x; &# x;',
      'out-of-range numeric entities': '&#1114112; &#x110000; &#xD800;',
      // Raw-text elements are serialized unescaped, so these reached
      // String.fromCharCode and threw a RangeError.
      'out-of-range entity in raw text':
          '<xmp>&#1114112;</xmp>'
          '<style>&#x110000;</style><noscript>&#1114112;</noscript>',
      // The html package's own int.parse overflowed on these.
      'overflowing numeric entities': '&#99999999999999999999; &#x0000FFFFFFFFFFFFFFFFFFFF; &#000000000065;',
      'nested tables': '<table>' * 300,
      'ruby without base': '<ruby><rt>ㄅ</rt><rp>(</rp></ruby>',
      'list without items': '<ol><ol><ul></ul>text</ol>',
      'img without src': '<img><img src=""><img data-src=" ">',
      'tts index garbage':
          '<p data-tts-index="-1">a</p><p data-tts-index="x">b</p>'
          '<p data-tts-index="99999999999999999999">c</p>',
      'regex-looking book title': '<h1>.*+?^\${}()|[]\\ 第一章</h1><p>x</p>',
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      test(key, () {
        expect(() => _render(value, Random(0)), returnsNormally);
      });
    }

    test(
      'overflowing numeric entities become U+FFFD, short ones still decode',
      () {
        final html = buildNovelHtml(
          '<p>a&#99999999999999999999;b&#x110000000;c&#000000000065;</p>',
        );
        expect(html, contains('a\ufffdb\ufffdcA'));
      },
    );

    test('a book title full of regex metacharacters is matched literally', () {
      const title = r'.*+?^${}()|[]\';
      final html = removeNovelBookTitle(
        buildNovelHtml('<h1>$title 第一章</h1><p>$title</p>'),
        bookTitle: title,
        chapterTitle: '$title 第一章',
      );
      // Only the heading loses the prefix; prose keeps it.
      expect(html, contains('<h1>第一章</h1>'));
      expect(html, contains('<p>$title</p>'));
    });
  });
}
