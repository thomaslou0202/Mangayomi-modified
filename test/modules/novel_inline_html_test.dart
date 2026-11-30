import 'dart:ui' as ui;

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/modules/novel/widgets/novel_html_content.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:shiori/shiori.dart';

Future<EpubNovel> _bookWithPicture() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 60, 120),
    Paint()..color = Colors.orange,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(60, 120);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  return EpubNovel(
    name: 'book',
    chapters: const [],
    images: [EpubResource(name: 'a.png', content: png!.buffer.asUint8List())],
    stylesheets: const [],
  );
}

Widget _reader(
  String html, {
  EpubNovel? book,
  ({int paragraph, int wordStart, int wordEnd}) tts = (
    paragraph: -1,
    wordStart: -1,
    wordEnd: -1,
  ),
}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: buildShioriTheme(
      brightness: Brightness.dark,
      colors: FlexColor.schemesList[2].dark,
      tintSurfaces: false,
      blendLevel: 10,
      density: ShioriDensity.phone,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(
          width: 300,
          child: NovelHtmlContent(
            htmlData: html,
            fontFamily: null,
            fontSize: 14,
            lineHeight: 1.5,
            padding: 16,
            textAlign: TextAlign.left,
            removeExtraSpacing: false,
            textColor: Colors.white,
            backgroundColor: Colors.black,
            showTts: tts.paragraph >= 0,
            tts: tts,
            epubBook: book,
          ),
        ),
      ),
    ),
  ),
);

String _plain(InlineSpan span) =>
    span.toPlainText(includeSemanticsLabels: false);

void main() {
  testWidgets(
    'reader HTML retains visible inline illustration between body paragraphs',
    (tester) async {
      final book = await tester.runAsync(_bookWithPicture);
      await tester.pumpWidget(
        _reader(
          '<article><h3>插圖測試</h3><p>插圖前的正文</p><img src="images/a.png"><p>插圖後的正文</p></article>',
          book: book,
        ),
      );
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(find.byType(RawImage), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('插圖前的正文')).dy,
        lessThan(tester.getTopLeft(find.byType(RawImage)).dy),
      );
      expect(
        tester.getTopLeft(find.text('插圖後的正文')).dy,
        greaterThan(tester.getBottomLeft(find.byType(RawImage)).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('each paragraph is its own text, the spoken word marked', (
    tester,
  ) async {
    await tester.pumpWidget(
      _reader(
        '<p data-tts-index="0">First   paragraph.</p>'
        '<p data-tts-index="1"> Second <b>bold</b> one.</p>',
        tts: (paragraph: 1, wordStart: 7, wordEnd: 11),
      ),
    );
    final texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((t) => t.text)
        .toList();
    expect(texts.map(_plain), ['First paragraph.', 'Second bold one.']);
    final spoken = <String>[];
    texts[1].visitChildren((span) {
      if (span is TextSpan &&
          span.text != null &&
          span.style?.backgroundColor != null) {
        spoken.add(span.text!);
      }
      return true;
    });
    expect(spoken, ['bold']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ruby text sits on the line, its reading above', (tester) async {
    await tester.pumpWidget(_reader('<p>注音<ruby>漢字<rt>かんじ</rt></ruby>測試</p>'));
    double baselineOf(Finder finder) {
      final paragraph = tester.renderObject<RenderBox>(finder);
      return tester.getTopLeft(finder).dy +
          paragraph.getDryBaseline(
            paragraph.constraints,
            TextBaseline.alphabetic,
          )!;
    }

    final line = find.byType(RichText).first;
    expect(baselineOf(find.text('漢字')), closeTo(baselineOf(line), 1));
    expect(
      tester.getBottomLeft(find.text('かんじ')).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('漢字')).dy + 0.5),
    );
    expect(tester.takeException(), isNull);
  });
}
