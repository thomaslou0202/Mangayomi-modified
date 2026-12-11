import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/bytes_resize_image.dart';
import 'package:mangayomi/utils/cached_network.dart';

/// A PNG of [width] x [height] with per-pixel noise, so its encoded size is
/// large enough for the byte bound to matter.
Future<Uint8List> _noisyPng(int width, int height) async {
  final pixels = Uint8List(width * height * 4);
  var seed = 7;
  for (var i = 0; i < pixels.length; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    pixels[i] = (i % 4 == 3) ? 255 : seed >> 16;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final image = await completer.future;
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ImageInfo> _resolve(ImageProvider provider) {
  final completer = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      completer.complete(info);
    },
    onError: (error, stack) {
      stream.removeListener(listener);
      completer.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

void main() {
  group('BytesResizeImage.targetSize', () {
    test('keeps an image already within the bound at its own size', () {
      expect(
        BytesResizeImage.targetSize(
          width: 720,
          height: 1080,
          encodedLength: 100 << 10,
          maxBytes: 200 << 10,
        ),
        isNull,
      );
    });

    test('scales the pixel count by maxBytes / encoded length', () {
      // A quarter of the bytes -> a quarter of the pixels -> half a side.
      final size = BytesResizeImage.targetSize(
        width: 800,
        height: 1200,
        encodedLength: 800 << 10,
        maxBytes: 200 << 10,
      )!;
      expect(size.width, 400);
      expect(size.height, 600);
    });

    test('matches the ExtendedResizeImage arithmetic it replaces', () {
      // Hand-computed with extended_image_library 5.0.1's _resize for a
      // 720x1080 cover of 1.5 MB at the default 200 KB cover bound.
      final size = BytesResizeImage.targetSize(
        width: 720,
        height: 1080,
        encodedLength: 1500000,
        maxBytes: 200 << 10,
      )!;
      expect(size.width, 266);
      expect(size.height, 399);
    });

    test('never asks for a zero-pixel side', () {
      final size = BytesResizeImage.targetSize(
        width: 4000,
        height: 10,
        encodedLength: 1 << 20,
        maxBytes: 1,
      )!;
      expect(size.width, greaterThanOrEqualTo(1));
      expect(size.height, greaterThanOrEqualTo(1));
    });
  });

  group('BytesResizeImage', () {
    test('equal wrappers give equal, synchronous cache keys', () async {
      final a = BytesResizeImage(
        CustomExtendedNetworkImageProvider('https://example.com/a.jpg'),
        maxBytes: 1000,
      );
      final b = BytesResizeImage(
        CustomExtendedNetworkImageProvider('https://example.com/a.jpg'),
        maxBytes: 1000,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      final keyA = a.obtainKey(ImageConfiguration.empty);
      expect(keyA, isA<SynchronousFuture<BytesResizeKey>>());
      expect(await keyA, await b.obtainKey(ImageConfiguration.empty));

      final other = BytesResizeImage(
        CustomExtendedNetworkImageProvider('https://example.com/a.jpg'),
        maxBytes: 2000,
      );
      expect(
        await other.obtainKey(ImageConfiguration.empty),
        isNot(await keyA),
      );
    });

    testWidgets('decodes a large image smaller', (tester) async {
      await tester.runAsync(() async {
        final png = await _noisyPng(64, 96);
        final info = await _resolve(
          BytesResizeImage(MemoryImage(png), maxBytes: png.length ~/ 4),
        );
        // A quarter of the bytes: about half of each side.
        expect(info.image.width, inInclusiveRange(30, 32));
        expect(info.image.height, inInclusiveRange(46, 48));
        info.dispose();
      });
    });

    testWidgets('leaves a small image at full size', (tester) async {
      await tester.runAsync(() async {
        final png = await _noisyPng(20, 30);
        final info = await _resolve(
          BytesResizeImage(MemoryImage(png), maxBytes: png.length * 2),
        );
        expect(info.image.width, 20);
        expect(info.image.height, 30);
        info.dispose();
      });
    });
  });

  group('cachedNetworkImage', () {
    testWidgets('shows the error widget when the image fails', (tester) async {
      // A data URI never touches the disk cache or the network, and these
      // bytes are not an image.
      final url = 'data:image/png;base64,${base64Encode([1, 2, 3, 4])}';
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: cachedNetworkImage(
            imageUrl: url,
            width: 40,
            height: 40,
            fit: BoxFit.cover,
            errorWidget: const Text('failed'),
          ),
        ),
      );
      expect(find.text('failed'), findsNothing);
      for (var i = 0; i < 20 && find.text('failed').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('failed'), findsOneWidget);
    });

    testWidgets('shows the image when it loads', (tester) async {
      final png = await tester.runAsync(() => _noisyPng(8, 8));
      final url = 'data:image/png;base64,${base64Encode(png!)}';
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: cachedCompressedNetworkImage(
            imageUrl: url,
            width: 40,
            height: 40,
            fit: BoxFit.cover,
            errorWidget: const Text('failed'),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('failed'), findsNothing);
      final raw = tester.widget<RawImage>(find.byType(RawImage));
      expect(raw.image, isNotNull);
    });
  });
}
