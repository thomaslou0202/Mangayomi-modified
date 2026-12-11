import 'package:flutter/material.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/bytes_resize_image.dart';

/// Default upper bound on the encoded byte size of a thumbnail-sized cover
/// after `BytesResizeImage` resamples. 200 KB roughly maps to a 400x600
/// JPEG / WebP — sharp enough at typical grid / list display sizes on
/// high-DPR screens, while keeping the *decoded* RAM footprint small (the
/// resampled image goes into Flutter's `imageCache` decoded, where every
/// saved KB matters).
const int _coverMaxBytes = 200 << 10;

/// Returns an `ImageProvider` for a manga / anime cover URL that decodes at
/// thumbnail resolution rather than the source resolution.
///
/// Source covers are commonly 720x1080 or larger (~3 MB decoded RGBA per
/// cover). When used directly in a library grid or list, every visible
/// thumbnail fills `imageCache` with a 3 MB blob even though it renders at
/// ~150x220 logical pixels. Wrapping the provider in `BytesResizeImage`
/// instructs the decoder to resample to a much smaller bitmap before it
/// hits the cache, so the same in-memory budget holds far more thumbnails
/// and scrolling stops thrashing.
///
/// Use this for thumbnail call sites (library grid / list, browse search
/// cards, tracker results, calendar, etc.). Do *not* use it for large hero
/// covers (manga detail page) or for reader pages, which need full
/// resolution.
ImageProvider coverProvider(
  String url, {
  Map<String, String>? headers,
  int maxBytes = _coverMaxBytes,
  bool cache = true,
  Duration? cacheMaxAge,
}) {
  return BytesResizeImage(
    CustomExtendedNetworkImageProvider(
      url,
      headers: headers,
      cache: cache,
      cacheMaxAge: cacheMaxAge,
      // A cover from a host that does not answer gives up and shows its
      // title, rather than staying an empty tile for minutes.
      timeLimit: const Duration(seconds: 20),
    ),
    maxBytes: maxBytes,
  );
}

Widget cachedNetworkImage({
  Map<String, String>? headers,
  required String imageUrl,
  required double? width,
  required double? height,
  required BoxFit? fit,
  AlignmentGeometry? alignment,
  Widget errorWidget = const Icon(Symbols.error_rounded, fill: 1, size: 50),
}) {
  return _NetworkImage(
    image: CustomExtendedNetworkImageProvider(imageUrl, headers: headers),
    width: width,
    height: height,
    fit: fit,
    errorWidget: errorWidget,
  );
}

Widget cachedCompressedNetworkImage({
  Map<String, String>? headers,
  required String imageUrl,
  required double? width,
  required double? height,
  required BoxFit? fit,
  AlignmentGeometry? alignment,
  Widget errorWidget = const Icon(Symbols.error_rounded, fill: 1, size: 50),
  int maxBytes = 5 << 10,
}) {
  return _NetworkImage(
    image: BytesResizeImage(
      CustomExtendedNetworkImageProvider(imageUrl, headers: headers),
      maxBytes: maxBytes,
    ),
    width: width,
    height: height,
    fit: fit,
    errorWidget: errorWidget,
    evictOnDispose: true,
  );
}

/// A network image that shows nothing while loading and [errorWidget] when
/// it fails, as the `ExtendedImage` it replaces did.
///
/// [alignment] is not taken: the old widget never passed it on, so every
/// caller has always been centred.
class _NetworkImage extends StatefulWidget {
  const _NetworkImage({
    required this.image,
    required this.width,
    required this.height,
    required this.fit,
    required this.errorWidget,
    this.evictOnDispose = false,
  });

  final ImageProvider image;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final Widget errorWidget;

  /// Drops the decoded image from imageCache once the widget goes away. The
  /// heavily downsampled banners / history thumbnails are cheap to decode
  /// again, and keeping them would only crowd out the covers still on
  /// screen.
  final bool evictOnDispose;

  @override
  State<_NetworkImage> createState() => _NetworkImageState();
}

class _NetworkImageState extends State<_NetworkImage> {
  @override
  void dispose() {
    if (widget.evictOnDispose) {
      final image = widget.image;
      // Same condition as ExtendedImage's clearMemoryCacheWhenDispose: only
      // an image that finished loading and is kept in the cache is dropped.
      image.obtainCacheStatus(configuration: ImageConfiguration.empty).then((
        status,
      ) {
        if (status?.keepAlive ?? false) image.evict();
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Image(
      image: widget.image,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stackTrace) => widget.errorWidget,
    );
  }
}
