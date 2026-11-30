import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/novel_blocks.dart';

String _drawn(NovelTextBlock block, {int start = -1, int end = -1}) =>
    novelPieces(block, wordStart: start, wordEnd: end)
        .map(
          (p) => p.span.lineBreak ? '\n' : (p.spoken ? '[${p.text}]' : p.text),
        )
        .join();

List<NovelTextBlock> _text(String html) =>
    parseNovelBlocks(html).whereType<NovelTextBlock>().toList();

void main() {
  test('blocks follow the HTML structure', () {
    final blocks = parseNovelBlocks(
      '<div id="readerViewContent"><h2>Title</h2><p>One</p>'
      '<blockquote><p>Quoted</p></blockquote><hr>'
      '<ul><li>a</li><li>b</li></ul><ol><li>x</li></ol>'
      '<img src="p.jpg" alt="pic"><table><tr><th>h</th></tr>'
      '<tr><td>c  d</td></tr></table><script>no()</script></div>',
    );
    expect(blocks.map((b) => b.runtimeType.toString()), [
      'NovelTextBlock',
      'NovelTextBlock',
      'NovelTextBlock',
      'NovelRuleBlock',
      'NovelTextBlock',
      'NovelTextBlock',
      'NovelTextBlock',
      'NovelImageBlock',
      'NovelTableBlock',
    ]);
    final text = blocks.whereType<NovelTextBlock>().toList();
    expect(text[0].kind, NovelTextKind.heading);
    expect(text[0].level, 2);
    expect(text[2].kind, NovelTextKind.quote);
    expect(text.map((b) => b.marker), [null, null, null, '• ', '• ', '1. ']);
    expect((blocks[7] as NovelImageBlock).alt, 'pic');
    expect((blocks[8] as NovelTableBlock).rows.last.single.text, 'c d');
  });

  test('text outside paragraphs and <br> lines stay readable', () {
    final blocks = _text('Loose text<br>  next line\n<p>para</p>tail');
    expect(blocks.map(_drawn), ['Loose text\nnext line', 'para', 'tail']);
  });

  test('whitespace collapses like a browser, inline styles kept', () {
    final block = _text('<p>  a  <i> b </i>  <b>c</b>  </p>').single;
    expect(_drawn(block), 'a b c');
    expect(
      novelPieces(block).firstWhere((p) => p.text.contains('b')).span.italic,
      isTrue,
    );
  });

  test('ruby keeps its reading', () {
    final block = _text(
      '<p>a<ruby>漢字<rp>(</rp><rt>かんじ</rt><rp>)</rp></ruby>b</p>',
    ).single;
    final ruby = block.spans.firstWhere((s) => s.ruby != null);
    expect(ruby.text, '漢字');
    expect(ruby.ruby, 'かんじ');
  });

  test('the spoken word lands on the same characters TTS speaks', () {
    const html =
        '<div><p>  Hello <b>big</b> world.</p><p>Before<img src="x.png">'
        'after the picture.</p></div>';
    final tts = NovelTtsService.instance;
    final (indexed, count) = tts.indexHtml(html);
    final paragraphs = tts.extractParagraphs(indexed);
    expect(count, 2);
    final blocks = _text(indexed);

    // "big" in paragraph 0.
    final p0 = paragraphs[0], bigAt = p0.indexOf('big');
    expect(
      _drawn(blocks[0], start: bigAt, end: bigAt + 3),
      'Hello [big] world.',
    );

    // "the" in paragraph 1, which the picture split into two blocks.
    final p1 = paragraphs[1], theAt = p1.indexOf('the');
    expect(blocks[1].ttsIndex, 1);
    expect(blocks[2].ttsIndex, 1);
    expect(_drawn(blocks[1], start: theAt, end: theAt + 3), 'Before');
    expect(
      _drawn(blocks[2], start: theAt, end: theAt + 3),
      'after [the] picture.',
    );
  });

  test('indexing is memoized for the same chapter', () {
    const html = '<p>a</p>';
    final tts = NovelTtsService.instance;
    expect(identical(tts.indexHtml(html), tts.indexHtml(html)), isTrue);
  });
}
