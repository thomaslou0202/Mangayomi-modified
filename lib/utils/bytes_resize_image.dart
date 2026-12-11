import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Decodes [imageProvider] small enough that the decoded bitmap is about
/// `maxBytes / encodedLength` of its full size, so a thumbnail fills
/// `imageCache` with kilobytes instead of a full-resolution bitmap.
///
/// Flutter's own `ResizeImage` only takes a target width / height, which
/// would mean working out a display size at every call site; covers come in
/// every resolution, and scaling by the encoded size is what
/// `ExtendedResizeImage` (extended_image) did before that package was
/// dropped. The size calculation is kept the same so the thumbnails' memory
/// footprint does not change.
///
/// Images whose encoded bytes are already within [maxBytes] decode at their
/// own size.
@immutable
class BytesResizeImage extends ImageProvider<BytesResizeKey> {
  const BytesResizeImage(this.imageProvider, {this.maxBytes = 50 << 10})
    : assert(maxBytes > 0);

  /// The provider whose image is decoded smaller.
  final ImageProvider imageProvider;

  /// Upper bound on the *encoded* size the decoded image is scaled to stand
  /// for; see the class comment.
  final int maxBytes;

  /// The decode size for an image of [width] x [height] whose encoded bytes
  /// are [encodedLength], or null when it is small enough already.
  ///
  /// Same arithmetic as `ExtendedResizeImage`: keep the pixel count in the
  /// ratio `maxBytes / encodedLength` and the aspect ratio unchanged. Never
  /// below one pixel a side, which would fail to decode.
  static ({int width, int height})? targetSize({
    required int width,
    required int height,
    required int encodedLength,
    required int maxBytes,
  }) {
    if (maxBytes >= encodedLength || width <= 0 || height <= 0) return null;
    // Decoded pixels are 4 bytes; the factor cancels out but keeps the
    // integer rounding identical to the old implementation.
    const bytesPerPixel = 4;
    final totalBytes = width * height * bytesPerPixel;
    final pixels = (totalBytes * maxBytes ~/ encodedLength) ~/ bytesPerPixel;
    final ratio = width / height;
    final targetHeight = math.sqrt(pixels / ratio).floor();
    final targetWidth = (ratio * targetHeight).floor();
    return (width: math.max(1, targetWidth), height: math.max(1, targetHeight));
  }

  @override
  Future<BytesResizeKey> obtainKey(ImageConfiguration configuration) {
    // Network providers answer synchronously; staying synchronous lets an
    // image already in imageCache show on the first frame, without a blank
    // flash while a Future resolves.
    final inner = imageProvider.obtainKey(configuration);
    if (inner is SynchronousFuture<Object>) {
      BytesResizeKey? key;
      inner.then((value) => key = BytesResizeKey(value, maxBytes));
      return SynchronousFuture<BytesResizeKey>(key!);
    }
    return inner.then((value) => BytesResizeKey(value, maxBytes));
  }

  @override
  ImageStreamCompleter loadImage(
    BytesResizeKey key,
    ImageDecoderCallback decode,
  ) {
    Future<ui.Codec> decodeResized(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) {
      assert(
        getTargetSize == null,
        'BytesResizeImage cannot wrap a provider that sizes its own decode.',
      );
      final encodedLength = buffer.length;
      return decode(
        buffer,
        getTargetSize: (intrinsicWidth, intrinsicHeight) {
          final size = targetSize(
            width: intrinsicWidth,
            height: intrinsicHeight,
            encodedLength: encodedLength,
            maxBytes: maxBytes,
          );
          return size == null
              ? const ui.TargetImageSize()
              : ui.TargetImageSize(width: size.width, height: size.height);
        },
      );
    }

    final completer = imageProvider.loadImage(key.providerKey, decodeResized);
    if (!kReleaseMode) {
      completer.debugLabel =
          '${completer.debugLabel} - Resized(maxBytes: $maxBytes)';
    }
    return completer;
  }

  // evict() is deliberately the inherited one: it drops only this resized
  // entry from imageCache. Forwarding to the wrapped network provider would
  // also delete its file from the disk cache.

  @override
  bool operator ==(Object other) =>
      other is BytesResizeImage &&
      other.runtimeType == runtimeType &&
      other.imageProvider == imageProvider &&
      other.maxBytes == maxBytes;

  @override
  int get hashCode => Object.hash(imageProvider, maxBytes);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'BytesResizeImage')}($imageProvider, maxBytes: $maxBytes)';
}

/// The [ImageCache] key of a [BytesResizeImage]: the wrapped provider's key
/// plus the size bound, so the same cover at two bounds is two entries.
@immutable
class BytesResizeKey {
  const BytesResizeKey(this.providerKey, this.maxBytes);

  final Object providerKey;
  final int maxBytes;

  @override
  bool operator ==(Object other) =>
      other is BytesResizeKey &&
      other.providerKey == providerKey &&
      other.maxBytes == maxBytes;

  @override
  int get hashCode => Object.hash(providerKey, maxBytes);
}
