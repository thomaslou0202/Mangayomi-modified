import 'package:flutter/material.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';

/// One image, fitted to the screen, pinch- or drag-zoomable up to [maxScale],
/// with a spinner until it has decoded. Used by the full-screen cover and
/// thumbnail dialogs (it replaced a one-page photo_view gallery).
class ZoomableImage extends StatelessWidget {
  const ZoomableImage({
    super.key,
    required this.imageProvider,
    this.maxScale = 2.0,
  });

  final ImageProvider imageProvider;
  final double maxScale;

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      maxScale: maxScale,
      child: SizedBox.expand(
        child: Image(
          image: imageProvider,
          fit: BoxFit.contain,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
              frame == null && !wasSynchronouslyLoaded
              ? const ProgressCenter()
              : child,
        ),
      ),
    );
  }
}
