import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/manga/reader/utils/spread_zoom_controller.dart';
import 'package:mangayomi/modules/manga/reader/widgets/double_page_view.dart';

void main() {
  late List<bool> zoomChanges;
  SpreadZoomController? zoom;

  Future<void> pumpSpread(WidgetTester tester) async {
    zoomChanges = [];
    await tester.pumpWidget(
      MaterialApp(
        home: DoublePageView.paged(
          pages: const [],
          backgroundColor: BackgroundColor.black,
          scrollDirection: Axis.horizontal,
          onZoomChanged: zoomChanges.add,
          onControllerChanged: (c, attached) => zoom = attached ? c : null,
        ),
      ),
    );
  }

  testWidgets('a second finger stops the page view before the pinch starts', (
    tester,
  ) async {
    await pumpSpread(tester);
    final centre = tester.getCenter(find.byType(InteractiveViewer));

    final first = await tester.startGesture(
      centre - const Offset(40, 0),
      pointer: 11,
    );
    expect(zoomChanges, isEmpty, reason: 'one finger still turns the page');

    final second = await tester.startGesture(
      centre + const Offset(40, 0),
      pointer: 12,
    );
    expect(zoomChanges, [true]);

    await first.up();
    await second.up();
    await tester.pump(const Duration(seconds: 1));
    expect(zoomChanges, [true, false]);
  });

  testWidgets('pinching in does not shrink the spread below fit', (
    tester,
  ) async {
    await pumpSpread(tester);
    final centre = tester.getCenter(find.byType(InteractiveViewer));

    final a = await tester.startGesture(
      centre - const Offset(200, 0),
      pointer: 21,
    );
    final b = await tester.startGesture(
      centre + const Offset(200, 0),
      pointer: 22,
    );
    for (var i = 1; i <= 10; i++) {
      await a.moveTo(centre - Offset(200 - i * 15.0, 0));
      await b.moveTo(centre + Offset(200 - i * 15.0, 0));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));

    expect(zoom!.scale, closeTo(1, 0.001));
  });

  testWidgets('a fast swipe at fit turns the page instead of panning', (
    tester,
  ) async {
    final pages = PageController();
    await tester.pumpWidget(
      MaterialApp(
        home: PageView(
          controller: pages,
          children: [
            for (var i = 0; i < 2; i++)
              DoublePageView.paged(
                pages: const [],
                backgroundColor: BackgroundColor.black,
                scrollDirection: Axis.horizontal,
              ),
          ],
        ),
      ),
    );

    // The first move already passes both the drag and the pan slop, as a
    // flick sampled every 16ms does.
    final finger = await tester.startGesture(const Offset(600, 300));
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(-80, 0));
    }
    await finger.up();
    await tester.pumpAndSettle();

    expect(pages.page, 1);
  });
}
