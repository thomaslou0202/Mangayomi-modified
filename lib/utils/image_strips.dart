import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The strip count a source asked for with `#mgy-strips=N`, or 0.
///
/// 18comic stores most pages cut into horizontal strips in reverse order and
/// reorders them on a canvas in the browser. Its source marks such pages with
/// this fragment; a URL fragment is never sent to the server, so it only tells
/// the app to put the strips back.
int imageStripCount(String url) {
  final match = RegExp(r'#mgy-strips=(\d{1,3})$').firstMatch(url);
  final strips = match == null ? 0 : int.parse(match.group(1)!);
  return strips >= 2 ? strips : 0;
}

/// [bytes] with its [strips] put back in reading order, encoded as JPEG.
///
/// Mirrors the site's canvas code: output strip i is input strip i counted
/// from the bottom, and the first output strip also takes the rows left over
/// by the integer division.
Uint8List unscrambleImageStrips(Uint8List bytes, int strips) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw StateError('Could not decode a scrambled page');
  final height = decoded.height, move = height ~/ strips;
  if (move == 0) return bytes;
  final src =
      decoded.format == img.Format.uint8 &&
          decoded.numChannels == 3 &&
          !decoded.hasPalette
      ? decoded
      : decoded.convert(format: img.Format.uint8, numChannels: 3);
  final input = src.toUint8List(), row = src.rowStride;
  final output = Uint8List(input.length);
  final over = height % strips;
  for (var i = 0; i < strips; i++) {
    final srcY = height - move * (i + 1) - over;
    final rows = i == 0 ? move + over : move;
    final dstY = i == 0 ? 0 : move * i + over;
    output.setRange(dstY * row, (dstY + rows) * row, input, srcY * row);
  }
  final image = img.Image.fromBytes(
    width: src.width,
    height: height,
    bytes: output.buffer,
    numChannels: 3,
  );
  return img.encodeJpg(image, quality: 92);
}
