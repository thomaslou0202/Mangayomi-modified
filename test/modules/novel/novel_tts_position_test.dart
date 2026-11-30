import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/mixins/novel_pagination_tts_mixin.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';

void main() {
  test('reading starts on the page being read', () {
    const pagination = NovelPaginationResult(
      pages: ['a', 'b', 'c'],
      blockToPageMap: {0: 0, 1: 0, 2: 1, 3: 2, 4: 2},
      totalBlocks: 5,
    );
    expect(ttsStartParagraph(5, pagination: pagination, page: 0), 0);
    expect(ttsStartParagraph(5, pagination: pagination, page: 1), 2);
    expect(ttsStartParagraph(5, pagination: pagination, page: 2), 3);
    // A page of only a picture starts at the next paragraph.
    expect(ttsStartParagraph(5, pagination: pagination, page: 9), 4);
  });

  test('continuous reading starts at the reading progress', () {
    expect(ttsStartParagraph(10, progress: 0), 0);
    expect(ttsStartParagraph(10, progress: 0.55), 5);
    expect(ttsStartParagraph(10, progress: 1), 9);
    expect(ttsStartParagraph(0, progress: 0.5), 0);
  });

  test('stopping announces no paragraph', () async {
    final tts = NovelTtsService.instance;
    final emitted = <int>[];
    final sub = tts.paragraphIndexStream.listen(emitted.add);
    await tts.stop();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(emitted, isEmpty, reason: 'the reader scrolls to every index');
  });
}
