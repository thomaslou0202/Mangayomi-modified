import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:mangayomi/utils/extensions/dom_extensions.dart';

/// A chapter as a flat list of blocks, each drawn as its own widget.
///
/// The reader used to hand whole chapters to flutter_html, which builds one
/// nested rich text for the entire chapter: any change - a TTS word moving -
/// laid the whole chapter out again, and TTS re-parsed the chapter's HTML for
/// every word it spoke.
sealed class NovelBlock {
  const NovelBlock();
}

enum NovelTextKind { paragraph, heading, quote, preformatted, listItem }

class NovelTextBlock extends NovelBlock {
  final NovelTextKind kind;

  /// 1-6 for headings.
  final int level;
  final List<NovelSpan> spans;

  /// The TTS paragraph this text belongs to (`data-tts-index`), if any.
  final int? ttsIndex;

  /// Where this block's text starts in its TTS paragraph's spoken text, so a
  /// spoken word's offsets land on the right characters even when a picture
  /// splits the paragraph into several blocks.
  final int ttsOffset;

  /// "• " or "3. " for the first block of a list item.
  final String? marker;

  const NovelTextBlock({
    required this.kind,
    required this.spans,
    this.level = 0,
    this.ttsIndex,
    this.ttsOffset = 0,
    this.marker,
  });
}

class NovelImageBlock extends NovelBlock {
  final String src;
  final String? alt;
  const NovelImageBlock(this.src, {this.alt});
}

class NovelRuleBlock extends NovelBlock {
  const NovelRuleBlock();
}

class NovelTableBlock extends NovelBlock {
  /// Rows of cells; a cell is its text and whether it is a header cell.
  final List<List<({String text, bool header})>> rows;
  const NovelTableBlock(this.rows);
}

class NovelSpan {
  /// The text exactly as in the HTML; whitespace is collapsed when drawn.
  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool code;
  final bool small;
  final String? link;

  /// A reading drawn above [text] (`<ruby>`).
  final String? ruby;

  /// Characters of the HTML's text this span stands for beyond [text] (a
  /// ruby's reading and brackets), which spoken-word offsets count.
  final int extraLength;
  final bool lineBreak;

  const NovelSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.code = false,
    this.small = false,
    this.link,
    this.ruby,
    this.extraLength = 0,
    this.lineBreak = false,
  });

  static const breakLine = NovelSpan('', lineBreak: true);

  int get sourceLength => text.length + extraLength;
}

/// Heading size relative to the body text, shared with the paginator so a
/// page's measured height matches what is drawn.
double novelHeadingScale(int level) => switch (level) {
  1 => 1.5,
  2 => 1.35,
  3 => 1.2,
  _ => 1.1,
};

List<NovelBlock> parseNovelBlocks(String html) {
  final body = html_parser.parse(html).body;
  if (body == null) return const [];
  final builder = _BlockBuilder();
  builder.walk(body, const _Style());
  builder.flush();
  return builder.blocks;
}

class _Style {
  final bool bold, italic, underline, strike, code, small;
  final String? link;
  const _Style({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.code = false,
    this.small = false,
    this.link,
  });

  _Style copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    bool? code,
    bool? small,
    String? link,
  }) => _Style(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    code: code ?? this.code,
    small: small ?? this.small,
    link: link ?? this.link,
  );

  NovelSpan span(String text, {String? ruby, int extraLength = 0}) => NovelSpan(
    text,
    bold: bold,
    italic: italic,
    underline: underline,
    strike: strike,
    code: code,
    small: small,
    link: link,
    ruby: ruby,
    extraLength: extraLength,
  );
}

const _skipped = {'script', 'style', 'head', 'title', 'noscript', 'template'};
const _headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
const _blocks = {
  'html',
  'body',
  'p',
  'div',
  'section',
  'article',
  'main',
  'header',
  'footer',
  'aside',
  'nav',
  'figure',
  'figcaption',
  'center',
  'address',
  'details',
  'summary',
  'dl',
  'dt',
  'dd',
  'picture',
};

class _BlockBuilder {
  final blocks = <NovelBlock>[];
  var _spans = <NovelSpan>[];
  var _kind = NovelTextKind.paragraph;
  var _level = 0;
  int? _tts;

  /// Characters of the current TTS paragraph's text consumed so far, minus
  /// its leading whitespace (spoken text is trimmed).
  var _ttsCursor = 0;
  int? _spansTtsStart;
  String? _marker;

  void _addSpan(NovelSpan span) {
    _spansTtsStart ??= _ttsCursor;
    _spans.add(span);
    _ttsCursor += span.sourceLength;
  }

  void flush() {
    final hasText = _spans.any(
      (s) => s.ruby != null || s.text.trim().isNotEmpty,
    );
    if (hasText) {
      blocks.add(
        NovelTextBlock(
          kind: _kind,
          level: _level,
          spans: _spans,
          ttsIndex: _tts,
          ttsOffset: _spansTtsStart ?? 0,
          marker: _marker,
        ),
      );
      _marker = null;
    }
    _spans = [];
    _spansTtsStart = null;
  }

  void walk(dom.Node node, _Style style) {
    if (node is dom.Text) {
      _addSpan(style.span(node.text));
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName?.toLowerCase() ?? '';
    if (_skipped.contains(tag) || tag == 'rt' || tag == 'rp') return;
    switch (tag) {
      case 'br':
        _addSpan(NovelSpan.breakLine);
      case 'img':
        final src = node.getSrc ?? node.attributes['data-src'];
        if (src != null && src.trim().isNotEmpty) {
          flush();
          blocks.add(NovelImageBlock(src, alt: node.attributes['alt']));
        }
      case 'hr':
        flush();
        blocks.add(const NovelRuleBlock());
      case 'table':
        flush();
        final table = _table(node);
        if (table.rows.isNotEmpty) blocks.add(table);
      case 'ruby':
        _ruby(node, style);
      case 'ul' || 'ol':
        flush();
        var number = 1;
        for (final child in node.nodes) {
          if (child is dom.Element && child.localName == 'li') {
            _marker = tag == 'ol' ? '${number++}. ' : '• ';
            _block(child, NovelTextKind.listItem, style);
            _marker = null;
          } else {
            walk(child, style);
          }
        }
        flush();
      case 'li':
        _block(node, NovelTextKind.listItem, style);
      case 'blockquote':
        _block(node, NovelTextKind.quote, style);
      case 'pre':
        _block(node, NovelTextKind.preformatted, style.copyWith(code: true));
      default:
        if (_headings.contains(tag)) {
          _block(
            node,
            NovelTextKind.heading,
            style.copyWith(bold: true),
            level: int.parse(tag.substring(1)),
          );
        } else if (_blocks.contains(tag)) {
          _block(node, NovelTextKind.paragraph, style);
        } else {
          final inner = switch (tag) {
            'b' || 'strong' => style.copyWith(bold: true),
            'i' ||
            'em' ||
            'cite' ||
            'var' ||
            'dfn' => style.copyWith(italic: true),
            'u' || 'ins' => style.copyWith(underline: true),
            's' || 'strike' || 'del' => style.copyWith(strike: true),
            'code' || 'kbd' || 'samp' || 'tt' => style.copyWith(code: true),
            'small' || 'sub' || 'sup' => style.copyWith(small: true),
            'a' => style.copyWith(link: node.attributes['href']),
            _ => style,
          };
          for (final child in node.nodes) {
            walk(child, inner);
          }
        }
    }
  }

  void _block(
    dom.Element element,
    NovelTextKind kind,
    _Style style, {
    int level = 0,
  }) {
    flush();
    final savedKind = _kind, savedLevel = _level, savedTts = _tts;
    final savedCursor = _ttsCursor;
    // A paragraph inside a quote or list item keeps its look.
    if (kind != NovelTextKind.paragraph ||
        _kind == NovelTextKind.paragraph ||
        _kind == NovelTextKind.heading) {
      _kind = kind;
      _level = level;
    }
    final tts = int.tryParse(element.attributes['data-tts-index'] ?? '');
    if (tts != null) {
      _tts = tts;
      final text = element.text;
      _ttsCursor = -(text.length - text.trimLeft().length);
    }
    for (final child in element.nodes) {
      walk(child, style);
    }
    flush();
    _kind = savedKind;
    _level = savedLevel;
    if (tts != null) {
      _tts = savedTts;
      _ttsCursor = savedCursor;
    }
  }

  void _ruby(dom.Element element, _Style style) {
    final base = StringBuffer(), reading = StringBuffer();
    var extra = 0;
    for (final child in element.nodes) {
      if (child is dom.Element && child.localName == 'rt') {
        reading.write(child.text);
        extra += child.text.length;
      } else if (child is dom.Element && child.localName == 'rp') {
        extra += child.text.length;
      } else {
        base.write(child.text ?? '');
      }
    }
    _addSpan(
      style.span(
        base.toString(),
        ruby: reading.isEmpty ? null : reading.toString(),
        extraLength: extra,
      ),
    );
  }

  NovelTableBlock _table(dom.Element table) => NovelTableBlock(
    [
      for (final row in table.querySelectorAll('tr'))
        [
          for (final cell in row.children)
            if (cell.localName == 'td' || cell.localName == 'th')
              (
                text: cell.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
                header: cell.localName == 'th',
              ),
        ],
    ]..removeWhere((row) => row.isEmpty),
  );
}

/// A piece of a text block as drawn: whitespace collapsed like a browser, and
/// split around the spoken word.
typedef NovelPiece = ({NovelSpan span, String text, bool spoken});

/// [wordStart]..[wordEnd] are offsets in the block's TTS paragraph's spoken
/// text; -1 for no spoken word.
List<NovelPiece> novelPieces(
  NovelTextBlock block, {
  int wordStart = -1,
  int wordEnd = -1,
}) {
  final start = wordStart - block.ttsOffset, end = wordEnd - block.ttsOffset;
  final split = <NovelPiece>[];
  var cursor = 0;
  for (final span in block.spans) {
    final from = cursor, to = cursor + span.sourceLength;
    cursor = to;
    final overlaps = wordEnd > wordStart && start < to && end > from;
    if (!overlaps || span.lineBreak) {
      split.add((span: span, text: span.text, spoken: false));
    } else if (span.ruby != null) {
      split.add((span: span, text: span.text, spoken: true));
    } else {
      final a = (start - from).clamp(0, span.text.length);
      final b = (end - from).clamp(0, span.text.length);
      split
        ..add((span: span, text: span.text.substring(0, a), spoken: false))
        ..add((span: span, text: span.text.substring(a, b), spoken: true))
        ..add((span: span, text: span.text.substring(b), spoken: false));
    }
  }

  if (block.kind == NovelTextKind.preformatted) {
    return [
      for (final p in split)
        if (p.text.isNotEmpty || p.span.lineBreak) p,
    ];
  }
  final out = <NovelPiece>[];
  var lineStart = true, endsInSpace = false;
  for (final p in split) {
    if (p.span.lineBreak) {
      _trimTrailing(out);
      out.add(p);
      lineStart = true;
      endsInSpace = false;
      continue;
    }
    var text = p.span.ruby != null
        ? p.text.trim()
        : p.text.replaceAll(_whitespace, ' ');
    if (lineStart || endsInSpace) text = text.trimLeft();
    if (text.isEmpty) continue;
    out.add((span: p.span, text: text, spoken: p.spoken));
    lineStart = false;
    endsInSpace = text.endsWith(' ');
  }
  _trimTrailing(out);
  return out;
}

final _whitespace = RegExp(r'\s+');

void _trimTrailing(List<NovelPiece> pieces) {
  while (pieces.isNotEmpty && !pieces.last.span.lineBreak) {
    final last = pieces.removeLast();
    final text = last.text.trimRight();
    if (text.isNotEmpty) {
      pieces.add((span: last.span, text: text, spoken: last.spoken));
      return;
    }
  }
}
