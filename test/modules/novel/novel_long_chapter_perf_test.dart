import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/novel_blocks.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/services/get_html_content.dart';
import 'package:mangayomi/services/novel_content.dart';

// Ceilings are deliberately loose (several times what a container measures)
// so a slow CI runner never flakes, while a quadratic regression in any stage
// on a 50,000-character chapter still blows straight past them.
// Measured in the Linux container: build ~170ms, tts index ~50ms, blocks
// ~25ms, pieces ~10ms, paginate ~100ms.
const _buildLimit = Duration(seconds: 3);
const _indexLimit = Duration(seconds: 2);
const _parseLimit = Duration(seconds: 2);
const _piecesLimit = Duration(seconds: 1);
const _paginateLimit = Duration(seconds: 5);

const _sentences = [
  '「你真的要走嗎？」她低聲問道，手指緊緊攥著衣角。',
  '窗外的雨下了整整一夜，屋簷的水滴敲打著石階，像是無數細碎的腳步聲。',
  '他沒有回答，只是把那封泛黃的信放回桌上，轉身推開了木門。',
  '遠處傳來鐘聲，第三聲落下時，整座城都安靜了下來。',
  '獲得 <技能：疾風步> 與 &lt;稱號&gt; 的提示在眼前閃爍&hellip;',
  'The old map showed a road that no longer existed — or perhaps never had.',
];

/// A chapter shaped like real web-novel output: escaped quotes and `\n` from
/// a JSON-ish source response, entities, `<br>` runs, the odd heading, quote
/// and picture, with at least [chars] characters of source text (entities and
/// escapes count as several, so ask for more than the prose you need).
String _longChapter(int chars) {
  final out = StringBuffer(r'<h1>測試之書 第一百章 漫長的夜</h1>\n');
  var written = 0, i = 0;
  while (written < chars) {
    final buffer = StringBuffer();
    final count = 3 + i % 5;
    for (var j = 0; j < count; j++) {
      buffer.write(_sentences[(i + j) % _sentences.length]);
    }
    final text = buffer.toString();
    written += text.length;
    switch (i % 40) {
      case 10:
        out.write('<h3>第 ${i ~/ 40 + 1} 節</h3>');
      case 20:
        out.write(
          '<blockquote><p>$text</p></blockquote>'
          '<img src="https://example.invalid/pic$i.jpg" alt="插圖">',
        );
        i++;
        continue;
      case 30:
        out.write('$text<br><br>&nbsp;&nbsp;&nbsp;&nbsp;$text<br>');
        written += text.length;
        i++;
        continue;
    }
    out.write(
      r'<p class=\"content\">'
      '$text'
      r'</p>\n',
    );
    i++;
  }
  return out.toString();
}

Duration _time(void Function() body) {
  final watch = Stopwatch()..start();
  body();
  return watch.elapsed;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a 50,000-character chapter builds, parses and paginates in time', () {
    final raw = _longChapter(55000);
    final timings = <String, Duration>{};

    late String html;
    timings['build'] = _time(() {
      // Mirrors _processNovelHtml, which runs in compute() on a real chapter.
      html = removeNovelBookTitle(
        buildNovelHtml(raw),
        bookTitle: '測試之書',
        chapterTitle: '測試之書 第一百章 漫長的夜',
      );
    });

    late String indexed;
    late int paragraphs;
    timings['tts index'] = _time(() {
      (indexed, paragraphs) = NovelTtsService.instance.indexHtml(html);
    });

    late List<NovelBlock> blocks;
    timings['blocks'] = _time(() => blocks = parseNovelBlocks(indexed));

    var pieces = 0;
    timings['pieces'] = _time(() {
      for (final block in blocks.whereType<NovelTextBlock>()) {
        pieces += novelPieces(block, wordStart: 2, wordEnd: 6).length;
      }
    });

    late NovelPaginationResult pages;
    timings['paginate'] = _time(() {
      pages = NovelPaginator.paginate(
        htmlContent: indexed,
        pageWidth: 400,
        pageHeight: 700,
        fontSize: 18,
        lineHeight: 1.6,
        textAlign: TextAlign.justify,
      );
    });

    // Recorded so a slow trend is visible in CI logs before it hits a limit.
    // ignore: avoid_print
    print(
      'novel 50k: ${raw.length} raw chars, ${blocks.length} blocks, '
      '$paragraphs tts paragraphs, $pieces pieces, ${pages.pageCount} pages; '
      '${timings.entries.map((e) => '${e.key} ${e.value.inMilliseconds}ms').join(', ')}',
    );

    // The work actually happened: prose survived, the book title was removed
    // from the heading, and the text spans many pages.
    final text = blocks
        .whereType<NovelTextBlock>()
        .expand((b) => b.spans)
        .fold<int>(0, (n, s) => n + s.text.length);
    expect(text, greaterThanOrEqualTo(50000));
    expect(html, isNot(contains('測試之書')));
    expect(html, contains('&lt;技能：疾風步&gt;'));
    expect(paragraphs, greaterThan(100));
    expect(pages.pageCount, greaterThan(50));
    expect(blocks.whereType<NovelImageBlock>(), isNotEmpty);

    expect(timings['build'], lessThan(_buildLimit));
    expect(timings['tts index'], lessThan(_indexLimit));
    expect(timings['blocks'], lessThan(_parseLimit));
    expect(timings['pieces'], lessThan(_piecesLimit));
    expect(timings['paginate'], lessThan(_paginateLimit));
  });
}
