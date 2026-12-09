import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mangayomi/utils/image_strips.dart';

void main() {
  test('only a valid #mgy-strips fragment asks for unscrambling', () {
    expect(imageStripCount('https://x.test/1.webp#mgy-strips=10'), 10);
    expect(imageStripCount('https://x.test/1.webp'), 0);
    expect(imageStripCount('https://x.test/1.webp#mgy-strips=1'), 0);
    expect(imageStripCount('https://x.test/1.webp?a=#mgy-strips=4&b'), 0);
  });

  test('strips come back in the order the site draws them', () {
    // 83 rows in 4 strips: 20 rows each, the 3 extra rows go with the first
    // output strip, which is the bottom of the stored image.
    const width = 24, height = 83, strips = 4, move = 20, over = 3;
    final scrambled = img.Image(width: width, height: height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        scrambled.setPixelRgb(x, y, y * 3, y * 3, y * 3);
      }
    }
    final out = img.decodeJpg(
      unscrambleImageStrips(img.encodePng(scrambled), strips),
    )!;
    expect(out.width, width);
    expect(out.height, height);

    int sourceRow(int y) {
      if (y < move + over) return height - move - over + y;
      final i = (y - over) ~/ move;
      return height - move * (i + 1) - over + (y - over - move * i);
    }

    final boundaries = [move + over, move * 2 + over, move * 3 + over];
    for (var y = 0; y < height; y++) {
      if (boundaries.any((b) => (y - b).abs() <= 2)) continue;
      final value = out.getPixel(width ~/ 2, y).r;
      expect(value, closeTo(sourceRow(y) * 3, 10), reason: 'row $y');
    }
  });
}
