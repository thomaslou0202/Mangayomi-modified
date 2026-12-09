import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';

Uint8List bytes(List<int> b) => Uint8List.fromList(b);
List<int> ascii(String s) => s.codeUnits;

List<int> pngChunk(String type, int length) => [
  ...[0, 0, 0, length],
  ...ascii(type),
  ...List.filled(length + 4, 0), // data + CRC
];

const pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

List<int> webp(String chunk, int flags) => [
  ...ascii('RIFF'),
  0,
  0,
  0,
  0,
  ...ascii('WEBP'),
  ...ascii(chunk),
  10,
  0,
  0,
  0,
  flags,
  ...List.filled(9, 0),
];

void main() {
  test('GIF counts as animated', () {
    expect(isAnimatedImage(bytes([...ascii('GIF89a'), 0, 0])), isTrue);
  });

  test('WebP is animated only with the VP8X animation flag', () {
    expect(isAnimatedImage(bytes(webp('VP8X', 0x02))), isTrue);
    expect(isAnimatedImage(bytes(webp('VP8X', 0x10))), isFalse);
    expect(isAnimatedImage(bytes(webp('VP8 ', 0x02))), isFalse);
  });

  test('PNG is animated when acTL comes before IDAT', () {
    final ihdr = pngChunk('IHDR', 13);
    expect(
      isAnimatedImage(
        bytes([...pngSignature, ...ihdr, ...pngChunk('acTL', 8)]),
      ),
      isTrue,
    );
    expect(
      isAnimatedImage(
        bytes([...pngSignature, ...ihdr, ...pngChunk('IDAT', 20)]),
      ),
      isFalse,
    );
  });

  test('JPEG and truncated data are not animated', () {
    expect(isAnimatedImage(bytes([0xFF, 0xD8, 0xFF, 0xE0])), isFalse);
    expect(isAnimatedImage(bytes([...pngSignature, 0, 0])), isFalse);
  });
}
