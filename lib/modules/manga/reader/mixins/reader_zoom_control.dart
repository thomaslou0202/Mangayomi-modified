import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/subsampling_scale_image_view.dart'
    as ssiv;
import 'package:mangayomi/modules/manga/reader/utils/double_page_zoom_pan.dart';
import 'package:mangayomi/modules/manga/reader/utils/spread_zoom_controller.dart';

/// Manages single-page and double-page zoom state, keyboard zoom steps,
/// and pan navigation across zoomed double-page spreads.
mixin ReaderZoomControl<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, TickerProviderStateMixin<T> {
  final Map<int, ssiv.SubsamplingScaleImageViewController> pageControllers = {};
  final Map<int, SpreadZoomController> doublePageControllers = {};

  /// The scale a double spread had before the keyboard zoomed it, so
  /// zooming back out stops there.
  final Map<int, double> _doublePageBaseScale = {};

  late final DoublePagePanAnimator panAnimator = DoublePagePanAnimator(this);
  static const DoublePageZoomNavigation _zoomNav = DoublePageZoomNavigation();

  bool isCurrentPageZoomed = false;

  int? get currentZoomPageViewIndex;
  bool get isReverseHorizontalForZoom;
  bool get isDoublePageActiveForZoom;
  int pageViewToActualIndexForZoom(int pageViewIndex);
  void handlePageNavigationFromZoom({required bool forward});

  /// Un-zooms the page (and spread) being left, so it is not still zoomed in
  /// when swiped back to.
  void resetZoomOnLeave(int actualIndex, int pageViewIndex) {
    if (!isCurrentPageZoomed) return;
    pageControllers[actualIndex]?.resetScaleAndCenter();
    if (!isDoublePageActiveForZoom) return;
    final spread = doublePageControllers[pageViewIndex];
    if (spread == null) return;
    spread.scale = 1.0;
    spread.position = Offset.zero;
  }

  void disposeZoomControl() {
    panAnimator.dispose();
    for (final controller in pageControllers.values) {
      controller.dispose();
    }
    pageControllers.clear();
  }

  void handleNextPageZoomed() {
    final controller = doublePageControllers[currentZoomPageViewIndex];
    if (controller == null) return;

    // The spread's own width, not the screen's: the pan is clamped to it,
    // and a wider screen width left the edge never reached, so the page
    // never turned.
    final screenWidth = controller.viewport.width;
    final maxX = controller.maxPan.dx;

    final targetDx = _zoomNav.nextPanTarget(
      dx: controller.position.dx,
      maxX: maxX,
      step: screenWidth * 0.4,
      isReverseHorizontal: isReverseHorizontalForZoom,
    );
    if (targetDx == null) {
      handlePageNavigationFromZoom(forward: true);
    } else {
      panAnimator.animateTo(
        controllerLookup: () => doublePageControllers[currentZoomPageViewIndex],
        targetDx: targetDx,
      );
    }
  }

  void handlePreviousPageZoomed() {
    final controller = doublePageControllers[currentZoomPageViewIndex];
    if (controller == null) return;

    // The spread's own width, not the screen's: the pan is clamped to it,
    // and a wider screen width left the edge never reached, so the page
    // never turned.
    final screenWidth = controller.viewport.width;
    final maxX = controller.maxPan.dx;

    final targetDx = _zoomNav.previousPanTarget(
      dx: controller.position.dx,
      maxX: maxX,
      step: screenWidth * 0.4,
      isReverseHorizontal: isReverseHorizontalForZoom,
    );
    if (targetDx == null) {
      handlePageNavigationFromZoom(forward: false);
    } else {
      panAnimator.animateTo(
        controllerLookup: () => doublePageControllers[currentZoomPageViewIndex],
        targetDx: targetDx,
      );
    }
  }

  /// Zooms the page on show by [factor] from the keyboard, about its centre:
  /// the single page through its image view, a double spread through its
  /// zoom controller. The continuous modes zoom with the pointer only.
  void zoomBy(double factor) {
    final index = currentZoomPageViewIndex ?? 0;
    final spread = doublePageControllers[index];
    if (isDoublePageActiveForZoom && spread != null) {
      final current = spread.scale;
      final base = _doublePageBaseScale[index] ??= current;
      final next = (current * factor).clamp(base, base * 8);
      if (next <= base * 1.01) {
        _doublePageBaseScale.remove(index);
        spread.reset();
      } else {
        spread.scale = next;
      }
      return;
    }
    final page = pageControllers[pageViewToActualIndexForZoom(index)];
    if (page == null || !page.isReady) return;
    final next = (page.scale * factor).clamp(page.minScale, page.minScale * 8);
    page.animateScaleAndCenter(
      next,
      page.center ?? Offset(page.sWidth / 2, page.sHeight / 2),
    );
  }

  /// Fits the page on show again, as it opened.
  void zoomReset() {
    final index = currentZoomPageViewIndex ?? 0;
    final spread = doublePageControllers[index];
    if (isDoublePageActiveForZoom && spread != null) {
      _doublePageBaseScale.remove(index);
      spread.reset();
      return;
    }
    pageControllers[pageViewToActualIndexForZoom(index)]?.resetScaleAndCenter();
  }

  void updateZoomStateForIndex(int index) {
    if (!mounted) return;
    if (index != pageViewToActualIndexForZoom(currentZoomPageViewIndex ?? 0)) {
      return;
    }
    final controller = pageControllers[index];
    if (controller == null) return;
    final bool isZoomed = controller.scale > controller.minScale * 1.01;
    if (isCurrentPageZoomed != isZoomed) {
      setState(() {
        isCurrentPageZoomed = isZoomed;
      });
    }
  }
}
