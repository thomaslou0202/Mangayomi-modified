import 'package:flutter/widgets.dart';

/// The zoom and pan of one double-page spread, as the reader drives it from
/// the keyboard, the wheel and the tap zones.
///
/// The spread is drawn by an [InteractiveViewer] whose child fills the
/// viewport, so the state lives in [transformation]'s matrix. This class
/// reads and writes it as [scale] about the viewport centre plus [position],
/// the offset of the spread's centre from the viewport's centre: the terms
/// photo_view's controller used, which the reader's pan-then-turn logic is
/// written in.
class SpreadZoomController {
  final TransformationController transformation = TransformationController();

  /// The viewport the spread is laid out in; set by the view on layout.
  Size viewport = Size.zero;

  Offset get _centre => viewport.center(Offset.zero);

  double get scale => transformation.value.getMaxScaleOnAxis();
  set scale(double value) => _apply(value, position);

  Offset get position {
    final t = transformation.value.getTranslation();
    return Offset(t.x, t.y) - _centre * (1 - scale);
  }

  set position(Offset value) => _apply(scale, value);

  /// How far [position] can go from centre on each axis at the current
  /// scale: the limit [matrixFor] clamps to.
  Offset get maxPan => Offset(
    viewport.width * (scale - 1) / 2,
    viewport.height * (scale - 1) / 2,
  );

  void reset() => transformation.value = Matrix4.identity();

  /// The matrix for [scale] about the viewport centre, panned by [position]
  /// and kept inside the spread's edges, as [InteractiveViewer] keeps it.
  Matrix4 matrixFor(double scale, Offset position) {
    final maxX = viewport.width * (scale - 1) / 2;
    final maxY = viewport.height * (scale - 1) / 2;
    final clamped = Offset(
      maxX > 0 ? position.dx.clamp(-maxX, maxX) : 0,
      maxY > 0 ? position.dy.clamp(-maxY, maxY) : 0,
    );
    final t = clamped + _centre * (1 - scale);
    return Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(t.dx, t.dy, 0);
  }

  /// The matrix that zooms to [scale] keeping [focal] (a viewport point of
  /// the unzoomed spread) where it is, as a double tap does.
  Matrix4 matrixZoomedAt(double scale, Offset focal) =>
      matrixFor(scale, (focal - _centre) * (1 - scale));

  void _apply(double scale, Offset position) =>
      transformation.value = matrixFor(scale, position);

  void dispose() => transformation.dispose();
}
