import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/utils/double_page_zoom_pan.dart';
import 'package:mangayomi/modules/manga/reader/utils/spread_zoom_controller.dart';

/// The double-page spread moved from photo_view to InteractiveViewer (#60);
/// the reader still drives it in photo_view's scale/position terms.
void main() {
  late SpreadZoomController zoom;

  setUp(() => zoom = SpreadZoomController()..viewport = const Size(800, 600));
  tearDown(() => zoom.dispose());

  /// Where the spread point [scene] is drawn on screen.
  Offset onScreen(Offset scene) =>
      MatrixUtils.transformPoint(zoom.transformation.value, scene);

  test('starts unzoomed and centred', () {
    expect(zoom.scale, 1.0);
    expect(zoom.position, Offset.zero);
  });

  test('scale zooms about the viewport centre', () {
    zoom.scale = 2;
    expect(zoom.scale, 2);
    expect(zoom.position, Offset.zero);
    expect(onScreen(const Offset(400, 300)), const Offset(400, 300));
  });

  test('position pans and reads back, clamped to the spread edges', () {
    zoom.scale = 2;
    zoom.position = const Offset(-150, 100);
    expect(zoom.position, const Offset(-150, 100));

    // At 2x an 800x600 spread can pan at most 400 by 300 either way.
    zoom.position = const Offset(-1000, 1000);
    expect(zoom.position, const Offset(-400, 300));
  });

  test('an unzoomed spread cannot be panned', () {
    zoom.position = const Offset(50, 50);
    expect(zoom.position, Offset.zero);
  });

  test('double-tap zoom keeps the tapped point under the finger', () {
    const tap = Offset(500, 250);
    zoom.transformation.value = zoom.matrixZoomedAt(2, tap);
    expect(zoom.scale, 2);
    expect(onScreen(tap), tap);
  });

  test('panning to the edge then turns the page', () {
    const nav = DoublePageZoomNavigation();
    zoom.scale = 2;
    double? next() => nav.nextPanTarget(
      dx: zoom.position.dx,
      maxX: zoom.maxPan.dx,
      step: zoom.viewport.width * 0.4,
      isReverseHorizontal: false,
    );
    var steps = 0;
    for (var target = next(); target != null; target = next()) {
      zoom.position = Offset(target, 0);
      expect(++steps, lessThan(10), reason: 'never reached the edge');
    }
    expect(zoom.position.dx, -400);
  });

  test('reset goes back to fit', () {
    zoom.scale = 3;
    zoom.position = const Offset(100, 0);
    zoom.reset();
    expect(zoom.scale, 1.0);
    expect(zoom.position, Offset.zero);
  });
}
