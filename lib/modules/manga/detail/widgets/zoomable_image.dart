import 'package:flutter/material.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';
import 'package:shiori/shiori.dart';

/// One image, fitted to the screen, pinch- or drag-zoomable up to [maxScale],
/// with a spinner until it has decoded. Used by the full-screen cover and
/// thumbnail dialogs (it replaced a one-page photo_view gallery).
///
/// Double tap zooms to [maxScale] about the tapped point and back out to fit:
/// photo_view did that on its own, InteractiveViewer does not, and without
/// it a mouse user had no way to zoom these dialogs at all.
class ZoomableImage extends StatefulWidget {
  const ZoomableImage({
    super.key,
    required this.imageProvider,
    this.maxScale = 2.0,
  });

  final ImageProvider imageProvider;
  final double maxScale;

  @override
  State<ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<ZoomableImage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformation = TransformationController();
  late final AnimationController _animation = AnimationController(vsync: this)
    ..addListener(_onTick);
  Animation<Matrix4>? _zoomTween;
  Offset _doubleTapPosition = Offset.zero;

  void _onTick() {
    final tween = _zoomTween;
    if (tween != null) _transformation.value = tween.value;
  }

  @override
  void dispose() {
    _animation.dispose();
    _transformation.dispose();
    super.dispose();
  }

  /// The matrix that scales by [scale] while keeping [focal] where it is.
  ///
  /// The child fills the viewport, so with a focal point inside it the
  /// translation stays within the image's edges; no clamping needed.
  Matrix4 _zoomedAt(double scale, Offset focal) {
    final t = focal * (1 - scale);
    return Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(t.dx, t.dy, 0);
  }

  void _toggleZoom() {
    if (_animation.isAnimating) return;
    final zoomed = _transformation.value.getMaxScaleOnAxis() > 1.01;
    final end = zoomed
        ? Matrix4.identity()
        : _zoomedAt(widget.maxScale, _doubleTapPosition);
    _zoomTween = Matrix4Tween(begin: _transformation.value, end: end).animate(
      CurvedAnimation(parent: _animation, curve: ShioriMotion.standardCurve),
    );
    _animation.duration = ShioriMotion.of(context, ShioriMotion.standard);
    _animation.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _transformation,
      maxScale: widget.maxScale,
      child: GestureDetector(
        // Translucent: before the image decodes only the small spinner is
        // hit-testable, and a transparent or letterboxed cover would leave
        // most of the screen dead to the double tap.
        behavior: HitTestBehavior.translucent,
        // The child is the untransformed image, so at 1x (the only state
        // that zooms in) this is also the viewport point that was tapped.
        onDoubleTapDown: (details) =>
            _doubleTapPosition = details.localPosition,
        onDoubleTap: _toggleZoom,
        child: SizedBox.expand(
          child: Image(
            image: widget.imageProvider,
            fit: BoxFit.contain,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                frame == null && !wasSynchronouslyLoaded
                ? const ProgressCenter()
                : child,
          ),
        ),
      ),
    );
  }
}
