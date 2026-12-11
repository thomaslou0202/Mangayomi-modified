import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/detail/widgets/zoomable_image.dart';

/// A 1x1 transparent PNG, so the test needs no asset or network.
final _pixel = MemoryImage(
  Uint8List.fromList(const [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]),
);

/// The dialogs wrap the image in a tap-to-close detector; mirror that.
Future<List<String>> _pump(WidgetTester tester) async {
  final taps = <String>[];
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: GestureDetector(
          onTap: () => taps.add('close'),
          child: ZoomableImage(imageProvider: _pixel),
        ),
      ),
    ),
  );
  return taps;
}

Matrix4 _matrix(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .transformationController!
    .value;

Future<void> _doubleTapAt(WidgetTester tester, Offset position) async {
  await tester.tapAt(position);
  await tester.pump(kDoubleTapMinTime);
  await tester.tapAt(position);
  // Not pumpAndSettle: the image may still show the looping spinner. The
  // first frame only starts the zoom animation's ticker; the second ends it.
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('caps zoom at 2x like the photo_view dialogs did', (
    tester,
  ) async {
    await _pump(tester);
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(viewer.maxScale, 2.0);
    expect(viewer.transformationController, isNotNull);
  });

  testWidgets('double tap zooms in about the tapped point, then back out', (
    tester,
  ) async {
    final taps = await _pump(tester);
    const focal = Offset(100, 200);

    await _doubleTapAt(tester, focal);
    final zoomed = _matrix(tester);
    expect(zoomed.getMaxScaleOnAxis(), closeTo(2.0, 1e-6));
    // The tapped point stays under the finger.
    final mapped = MatrixUtils.transformPoint(zoomed, focal);
    expect(mapped.dx, closeTo(focal.dx, 1e-6));
    expect(mapped.dy, closeTo(focal.dy, 1e-6));

    await _doubleTapAt(tester, focal);
    expect(_matrix(tester).getMaxScaleOnAxis(), closeTo(1.0, 1e-6));
    expect(_matrix(tester).getTranslation().x, closeTo(0, 1e-6));

    // A double tap is not also a tap on the dialog behind it.
    expect(taps, isEmpty);
  });

  testWidgets('a single tap still reaches the close handler', (tester) async {
    final taps = await _pump(tester);
    await tester.tapAt(const Offset(200, 400));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    expect(taps, ['close']);
    expect(_matrix(tester).getMaxScaleOnAxis(), closeTo(1.0, 1e-6));
  });
}
