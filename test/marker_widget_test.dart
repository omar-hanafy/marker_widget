import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
// Exercise the SDK ink controller still used by existing consumers.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marker_widget/marker_widget.dart';
import 'package:material_ui/material_ui.dart' as modern;

Uint8List _onePixelPng() => Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _DummyLocalizations {
  const _DummyLocalizations();
}

class _CountingLocalizationsDelegate
    extends LocalizationsDelegate<_DummyLocalizations> {
  int loadCount = 0;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<_DummyLocalizations> load(Locale locale) async {
    loadCount++;
    return const _DummyLocalizations();
  }

  @override
  bool shouldReload(_CountingLocalizationsDelegate old) => false;
}

class _TestAssetBundle extends CachingAssetBundle {
  _TestAssetBundle(this.name);

  final String name;

  @override
  Future<ByteData> load(String key) async => ByteData(0);
}

class _LifecycleProbe extends StatefulWidget {
  const _LifecycleProbe({this.onInit, this.onDispose});

  final VoidCallback? onInit;
  final VoidCallback? onDispose;

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit?.call();
  }

  @override
  void dispose() {
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF00FF00));
}

/// An image provider whose decode completes only when [gate] is completed,
/// so tests control exactly when an image dependency becomes ready.
class _GatedImageProvider extends ImageProvider<_GatedImageProvider> {
  _GatedImageProvider(this.gate);

  final Completer<ui.Image> gate;
  int resolveCount = 0;
  final Completer<void> _firstResolved = Completer<void>();

  Future<void> get firstResolved => _firstResolved.future;

  @override
  Future<_GatedImageProvider> obtainKey(ImageConfiguration configuration) {
    resolveCount++;
    if (!_firstResolved.isCompleted) {
      _firstResolved.complete();
    }
    return SynchronousFuture<_GatedImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _GatedImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      gate.future.then((ui.Image image) => ImageInfo(image: image)),
    );
  }
}

class _FailingImageProvider extends ImageProvider<_FailingImageProvider> {
  const _FailingImageProvider();

  @override
  Future<_FailingImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_FailingImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _FailingImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      Future<ImageInfo>.error(StateError('decode failed')),
    );
  }
}

class _SizeKeyedImageProvider extends ImageProvider<(Object, Size?)> {
  _SizeKeyedImageProvider({required this.expectedSize, required this.gate});

  final Size expectedSize;
  final Completer<ui.Image> gate;
  final Object _identity = Object();
  final List<Size?> resolvedSizes = <Size?>[];

  @override
  Future<(Object, Size?)> obtainKey(ImageConfiguration configuration) {
    resolvedSizes.add(configuration.size);
    return SynchronousFuture<(Object, Size?)>((_identity, configuration.size));
  }

  @override
  ImageStreamCompleter loadImage(
    (Object, Size?) key,
    ImageDecoderCallback decode,
  ) {
    if (key.$2 != expectedSize) {
      return OneFrameImageStreamCompleter(
        Future<ImageInfo>.error(
          StateError(
            'expected image configuration $expectedSize, got ${key.$2}',
          ),
        ),
      );
    }
    return OneFrameImageStreamCompleter(
      gate.future.then((ui.Image image) => ImageInfo(image: image)),
    );
  }
}

/// Makes every image-configuration field part of the cache key, so a warmed
/// image is available synchronously only when the widget resolves it with the
/// same configuration as its declared dependency.
class _ConfigurationKeyedImageProvider
    extends ImageProvider<(Object, ImageConfiguration)> {
  _ConfigurationKeyedImageProvider(this.image);

  final ui.Image image;
  final Object _identity = Object();
  final List<ImageConfiguration> resolvedConfigurations =
      <ImageConfiguration>[];
  int loadCount = 0;

  @override
  Future<(Object, ImageConfiguration)> obtainKey(
    ImageConfiguration configuration,
  ) {
    resolvedConfigurations.add(configuration);
    return SynchronousFuture<(Object, ImageConfiguration)>((
      _identity,
      configuration,
    ));
  }

  @override
  ImageStreamCompleter loadImage(
    (Object, ImageConfiguration) key,
    ImageDecoderCallback decode,
  ) {
    loadCount++;
    return OneFrameImageStreamCompleter(
      Future<ImageInfo>.value(ImageInfo(image: image.clone())),
    );
  }
}

// Paint through the public Material controller using this marker's render box.
// Ink itself looks up a GlobalKey in the live binding's BuildOwner.
class _MaterialInkProbe extends LeafRenderObjectWidget {
  const _MaterialInkProbe({required this.standalone, required this.onStyle});

  final bool standalone;
  final ValueChanged<TextStyle> onStyle;

  @override
  RenderProxyBox createRenderObject(BuildContext context) {
    final box = _InkProbeBox();
    final style = DefaultTextStyle.of(context).style;
    onStyle(style);
    final decoration = BoxDecoration(color: style.color);
    box.disposeInk = standalone
        ? modern.InkDecoration(
            controller: modern.Material.of(context),
            referenceBox: box,
            decoration: decoration,
            configuration: ImageConfiguration.empty,
          ).dispose
        : InkDecoration(
            controller: Material.of(context),
            referenceBox: box,
            decoration: decoration,
            configuration: ImageConfiguration.empty,
          ).dispose;
    return box;
  }
}

class _InkProbeBox extends RenderProxyBox {
  late final VoidCallback disposeInk;

  @override
  void dispose() {
    disposeInk();
    super.dispose();
  }
}

class _ThemeColorBox extends StatelessWidget {
  const _ThemeColorBox();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: Theme.of(context).colorScheme.primary);
  }
}

class _ThrowingBuildWidget extends StatelessWidget {
  const _ThrowingBuildWidget();

  @override
  Widget build(BuildContext context) => throw StateError('build exploded');
}

class _ThrowingLayoutWidget extends LeafRenderObjectWidget {
  const _ThrowingLayoutWidget();

  @override
  RenderObject createRenderObject(BuildContext context) => _ThrowingLayoutBox();
}

class _ThrowingLayoutBox extends RenderBox {
  @override
  void performLayout() => throw StateError('layout exploded');
}

class _ThrowingPainter extends CustomPainter {
  const _ThrowingPainter();

  @override
  void paint(Canvas canvas, Size size) => throw StateError('paint exploded');

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _ThrowingDisposeProbe extends StatefulWidget {
  const _ThrowingDisposeProbe();

  @override
  State<_ThrowingDisposeProbe> createState() => _ThrowingDisposeProbeState();
}

class _ThrowingDisposeProbeState extends State<_ThrowingDisposeProbe> {
  @override
  void dispose() {
    super.dispose();
    throw StateError('dispose exploded');
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF0000FF));
}

class _LocaleRecorder extends StatelessWidget {
  const _LocaleRecorder({required this.onLocale});

  final ValueChanged<Locale?> onLocale;

  @override
  Widget build(BuildContext context) {
    onLocale(Localizations.maybeLocaleOf(context));
    return const ColoredBox(color: Color(0xFFFF00FF));
  }
}

Future<ui.Image> _solidImage(Color color, {int size = 8}) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    Paint()..color = color,
  );
  final ui.Picture picture = recorder.endRecording();
  try {
    return await picture.toImage(size, size);
  } finally {
    picture.dispose();
  }
}

Future<Color> _centerPixel(Uint8List pngBytes) async {
  final ui.Image decoded = await decodeImageFromList(pngBytes);
  try {
    final ByteData? data = await decoded.toByteData();
    final int x = decoded.width ~/ 2;
    final int y = decoded.height ~/ 2;
    final int offset = (y * decoded.width + x) * 4;
    return Color.fromARGB(
      data!.getUint8(offset + 3),
      data.getUint8(offset),
      data.getUint8(offset + 1),
      data.getUint8(offset + 2),
    );
  } finally {
    decoded.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MarkerIcon', () {
    late Uint8List validPngBytes;

    setUp(() {
      validPngBytes = _onePixelPng();
    });

    MarkerIcon buildIcon({
      Size logicalSize = const Size(100, 100),
      double pixelRatio = 2.0,
      Uint8List? bytes,
    }) {
      return MarkerIcon(
        bytes: bytes ?? validPngBytes,
        logicalSize: logicalSize,
        pixelRatio: pixelRatio,
      );
    }

    test('stores bytes metadata and size', () {
      final icon = buildIcon();

      expect(icon.bytes, validPngBytes);
      expect(icon.logicalSize, const Size(100, 100));
      expect(icon.pixelRatio, 2.0);
      expect(icon.sizeInBytes, validPngBytes.lengthInBytes);
    });

    test('compares bytes structurally', () {
      final icon1 = buildIcon(bytes: Uint8List.fromList(validPngBytes));
      final icon2 = buildIcon(bytes: Uint8List.fromList(validPngBytes));

      expect(icon1, icon2);
      expect(icon1.hashCode, icon2.hashCode);
    });

    test('copies bytes defensively at construction', () {
      final source = Uint8List.fromList(validPngBytes);
      final icon = buildIcon(bytes: source);

      source[0] = 0x00;

      expect(icon.bytes[0], 0x89);
      expect(icon, buildIcon());
    });

    test('exposes bytes as an unmodifiable view', () {
      final icon = buildIcon();

      expect(() => icon.bytes[0] = 0x00, throwsUnsupportedError);
    });

    test('describes itself in toString', () {
      final icon = buildIcon();

      expect(
        icon.toString(),
        'MarkerIcon(100.0x100.0 @2.0x, ${validPngBytes.length} bytes)',
      );
    });

    group('toMapBitmap', () {
      test('defaults to logical-size dimensions', () {
        final bitmap = buildIcon(logicalSize: const Size(80, 60)).toMapBitmap();

        expect(bitmap, isA<BytesMapBitmap>());
        expect(bitmap.width, 80);
        expect(bitmap.height, 60);
        expect(bitmap.bitmapScaling, MapBitmapScaling.auto);
      });

      test('supports width-only scaling', () {
        final bitmap = buildIcon().toMapBitmap(
          options: const MapBitmapOptions(width: 48),
        );

        expect(bitmap.width, 48);
        expect(bitmap.height, isNull);
      });

      test('supports imagePixelRatio metadata', () {
        final bitmap = buildIcon().toMapBitmap(
          options: const MapBitmapOptions(imagePixelRatio: 3.0),
        );

        expect(bitmap.width, isNull);
        expect(bitmap.height, isNull);
        expect(bitmap.imagePixelRatio, 3.0);
      });

      test('supports pixel-perfect rendered DPR metadata', () {
        final bitmap = buildIcon(pixelRatio: 3.5)
            .toMapBitmap(options: const MapBitmapOptions.pixelPerfect());

        expect(bitmap.width, isNull);
        expect(bitmap.height, isNull);
        expect(bitmap.imagePixelRatio, 3.5);
      });

      test('supports raw scaling none path', () {
        final bitmap = buildIcon().toMapBitmap(
          options: const MapBitmapOptions(bitmapScaling: MapBitmapScaling.none),
        );

        expect(bitmap.bitmapScaling, MapBitmapScaling.none);
        expect(bitmap.width, isNull);
        expect(bitmap.height, isNull);
      });

      test('constructor rejects empty bytes', () {
        expect(
          () => buildIcon(bytes: Uint8List(0)),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws for scaling none combined with width', () {
        final icon = buildIcon();

        expect(
          () => icon.toMapBitmap(
            options: const MapBitmapOptions(
              bitmapScaling: MapBitmapScaling.none,
              width: 24,
            ),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot be combined with width'),
            ),
          ),
        );
      });

      test('throws for scaling none combined with rendered DPR', () {
        final icon = buildIcon();

        expect(
          () => icon.toMapBitmap(
            options: const MapBitmapOptions(
              bitmapScaling: MapBitmapScaling.none,
              useRenderedPixelRatio: true,
            ),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot be combined with width'),
            ),
          ),
        );
      });

      test('throws when rendered DPR is combined with explicit metadata', () {
        final icon = buildIcon();

        expect(
          () => icon.toMapBitmap(
            options: const MapBitmapOptions(
              width: 24,
              useRenderedPixelRatio: true,
            ),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('useRenderedPixelRatio cannot be combined'),
            ),
          ),
        );
      });

      test('throws for non-positive width', () {
        final icon = buildIcon();

        expect(
          () => icon.toMapBitmap(options: const MapBitmapOptions(width: 0)),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('MapBitmapOptions.width must be > 0'),
            ),
          ),
        );
      });

      test('throws for non-positive height', () {
        final icon = buildIcon();

        expect(
          () => icon.toMapBitmap(options: const MapBitmapOptions(height: -1)),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('MapBitmapOptions.height must be > 0'),
            ),
          ),
        );
      });

      test('throws for non-positive imagePixelRatio', () {
        final icon = buildIcon();

        expect(
          () => icon.toMapBitmap(
            options: const MapBitmapOptions(imagePixelRatio: 0),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('MapBitmapOptions.imagePixelRatio must be > 0'),
            ),
          ),
        );
      });

      test('throws for non-finite bitmap dimensions', () {
        final icon = buildIcon();

        for (final options in const [
          MapBitmapOptions(width: double.nan),
          MapBitmapOptions(width: double.infinity),
          MapBitmapOptions(height: double.nan),
          MapBitmapOptions(imagePixelRatio: double.nan),
        ]) {
          expect(
            () => icon.toMapBitmap(options: options),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('finite'),
              ),
            ),
            reason: 'expected rejection for $options',
          );
        }
      });

      test('constructor rejects invalid icon metadata', () {
        for (final Size size in const <Size>[
          Size.zero,
          Size(-1, 100),
          Size(double.nan, 100),
          Size(double.infinity, 100),
        ]) {
          expect(
            () => buildIcon(logicalSize: size),
            throwsA(isA<ArgumentError>()),
            reason: 'expected rejection for $size',
          );
        }

        for (final double dpr in const <double>[
          0,
          -1,
          double.nan,
          double.infinity,
        ]) {
          expect(
            () => buildIcon(pixelRatio: dpr),
            throwsA(isA<ArgumentError>()),
            reason: 'expected rejection for $dpr',
          );
        }
      });
    });

    test('toMapBitmap returns the identical descriptor for repeated calls', () {
      final icon = buildIcon();

      final first = icon.toMapBitmap();
      final second = icon.toMapBitmap();

      expect(identical(first, second), isTrue);
    });

    test('toMapBitmap memoizes per bitmap options value', () {
      final icon = buildIcon();

      final auto = icon.toMapBitmap();
      final sized = icon.toMapBitmap(
        options: const MapBitmapOptions(width: 40),
      );
      final sizedAgain = icon.toMapBitmap(
        options: const MapBitmapOptions(width: 40),
      );

      expect(identical(auto, sized), isFalse);
      expect(identical(sized, sizedAgain), isTrue);
      expect(sized.width, 40);
    });

    test('markers built from the same icon stay equal across rebuilds', () {
      final icon = buildIcon();
      const base = Marker(markerId: MarkerId('stable'), position: LatLng(1, 2));

      final marker1 = icon.toMarker(base: base);
      final marker2 = icon.toMarker(base: base);

      expect(marker1, marker2);
    });

    test('toBitmapDescriptor delegates to map bitmap conversion', () {
      final descriptor = buildIcon().toBitmapDescriptor();

      expect(descriptor, isA<BitmapDescriptor>());
      expect(descriptor, isA<BytesMapBitmap>());
    });

    test('toBitmapDescriptor forwards bitmap options', () {
      final descriptor = buildIcon().toBitmapDescriptor(
        options: const MapBitmapOptions(imagePixelRatio: 3.5),
      );

      expect(descriptor, isA<BytesMapBitmap>());
      expect((descriptor as BytesMapBitmap).imagePixelRatio, 3.5);
    });

    test('toGroundOverlayBitmap produces raw bitmap', () {
      final bitmap = buildIcon().toGroundOverlayBitmap();

      expect(bitmap.bitmapScaling, MapBitmapScaling.none);
      expect(bitmap.width, isNull);
      expect(bitmap.height, isNull);
    });

    test('toBitmapGlyph wraps the map bitmap', () {
      final glyph = buildIcon().toBitmapGlyph();

      expect(glyph, isA<BitmapGlyph>());
      expect(glyph.bitmap, isA<BytesMapBitmap>());
    });

    test('toBitmapGlyph forwards bitmap options', () {
      final glyph = buildIcon().toBitmapGlyph(
        options: const MapBitmapOptions(width: 18),
      );

      expect(glyph.bitmap, isA<BytesMapBitmap>());
      expect((glyph.bitmap as BytesMapBitmap).width, 18);
    });

    test('toPinConfig builds glyph-backed pin', () {
      final pinConfig = buildIcon().toPinConfig(
        backgroundColor: Colors.blue,
        borderColor: Colors.white,
      );

      expect(pinConfig.backgroundColor, Colors.blue);
      expect(pinConfig.borderColor, Colors.white);
      expect(pinConfig.glyph, isA<BitmapGlyph>());
    });

    test('toPinConfig forwards bitmap options to the glyph bitmap', () {
      final pinConfig = buildIcon().toPinConfig(
        options: const MapBitmapOptions(imagePixelRatio: 4.0),
      );

      expect(pinConfig.glyph, isA<BitmapGlyph>());
      expect(
        ((pinConfig.glyph! as BitmapGlyph).bitmap as BytesMapBitmap)
            .imagePixelRatio,
        4.0,
      );
    });

    test('toMarker forwards the base marker configuration', () {
      final marker = buildIcon().toMarker(
        base: const Marker(
          markerId: MarkerId('marker-id'),
          position: LatLng(10, 20),
          zIndexInt: 7,
          flat: true,
        ),
      );

      expect(marker.markerId, const MarkerId('marker-id'));
      expect(marker.position, const LatLng(10, 20));
      expect(marker.zIndexInt, 7);
      expect(marker.flat, isTrue);
      expect(marker.icon, isA<BytesMapBitmap>());
    });

    test('toMarker rejects an AdvancedMarker base', () {
      final icon = buildIcon();
      final advanced = AdvancedMarker(
        markerId: const MarkerId('adv'),
        position: const LatLng(1, 2),
      );

      expect(
        () => icon.toMarker(base: advanced),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('toAdvancedMarker'),
          ),
        ),
      );
    });

    test(
      'toAdvancedMarker forwards the base advanced marker configuration',
      () {
        final marker = buildIcon().toAdvancedMarker(
          base: AdvancedMarker(
            markerId: const MarkerId('advanced-id'),
            position: const LatLng(30, 40),
            zIndex: 9,
            collisionBehavior: MarkerCollisionBehavior.requiredAndHidesOptional,
          ),
        );

        expect(marker.markerId, const MarkerId('advanced-id'));
        expect(marker.position, const LatLng(30, 40));
        expect(marker.zIndexInt, 9);
        expect(
          marker.collisionBehavior,
          MarkerCollisionBehavior.requiredAndHidesOptional,
        );
        expect(marker.icon, isA<BytesMapBitmap>());
      },
    );

    test('toAdvancedPinMarker builds pin-based advanced marker', () {
      final marker = buildIcon().toAdvancedPinMarker(
        base: AdvancedMarker(
          markerId: const MarkerId('pin-id'),
          position: const LatLng(50, 60),
          collisionBehavior: MarkerCollisionBehavior.requiredAndHidesOptional,
        ),
        backgroundColor: Colors.white,
        borderColor: Colors.blue,
      );

      expect(marker.markerId, const MarkerId('pin-id'));
      expect(marker.position, const LatLng(50, 60));
      expect(
        marker.collisionBehavior,
        MarkerCollisionBehavior.requiredAndHidesOptional,
      );
      expect(marker.icon, isA<PinConfig>());
      final pinConfig = marker.icon as PinConfig;
      expect(pinConfig.backgroundColor, Colors.white);
      expect(pinConfig.borderColor, Colors.blue);
      expect(pinConfig.glyph, isA<BitmapGlyph>());
    });

    test('MapBitmapOptions.pixelPerfect uses rendered pixel ratio at conversion time', () {
      const options = MapBitmapOptions.pixelPerfect();

      expect(options.useRenderedPixelRatio, isTrue);
      expect(options.bitmapScaling, MapBitmapScaling.auto);
      expect(options.width, isNull);
      expect(options.height, isNull);
      expect(options.imagePixelRatio, isNull);
    });
  });

  group('MarkerIconRenderer', () {
    test('creates with default parameters', () {
      final renderer = MarkerIconRenderer();

      expect(renderer.defaultLogicalSize, const Size(96, 96));
      expect(renderer.enableCaching, isTrue);
      expect(renderer.maxCacheEntries, 64);
      expect(renderer.maxCacheBytes, 50 * 1024 * 1024);
      expect(renderer.maxConcurrentRenders, 1);
      expect(renderer.maxConcurrentImageLoads, 1);
      expect(renderer.maxRasterPixels, 4 * 1024 * 1024);
      expect(renderer.cacheSize, 0);
      expect(renderer.cacheSizeInBytes, 0);
    });

    test('rejects invalid renderer configuration at runtime', () {
      expect(
        () => MarkerIconRenderer(maxCacheEntries: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => MarkerIconRenderer(maxCacheBytes: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () =>
            MarkerIconRenderer(defaultLogicalSize: const Size(double.nan, 96)),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => MarkerIconRenderer(maxConcurrentRenders: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => MarkerIconRenderer(maxConcurrentImageLoads: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => MarkerIconRenderer(maxRasterPixels: 0),
        throwsA(isA<ArgumentError>()),
      );
    });

    testWidgets('limits concurrent renders to maxConcurrentRenders', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        maxConcurrentRenders: 2,
        enableCaching: false,
      );
      final context = tester.element(find.byType(Scaffold));

      var active = 0;
      var maxActive = 0;
      var completed = 0;

      await tester.runAsync(
        () => Future.wait<MarkerIcon>([
          for (var i = 0; i < 8; i++)
            renderer.render(
              _LifecycleProbe(
                onInit: () {
                  active++;
                  if (active > maxActive) {
                    maxActive = active;
                  }
                },
                onDispose: () {
                  active--;
                  completed++;
                },
              ),
              context: context,
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1.0,
              ),
            ),
        ]),
      );

      expect(completed, 8);
      expect(maxActive, lessThanOrEqualTo(2));
    });

    testWidgets('render gate also bounds image-backed captures', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        enableCaching: false,
        maxConcurrentRenders: 1,
        maxConcurrentImageLoads: 2,
      );
      final context = tester.element(find.byType(Scaffold));
      final provider = MemoryImage(_onePixelPng());
      var active = 0;
      var maxActive = 0;

      await tester.runAsync(
        () => Future.wait<MarkerIcon>(<Future<MarkerIcon>>[
          for (var i = 0; i < 6; i++)
            renderer.render(
              Stack(
                children: <Widget>[
                  Image(image: provider),
                  _LifecycleProbe(
                    onInit: () {
                      active++;
                      if (active > maxActive) {
                        maxActive = active;
                      }
                    },
                    onDispose: () => active--,
                  ),
                ],
              ),
              context: context,
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1,
                imageDependencies: <MarkerImageDependency>[
                  MarkerImageDependency(provider),
                ],
              ),
            ),
        ]),
      );

      expect(maxActive, 1);
    });

    testWidgets('renders all widgets concurrently when the gate is disabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        maxConcurrentRenders: null,
        enableCaching: false,
      );
      final context = tester.element(find.byType(Scaffold));

      var active = 0;
      var maxActive = 0;

      await tester.runAsync(
        () => Future.wait<MarkerIcon>([
          for (var i = 0; i < 8; i++)
            renderer.render(
              _LifecycleProbe(
                onInit: () {
                  active++;
                  if (active > maxActive) {
                    maxActive = active;
                  }
                },
                onDispose: () => active--,
              ),
              context: context,
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1.0,
              ),
            ),
        ]),
      );

      expect(maxActive, greaterThan(2));
    });

    testWidgets('rejects renders above maxRasterPixels', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(maxRasterPixels: 1000);
      final context = tester.element(find.byType(Scaffold));

      await expectLater(
        renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            pixelRatio: 2.0,
          ),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('maxRasterPixels'),
          ),
        ),
      );

      final withinBudget = await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            pixelRatio: 1.0,
          ),
        ),
      );

      expect(withinBudget!.bytes, isNotEmpty);
    });

    testWidgets('budgets the exact rounded output pixel area', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(maxRasterPixels: 100);
      final context = tester.element(find.byType(Scaffold));

      await expectLater(
        renderer.render(
          const SizedBox.shrink(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(9.1, 10.9),
            pixelRatio: 1,
          ),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(contains('10 x 11'), contains('110 physical pixels')),
          ),
        ),
      );
    });

    testWidgets('rejects non-finite logical size and pixel ratio', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      Future<void> expectRejected(MarkerRenderOptions options) {
        return expectLater(
          renderer.render(const SizedBox(), context: context, options: options),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message,
              'message',
              contains('finite'),
            ),
          ),
        );
      }

      await expectRejected(
        MarkerRenderOptions(logicalSize: const Size(double.nan, 100)),
      );
      await expectRejected(
        MarkerRenderOptions(logicalSize: const Size(double.infinity, 100)),
      );
      await expectRejected(
        MarkerRenderOptions(
          logicalSize: const Size(50, 50),
          pixelRatio: double.nan,
        ),
      );
      await expectRejected(
        MarkerRenderOptions(
          logicalSize: const Size(50, 50),
          pixelRatio: double.infinity,
        ),
      );
    });

    testWidgets('rejects non-finite resolved physical dimensions', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        enableCaching: false,
        maxRasterPixels: null,
      );
      final context = tester.element(find.byType(Scaffold));

      await expectLater(
        renderer.render(
          const SizedBox.shrink(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(1e308, 1),
            pixelRatio: 2,
          ),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('physical dimensions'),
          ),
        ),
      );
    });

    testWidgets('throws for non-positive logical size', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      await expectLater(
        renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(logicalSize: const Size(0, 100)),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('must both be > 0'),
          ),
        ),
      );
    });

    testWidgets('throws for non-positive pixel ratio', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      await expectLater(
        renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(pixelRatio: 0),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('pixelRatio must be > 0'),
          ),
        ),
      );
    });

    testWidgets('caches by cache key', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      final icon1 = await tester.runAsync(
        () => renderer.render(
          Container(width: 30, height: 30, color: Colors.red),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(30, 30),
            cacheKey: 'cache-key',
          ),
        ),
      );

      final icon2 = await tester.runAsync(
        () => renderer.render(
          Container(width: 30, height: 30, color: Colors.blue),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(30, 30),
            cacheKey: 'cache-key',
          ),
        ),
      );

      expect(renderer.isCached('cache-key'), isTrue);
      expect(identical(icon1, icon2), isTrue);
      expect(renderer.cacheSize, 1);
    });

    testWidgets('does not reuse a cached icon for a different logical size', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      Future<MarkerIcon?> renderSized(Size size) => tester.runAsync(
        () => renderer.render(
          const ColoredBox(color: Colors.red),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: size,
            pixelRatio: 1.0,
            cacheKey: 'sized',
          ),
        ),
      );

      final small = await renderSized(const Size(24, 24));
      final large = await renderSized(const Size(48, 48));

      expect(small!.logicalSize, const Size(24, 24));
      expect(large!.logicalSize, const Size(48, 48));
      expect(identical(small, large), isFalse);
      expect(renderer.cacheSize, 2);
    });

    testWidgets('does not reuse a cached icon for a different pixel ratio', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      Future<MarkerIcon?> renderAtDpr(double dpr) => tester.runAsync(
        () => renderer.render(
          const ColoredBox(color: Colors.green),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            pixelRatio: dpr,
            cacheKey: 'dpr',
          ),
        ),
      );

      final lowDpr = await renderAtDpr(1.0);
      final highDpr = await renderAtDpr(3.0);

      expect(lowDpr!.pixelRatio, 1.0);
      expect(highDpr!.pixelRatio, 3.0);
      expect(identical(lowDpr, highDpr), isFalse);
    });

    testWidgets(
      'concurrent same-key renders with different sizes render separately',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );

        final renderer = MarkerIconRenderer();
        final context = tester.element(find.byType(Scaffold));

        final results = await tester.runAsync(
          () => Future.wait<MarkerIcon>([
            renderer.render(
              const ColoredBox(color: Colors.blue),
              context: context,
              options: MarkerRenderOptions(
                logicalSize: const Size(24, 24),
                pixelRatio: 1.0,
                cacheKey: 'race',
              ),
            ),
            renderer.render(
              const ColoredBox(color: Colors.blue),
              context: context,
              options: MarkerRenderOptions(
                logicalSize: const Size(48, 48),
                pixelRatio: 1.0,
                cacheKey: 'race',
              ),
            ),
          ]),
        );

        expect(results![0].logicalSize, const Size(24, 24));
        expect(results[1].logicalSize, const Size(48, 48));
        expect(renderer.cacheSize, 2);
      },
    );

    testWidgets('does not cache when disabled', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      final icon1 = await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            cacheKey: 'no-cache',
          ),
        ),
      );

      final icon2 = await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            cacheKey: 'no-cache',
          ),
        ),
      );

      expect(identical(icon1, icon2), isFalse);
      expect(renderer.cacheSize, 0);
    });

    testWidgets('removeFromCache removes a cached entry', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            cacheKey: 'remove-me',
          ),
        ),
      );

      expect(renderer.isCached('remove-me'), isTrue);

      renderer.removeFromCache('remove-me');

      expect(renderer.isCached('remove-me'), isFalse);
      expect(renderer.cacheSize, 0);
      expect(renderer.cacheSizeInBytes, 0);
    });

    testWidgets('clearCache resets cache state', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            cacheKey: 'clear-me',
          ),
        ),
      );

      expect(renderer.cacheSize, 1);
      expect(renderer.cacheSizeInBytes, greaterThan(0));

      renderer.clearCache();

      expect(renderer.cacheSize, 0);
      expect(renderer.cacheSizeInBytes, 0);
    });

    testWidgets('clearCache invalidates stale pending renders', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      final (MarkerIcon slowIcon, MarkerIcon fastIcon) = (await tester.runAsync(
        () async {
          final gate = Completer<ui.Image>();
          final gatedProvider = _GatedImageProvider(gate);

          final Future<MarkerIcon> slowFuture = renderer.render(
            Image(image: gatedProvider),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              cacheKey: 'stale-clear',
              imageDependencies: [MarkerImageDependency(gatedProvider)],
            ),
          );

          renderer.clearCache();

          final Future<MarkerIcon> fastFuture = renderer.render(
            Container(width: 24, height: 24, color: Colors.blue),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              cacheKey: 'stale-clear',
            ),
          );

          final MarkerIcon fastIcon = await fastFuture;
          gate.complete(await _solidImage(const Color(0xFFFF0000)));
          final MarkerIcon slowIcon = await slowFuture;
          return (slowIcon, fastIcon);
        },
      ))!;

      expect(identical(slowIcon, fastIcon), isFalse);
      expect(renderer.isCached('stale-clear'), isTrue);
      expect(identical(renderer.peekCache('stale-clear'), fastIcon), isTrue);
    });

    testWidgets('removeFromCache invalidates stale pending renders', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      final (MarkerIcon slowIcon, MarkerIcon fastIcon) = (await tester.runAsync(
        () async {
          final gate = Completer<ui.Image>();
          final gatedProvider = _GatedImageProvider(gate);

          final Future<MarkerIcon> slowFuture = renderer.render(
            Image(image: gatedProvider),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              cacheKey: 'stale-remove',
              imageDependencies: [MarkerImageDependency(gatedProvider)],
            ),
          );

          renderer.removeFromCache('stale-remove');

          final Future<MarkerIcon> fastFuture = renderer.render(
            Container(width: 24, height: 24, color: Colors.blue),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              cacheKey: 'stale-remove',
            ),
          );

          final MarkerIcon fastIcon = await fastFuture;
          gate.complete(await _solidImage(const Color(0xFFFF0000)));
          final MarkerIcon slowIcon = await slowFuture;
          return (slowIcon, fastIcon);
        },
      ))!;

      expect(identical(slowIcon, fastIcon), isFalse);
      expect(renderer.isCached('stale-remove'), isTrue);
      expect(identical(renderer.peekCache('stale-remove'), fastIcon), isTrue);
    });

    testWidgets('evicts least recently used entries by maxCacheEntries', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        maxCacheEntries: 2,
        maxCacheBytes: null,
      );
      final context = tester.element(find.byType(Scaffold));

      Future<void> renderWithKey(String key) => tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            cacheKey: key,
          ),
        ),
      );

      await renderWithKey('a');
      await renderWithKey('b');

      expect(renderer.isCached('a'), isTrue);
      expect(renderer.isCached('b'), isTrue);

      await renderWithKey('c');

      expect(renderer.isCached('a'), isFalse);
      expect(renderer.isCached('b'), isTrue);
      expect(renderer.isCached('c'), isTrue);
    });

    testWidgets('shares pending renders for the same cache key', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      final results = await tester.runAsync(
        () => Future.wait<MarkerIcon>([
          renderer.render(
            const SizedBox(),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              cacheKey: 'pending-key',
            ),
          ),
          renderer.render(
            const SizedBox(),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              cacheKey: 'pending-key',
            ),
          ),
        ]),
      );

      expect(identical(results![0], results[1]), isTrue);
      expect(renderer.cacheSize, 1);
    });

    testWidgets(
      'does not cache oversized items when maxCacheBytes is exceeded',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );

        final renderer = MarkerIconRenderer(
          maxCacheEntries: 10,
          maxCacheBytes: 1,
        );
        final context = tester.element(find.byType(Scaffold));

        await tester.runAsync(
          () => renderer.render(
            const SizedBox(),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(10, 10),
              cacheKey: 'oversized',
            ),
          ),
        );

        expect(renderer.cacheSize, 0);
        expect(renderer.cacheSizeInBytes, 0);
        expect(renderer.isCached('oversized'), isFalse);
      },
    );

    testWidgets('evicts older entries to stay under maxCacheBytes', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));
      final measureRenderer = MarkerIconRenderer(maxCacheBytes: null);

      final sampleIcon = await tester.runAsync(
        () => measureRenderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(10, 10),
            cacheKey: 'measure',
          ),
        ),
      );

      final renderer = MarkerIconRenderer(
        maxCacheEntries: 10,
        maxCacheBytes: sampleIcon!.sizeInBytes,
      );

      await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(10, 10),
            cacheKey: 'first',
          ),
        ),
      );

      expect(renderer.cacheSize, 1);
      expect(renderer.isCached('first'), isTrue);

      await tester.runAsync(
        () => renderer.render(
          const SizedBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(10, 10),
            cacheKey: 'second',
          ),
        ),
      );

      expect(renderer.cacheSize, 1);
      expect(renderer.isCached('first'), isFalse);
      expect(renderer.isCached('second'), isTrue);
    });

    testWidgets('sanitizes screen geometry out of the rendered MediaQuery', (
      tester,
    ) async {
      const paddedData = MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(top: 47, bottom: 34),
        viewPadding: EdgeInsets.only(top: 47, bottom: 34),
        viewInsets: EdgeInsets.only(bottom: 250),
        systemGestureInsets: EdgeInsets.all(20),
        textScaler: TextScaler.linear(1.5),
        displayFeatures: [
          ui.DisplayFeature(
            bounds: Rect.fromLTWH(195, 0, 10, 800),
            type: ui.DisplayFeatureType.hinge,
            state: ui.DisplayFeatureState.postureFlat,
          ),
        ],
      );

      final marker = Container(key: UniqueKey());
      await tester.pumpWidget(
        MediaQuery(
          data: paddedData,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: marker,
          ),
        ),
      );

      final context = tester.element(find.byWidget(marker));
      final renderer = MarkerIconRenderer(enableCaching: false);

      MediaQueryData? captured;
      await tester.runAsync(
        () => renderer.render(
          Builder(
            builder: (ctx) {
              captured = MediaQuery.of(ctx);
              return const SizedBox.expand();
            },
          ),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(40, 40),
            pixelRatio: 2.0,
          ),
        ),
      );

      expect(captured, isNotNull);
      expect(captured!.size, const Size(40, 40));
      expect(captured!.devicePixelRatio, 2.0);
      expect(captured!.padding, EdgeInsets.zero);
      expect(captured!.viewPadding, EdgeInsets.zero);
      expect(captured!.viewInsets, EdgeInsets.zero);
      expect(captured!.systemGestureInsets, EdgeInsets.zero);
      expect(captured!.displayFeatures, isEmpty);
      expect(captured!.textScaler, const TextScaler.linear(1.5));
    });

    testWidgets('captures theme from the source context', (tester) async {
      Future<MarkerIcon?> renderForTheme(Color seedColor) async {
        final marker = Container(key: UniqueKey());
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Theme(
              data: ThemeData(primaryColor: seedColor),
              child: marker,
            ),
          ),
        );

        final context = tester.element(find.byWidget(marker));
        final renderer = MarkerIconRenderer(enableCaching: false);

        return tester.runAsync(
          () => renderer.render(
            Builder(
              builder: (ctx) => Container(
                width: 48,
                height: 48,
                color: Theme.of(ctx).primaryColor,
              ),
            ),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(48, 48),
              pixelRatio: 1.0,
            ),
          ),
        );
      }

      final purpleIcon = await renderForTheme(Colors.purple);
      final tealIcon = await renderForTheme(Colors.teal);

      expect(purpleIcon, isNotNull);
      expect(tealIcon, isNotNull);
      expect(purpleIcon!.bytes, isNot(equals(tealIcon!.bytes)));
    });

    for (final standalone in [false, true]) {
      final family = standalone ? 'material_ui' : 'SDK';
      testWidgets('renders $family Material ink and text from a mixed host', (
        tester,
      ) async {
        const sdkStyle = TextStyle(color: Color(0xFF904030), fontSize: 23);
        const standaloneStyle = TextStyle(
          color: Color(0xFF304090),
          fontSize: 31,
        );
        const source = SizedBox();
        await tester.pumpWidget(
          Theme(
            data: ThemeData(textTheme: const TextTheme(bodyMedium: sdkStyle)),
            child: modern.Theme(
              data: modern.ThemeData(
                textTheme: const modern.TextTheme(bodyMedium: standaloneStyle),
              ),
              child: source,
            ),
          ),
        );
        final sourceContext = tester.element(find.byWidget(source));
        final renderer = standalone
            ? MarkerIconRenderer(useMaterialUi: true)
            : null;
        late TextStyle captured;
        final pixel = await tester.runAsync(() async {
          final icon = await _MaterialInkProbe(
            standalone: standalone,
            onStyle: (style) => captured = style,
          ).toMarkerIcon(context: sourceContext, renderer: renderer);
          return _centerPixel(icon.bytes);
        });
        final expected = standalone ? standaloneStyle : sdkStyle;
        expect(captured.fontSize, expected.fontSize);
        expect(pixel, expected.color);
      });

      testWidgets('renders $family Material ink and text without context', (
        tester,
      ) async {
        const source = SizedBox();
        await tester.pumpWidget(
          const Directionality(textDirection: TextDirection.ltr, child: source),
        );
        final context = tester.element(find.byWidget(source));
        final expected = standalone
            ? modern.Theme.of(context).textTheme.bodyMedium!
            : Theme.of(context).textTheme.bodyMedium!;
        late TextStyle captured;
        final renderer = standalone
            ? MarkerIconRenderer(useMaterialUi: true)
            : null;
        final pixel = await tester.runAsync(() async {
          final icon = await _MaterialInkProbe(
            standalone: standalone,
            onStyle: (style) => captured = style,
          ).toMarkerIcon(renderer: renderer);
          return _centerPixel(icon.bytes);
        });
        expect(captured, expected);
        expect(pixel, expected.color);
      });
    }

    testWidgets(
      'a marker can supply its own material_ui surface and text style',
      (tester) async {
        const style = TextStyle(color: Color(0xFF118844), fontSize: 18);
        late TextStyle captured;
        final pixel = await tester.runAsync(() async {
          final icon = await modern.Material(
            type: modern.MaterialType.transparency,
            textStyle: style,
            child: _MaterialInkProbe(
              standalone: true,
              onStyle: (value) => captured = value,
            ),
          ).toMarkerIcon();
          return _centerPixel(icon.bytes);
        });
        expect(captured, style);
        expect(pixel, style.color);
      },
    );

    testWidgets('captures directionality from the source context', (
      tester,
    ) async {
      Future<MarkerIcon?> renderForDirection(TextDirection direction) async {
        final marker = Container(key: UniqueKey());
        await tester.pumpWidget(
          Directionality(textDirection: direction, child: marker),
        );

        final context = tester.element(find.byWidget(marker));
        final renderer = MarkerIconRenderer(enableCaching: false);

        return tester.runAsync(
          () => renderer.render(
            ColoredBox(
              color: Colors.white,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(width: 20, height: 20, color: Colors.red),
              ),
            ),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(60, 40),
              pixelRatio: 1.0,
            ),
          ),
        );
      }

      final ltrIcon = await renderForDirection(TextDirection.ltr);
      final rtlIcon = await renderForDirection(TextDirection.rtl);

      expect(ltrIcon, isNotNull);
      expect(rtlIcon, isNotNull);
      expect(ltrIcon!.bytes, isNot(equals(rtlIcon!.bytes)));
    });

    testWidgets('does not reload source localization delegates', (
      tester,
    ) async {
      final delegate = _CountingLocalizationsDelegate();
      final marker = Container(key: UniqueKey());
      await tester.pumpWidget(
        Localizations(
          locale: const Locale('ar'),
          delegates: <LocalizationsDelegate<dynamic>>[
            DefaultWidgetsLocalizations.delegate,
            delegate,
          ],
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: marker,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(delegate.loadCount, 1);

      final context = tester.element(find.byWidget(marker));
      final renderer = MarkerIconRenderer(enableCaching: false);
      final icon = await tester.runAsync(
        () => renderer.render(
          Builder(
            // The detached tree deliberately contains no Localizations scope
            // (installing one reports the locale engine-wide); direction is
            // captured separately and localized values are passed in.
            builder: (context) => ColoredBox(
              color:
                  Localizations.maybeLocaleOf(context) == null &&
                      Directionality.of(context) == TextDirection.rtl
                  ? Colors.red
                  : Colors.blue,
            ),
          ),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(40, 40),
            pixelRatio: 1,
          ),
        ),
      );

      expect(icon, isNotNull);
      expect(delegate.loadCount, 1);
      final pixel = await tester.runAsync(() => _centerPixel(icon!.bytes));
      expect(pixel?.toARGB32(), Colors.red.toARGB32());
    });

    testWidgets('captures DefaultAssetBundle from the source context', (
      tester,
    ) async {
      Future<MarkerIcon?> renderForBundle({
        required AssetBundle sourceBundle,
        required AssetBundle expectedBundle,
      }) async {
        final marker = Container(key: UniqueKey());
        await tester.pumpWidget(
          DefaultAssetBundle(
            bundle: sourceBundle,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: marker,
            ),
          ),
        );

        final context = tester.element(find.byWidget(marker));
        final renderer = MarkerIconRenderer(enableCaching: false);

        return tester.runAsync(
          () => renderer.render(
            Builder(
              builder: (ctx) => ColoredBox(
                color: identical(DefaultAssetBundle.of(ctx), expectedBundle)
                    ? Colors.red
                    : Colors.blue,
              ),
            ),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(40, 40),
              pixelRatio: 1.0,
            ),
          ),
        );
      }

      final bundleA = _TestAssetBundle('a');
      final bundleB = _TestAssetBundle('b');
      final matchIcon = await renderForBundle(
        sourceBundle: bundleA,
        expectedBundle: bundleA,
      );
      final mismatchIcon = await renderForBundle(
        sourceBundle: bundleA,
        expectedBundle: bundleB,
      );

      expect(matchIcon, isNotNull);
      expect(mismatchIcon, isNotNull);
      expect(matchIcon!.bytes, isNot(equals(mismatchIcon!.bytes)));
    });
  });

  group('Options equality', () {
    test('MarkerRenderOptions implements value equality', () {
      final provider = MemoryImage(_onePixelPng());
      Future<void> prepare() async {}
      final options1 = MarkerRenderOptions(
        logicalSize: const Size(40, 40),
        pixelRatio: 2.0,
        cacheKey: 'k',
        prepare: prepare,
        imageDependencies: [MarkerImageDependency(provider)],
      );
      final options2 = MarkerRenderOptions(
        logicalSize: const Size(40, 40),
        pixelRatio: 2.0,
        cacheKey: 'k',
        prepare: prepare,
        imageDependencies: [MarkerImageDependency(provider)],
      );

      expect(options1, options2);
      expect(options1.hashCode, options2.hashCode);
    });

    test('MarkerRenderOptions differs on any field', () {
      final base = MarkerRenderOptions(logicalSize: const Size(40, 40));

      expect(base, MarkerRenderOptions(logicalSize: const Size(40, 40)));
      expect(base, isNot(MarkerRenderOptions(logicalSize: const Size(41, 40))));
      expect(
        base,
        isNot(
          MarkerRenderOptions(logicalSize: const Size(40, 40), pixelRatio: 2.0),
        ),
      );
      expect(
        base,
        isNot(
          MarkerRenderOptions(logicalSize: const Size(40, 40), cacheKey: 'x'),
        ),
      );
      expect(
        base,
        isNot(
          MarkerRenderOptions(
            logicalSize: const Size(40, 40),
            prepare: () async {},
          ),
        ),
      );
      expect(
        base,
        isNot(
          MarkerRenderOptions(
            logicalSize: const Size(40, 40),
            imageDependencies: [
              MarkerImageDependency(MemoryImage(_onePixelPng())),
            ],
          ),
        ),
      );
    });

    test('MarkerRenderOptions copies and protects image dependencies', () {
      final provider = MemoryImage(_onePixelPng());
      final source = <MarkerImageDependency>[MarkerImageDependency(provider)];
      final options = MarkerRenderOptions(imageDependencies: source);

      source.clear();

      expect(options.imageDependencies, hasLength(1));
      expect(() => options.imageDependencies.clear(), throwsUnsupportedError);
    });

    test('MapBitmapOptions implements value equality', () {
      const a = MapBitmapOptions(width: 48, height: 32, imagePixelRatio: 2.0);
      const b = MapBitmapOptions(width: 48, height: 32, imagePixelRatio: 2.0);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(const MapBitmapOptions(width: 48, height: 32)));
      expect(
        const MapBitmapOptions.pixelPerfect(),
        isNot(const MapBitmapOptions()),
      );
    });
  });

  group('Shared renderer', () {
    test('MarkerIconRenderer.shared is a stable instance', () {
      expect(
        identical(MarkerIconRenderer.shared, MarkerIconRenderer.shared),
        isTrue,
      );
      expect(MarkerIconRenderer.shared.enableCaching, isTrue);
    });
  });

  group('MarkerCacheKey', () {
    test('equal inputs produce equal keys and hashes', () {
      const key1 = MarkerCacheKey(
        'user-123',
        brightness: Brightness.light,
        locale: Locale('en', 'US'),
        extra: (selected: true, badge: 3),
      );
      const key2 = MarkerCacheKey(
        'user-123',
        brightness: Brightness.light,
        locale: Locale('en', 'US'),
        extra: (selected: true, badge: 3),
      );

      expect(key1, key2);
      expect(key1.hashCode, key2.hashCode);
    });

    test('any differing field produces a different key', () {
      const base = MarkerCacheKey('id', brightness: Brightness.light);

      expect(
        base,
        isNot(const MarkerCacheKey('other', brightness: Brightness.light)),
      );
      expect(base, isNot(const MarkerCacheKey('id')));
      expect(
        base,
        isNot(const MarkerCacheKey('id', brightness: Brightness.dark)),
      );
      expect(
        base,
        isNot(
          const MarkerCacheKey(
            'id',
            brightness: Brightness.light,
            locale: Locale('ar'),
          ),
        ),
      );
      expect(
        base,
        isNot(
          const MarkerCacheKey(
            'id',
            brightness: Brightness.light,
            extra: 'selected',
          ),
        ),
      );
    });

    test('extra values are compared structurally, not by string form', () {
      // Value equality must keep distinct visual states distinct even when
      // their human-readable representations are similar.
      const key1 = MarkerCacheKey('id', extra: (status: 'busy'));
      const key2 = MarkerCacheKey('id', extra: (status: 'free'));

      expect(key1, isNot(key2));
      expect(key1, const MarkerCacheKey('id', extra: (status: 'busy')));
    });

    test('cluster keys never collide with plain keys of the same value', () {
      const cluster = MarkerCacheKey.cluster(count: 5);
      const plain = MarkerCacheKey(5);

      expect(cluster, isNot(plain));
      expect(cluster, const MarkerCacheKey.cluster(count: 5));
      expect(cluster, isNot(const MarkerCacheKey.cluster(count: 6)));
    });

    test('describes itself in toString', () {
      expect(
        const MarkerCacheKey('id', brightness: Brightness.dark).toString(),
        'MarkerCacheKey(id, brightness: Brightness.dark, locale: null, '
        'extra: null)',
      );
      expect(
        const MarkerCacheKey.cluster(count: 12).toString(),
        'MarkerCacheKey.cluster(12, brightness: null, locale: null, '
        'extra: null)',
      );
    });
  });

  group('Image dependencies', () {
    testWidgets('image-load gate serializes decoded image jobs', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        enableCaching: false,
        maxConcurrentRenders: 1,
      );
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(() async {
        final firstGate = Completer<ui.Image>();
        final secondGate = Completer<ui.Image>();
        final firstProvider = _GatedImageProvider(firstGate);
        final secondProvider = _GatedImageProvider(secondGate);

        Future<MarkerIcon> start(_GatedImageProvider provider) {
          return renderer.render(
            Image(image: provider),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1,
              imageDependencies: <MarkerImageDependency>[
                MarkerImageDependency(provider),
              ],
            ),
          );
        }

        final first = start(firstProvider);
        final second = start(secondProvider);
        await firstProvider.firstResolved;

        expect(firstProvider.resolveCount, 1);
        expect(secondProvider.resolveCount, 0);

        firstGate.complete(await _solidImage(const Color(0xFFFF0000)));
        await secondProvider.firstResolved;
        expect(secondProvider.resolveCount, 1);

        secondGate.complete(await _solidImage(const Color(0xFF00FF00)));
        await Future.wait<MarkerIcon>(<Future<MarkerIcon>>[first, second]);
      });
    });

    testWidgets('a stalled image does not block image-free renders', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(
        enableCaching: false,
        maxConcurrentRenders: 1,
        maxConcurrentImageLoads: 1,
      );
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(() async {
        final gate = Completer<ui.Image>();
        final provider = _GatedImageProvider(gate);
        final stalled = renderer.render(
          Image(image: provider),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            imageDependencies: <MarkerImageDependency>[
              MarkerImageDependency(provider),
            ],
          ),
        );
        await provider.firstResolved;

        final imageFree = await renderer
            .render(
              const ColoredBox(color: Colors.blue),
              context: context,
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1,
              ),
            )
            .timeout(const Duration(seconds: 1));
        expect(imageFree.bytes, isNotEmpty);

        gate.complete(await _solidImage(const Color(0xFFFF0000)));
        await stalled;
      });
    });

    testWidgets('matches image configuration in a localized detached tree', (
      tester,
    ) async {
      final bundle = _TestAssetBundle('marker-images');
      late BuildContext sourceContext;
      await tester.pumpWidget(
        Localizations(
          locale: const Locale('ar'),
          delegates: const [DefaultWidgetsLocalizations.delegate],
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: DefaultAssetBundle(
              bundle: bundle,
              child: MediaQuery(
                data: const MediaQueryData(devicePixelRatio: 4),
                child: Builder(
                  builder: (context) {
                    sourceContext = context;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(Localizations.maybeLocaleOf(sourceContext), const Locale('ar'));

      await tester.runAsync(() async {
        final source = await _solidImage(const Color(0xFFFF0000));
        try {
          final provider = _ConfigurationKeyedImageProvider(source);
          final renderer = MarkerIconRenderer(enableCaching: false);
          final icon = await renderer.render(
            Image(image: provider, width: 16, height: 16, fit: BoxFit.fill),
            context: sourceContext,
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 2,
              imageDependencies: [
                MarkerImageDependency(
                  provider,
                  configurationSize: const Size(16, 16),
                ),
              ],
            ),
          );

          expect(await _centerPixel(icon.bytes), const Color(0xFFFF0000));
          expect(
            provider.resolvedConfigurations.length,
            greaterThanOrEqualTo(2),
          );
          expect(
            provider.resolvedConfigurations,
            everyElement(
              equals(
                ImageConfiguration(
                  bundle: bundle,
                  devicePixelRatio: 2,
                  textDirection: TextDirection.rtl,
                  size: const Size(16, 16),
                  platform: defaultTargetPlatform,
                ),
              ),
            ),
          );
          expect(provider.loadCount, 1);
        } finally {
          source.dispose();
        }
      });
    });

    testWidgets('matches image configuration without a source context', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final source = await _solidImage(const Color(0xFF00FF00));
        try {
          final provider = _ConfigurationKeyedImageProvider(source);
          final renderer = MarkerIconRenderer(enableCaching: false);
          final icon = await renderer.render(
            Image(image: provider, width: 16, height: 16, fit: BoxFit.fill),
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1.5,
              imageDependencies: [
                MarkerImageDependency(
                  provider,
                  configurationSize: const Size(16, 16),
                ),
              ],
            ),
          );

          expect(await _centerPixel(icon.bytes), const Color(0xFF00FF00));
          expect(
            provider.resolvedConfigurations.length,
            greaterThanOrEqualTo(2),
          );
          expect(
            provider.resolvedConfigurations,
            everyElement(
              equals(
                ImageConfiguration(
                  bundle: rootBundle,
                  devicePixelRatio: 1.5,
                  textDirection: TextDirection.ltr,
                  size: const Size(16, 16),
                  platform: defaultTargetPlatform,
                ),
              ),
            ),
          );
          expect(provider.loadCount, 1);
        } finally {
          source.dispose();
        }
      });
    });

    testWidgets('resolves size-sensitive providers with the declared size', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));
      late List<Size?> resolvedSizes;

      final icon = await tester.runAsync(() async {
        final gate = Completer<ui.Image>();
        final provider = _SizeKeyedImageProvider(
          expectedSize: const Size(16, 16),
          gate: gate,
        );
        final Future<MarkerIcon> render = renderer.render(
          DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(image: provider, fit: BoxFit.fill),
            ),
          ),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            imageDependencies: [
              MarkerImageDependency(
                provider,
                configurationSize: const Size(16, 16),
              ),
            ],
          ),
        );

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(provider.resolvedSizes, const <Size?>[Size(16, 16)]);
        gate.complete(await _solidImage(const Color(0xFFFF0000)));
        final MarkerIcon icon = await render;
        resolvedSizes = List<Size?>.of(provider.resolvedSizes);
        return icon;
      });

      expect(resolvedSizes, isNotEmpty);
      expect(resolvedSizes, everyElement(equals(const Size(16, 16))));
      final pixel = await tester.runAsync(() => _centerPixel(icon!.bytes));
      expect(pixel, const Color(0xFFFF0000));
    });

    testWidgets('waits for declared image dependencies before capture', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      final icon = await tester.runAsync(() async {
        // Created inside runAsync: the completer's future must live in the
        // real async zone, or its completion stalls in the fake-async queue.
        final gate = Completer<ui.Image>();
        final provider = _GatedImageProvider(gate);

        final Future<MarkerIcon> render = renderer.render(
          Image(image: provider, fit: BoxFit.fill),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1.0,
            imageDependencies: [MarkerImageDependency(provider)],
          ),
        );

        var completed = false;
        unawaited(render.whenComplete(() => completed = true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          completed,
          isFalse,
          reason: 'render must wait for the gated image decode',
        );

        gate.complete(await _solidImage(const Color(0xFFFF0000)));
        return render;
      });

      final pixel = await tester.runAsync(() => _centerPixel(icon!.bytes));
      expect(pixel, const Color(0xFFFF0000));
    });

    testWidgets('renders image-backed decorations deterministically', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      final icon = await tester.runAsync(() async {
        final ui.Image source = await _solidImage(const Color(0xFF00FF00));
        final ByteData png = (await source.toByteData(
          format: ui.ImageByteFormat.png,
        ))!;
        source.dispose();
        final provider = MemoryImage(Uint8List.sublistView(png));

        return renderer.render(
          DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(image: provider, fit: BoxFit.fill),
            ),
          ),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1.0,
            imageDependencies: [
              MarkerImageDependency(
                provider,
                configurationSize: const Size(16, 16),
              ),
            ],
          ),
        );
      });

      final pixel = await tester.runAsync(() => _centerPixel(icon!.bytes));
      expect(pixel, const Color(0xFF00FF00));
    });

    testWidgets('throws MarkerImageLoadException when a dependency fails', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(() async {
        await expectLater(
          renderer.render(
            const SizedBox(),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1.0,
              imageDependencies: [
                const MarkerImageDependency(_FailingImageProvider()),
              ],
            ),
          ),
          throwsA(
            isA<MarkerImageLoadException>()
                .having(
                  (e) => e.provider,
                  'provider',
                  isA<_FailingImageProvider>(),
                )
                .having(
                  (e) => e.toString(),
                  'toString',
                  allOf(
                    contains('_FailingImageProvider'),
                    contains('decode failed'),
                  ),
                ),
          ),
        );
      });
    });

    testWidgets('surfaces one failed dependency while another is stalled', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(() async {
        final stalled = _GatedImageProvider(Completer<ui.Image>());
        await expectLater(
          renderer
              .render(
                const SizedBox.shrink(),
                context: context,
                options: MarkerRenderOptions(
                  logicalSize: const Size(16, 16),
                  pixelRatio: 1,
                  imageDependencies: [
                    const MarkerImageDependency(_FailingImageProvider()),
                    MarkerImageDependency(stalled),
                  ],
                ),
              )
              .timeout(const Duration(milliseconds: 500)),
          throwsA(isA<MarkerImageLoadException>()),
        );
      });
    });

    testWidgets('rejects invalid dependency configuration sizes', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      await expectLater(
        renderer.render(
          const SizedBox.shrink(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            imageDependencies: [
              const MarkerImageDependency(
                _FailingImageProvider(),
                configurationSize: Size(double.nan, 16),
              ),
            ],
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    testWidgets('validates dependency metadata before a cache hit', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));
      await tester.runAsync(
        () => renderer.render(
          const ColoredBox(color: Colors.green),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            cacheKey: 'validated-cache-hit',
          ),
        ),
      );

      await expectLater(
        renderer.render(
          const ColoredBox(color: Colors.green),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            cacheKey: 'validated-cache-hit',
            imageDependencies: const <MarkerImageDependency>[
              MarkerImageDependency(
                _FailingImageProvider(),
                configurationSize: Size(double.nan, 16),
              ),
            ],
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('Render preparation', () {
    testWidgets('runs once on a cache miss and not on a cache hit', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer();
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(() async {
        final gate = Completer<void>();
        var calls = 0;
        final options = MarkerRenderOptions(
          logicalSize: const Size(16, 16),
          pixelRatio: 1,
          cacheKey: 'prepared',
          prepare: () async {
            calls++;
            await gate.future;
          },
        );

        final Future<MarkerIcon> first = renderer.render(
          const ColoredBox(color: Color(0xFF00FF00)),
          context: context,
          options: options,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(calls, 1);

        gate.complete();
        final MarkerIcon firstIcon = await first;
        final MarkerIcon cachedIcon = await renderer.render(
          const ColoredBox(color: Color(0xFF00FF00)),
          context: context,
          options: options,
        );

        expect(calls, 1);
        expect(identical(firstIcon, cachedIcon), isTrue);
      });
    });

    for (final invalidation in <String, void Function(MarkerIconRenderer)>{
      'clearCache': (renderer) => renderer.clearCache(),
      'removeFromCache': (renderer) =>
          renderer.removeFromCache('prepared-invalidation'),
    }.entries) {
      testWidgets(
        'synchronous preparation invalidation with ${invalidation.key}',
        (tester) async {
          final renderer = MarkerIconRenderer();
          var preparationCalls = 0;
          final icon = await tester.runAsync(
            () => renderer.render(
              const ColoredBox(color: Colors.blue),
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1,
                cacheKey: 'prepared-invalidation',
                prepare: () {
                  preparationCalls++;
                  invalidation.value(renderer);
                  return Future<void>.value();
                },
              ),
            ),
          );

          expect(preparationCalls, 1);
          expect(icon!.bytes, isNotEmpty);
          expect(renderer.isCached('prepared-invalidation'), isFalse);
          expect(renderer.cacheSize, 0);
          expect(renderer.cacheSizeInBytes, 0);
        },
      );
    }

    testWidgets('propagates preparation errors', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      await tester.runAsync(() async {
        await expectLater(
          renderer.render(
            const SizedBox.shrink(),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1,
              prepare: () async => throw StateError('preparation failed'),
            ),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'preparation failed',
            ),
          ),
        );
      });
    });

    testWidgets('captures inherited state before awaiting preparation', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: const ColorScheme.light(primary: Color(0xFFFF0000)),
          ),
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));
      late Completer<void> gate;
      late Future<MarkerIcon> pending;

      await tester.runAsync(() async {
        gate = Completer<void>();
        pending = renderer.render(
          const _ThemeColorBox(),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            prepare: () => gate.future,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });

      await tester.pumpWidget(const SizedBox.shrink());

      final icon = await tester.runAsync(() async {
        gate.complete();
        return pending;
      });
      final pixel = await tester.runAsync(() => _centerPixel(icon!.bytes));
      expect(pixel, const Color(0xFFFF0000));
    });
  });

  group('Render lifecycle', () {
    testWidgets('runs State.dispose after rendering a stateful widget', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      var initCount = 0;
      var disposeCount = 0;

      final icon = await tester.runAsync(
        () => renderer.render(
          _LifecycleProbe(
            onInit: () => initCount++,
            onDispose: () => disposeCount++,
          ),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(20, 20),
            pixelRatio: 1.0,
          ),
        ),
      );

      expect(icon, isNotNull);
      expect(initCount, 1);
      expect(disposeCount, 1);
    });

    testWidgets('disposed stateful widgets stop their periodic timers', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final renderer = MarkerIconRenderer(enableCaching: false);
      final context = tester.element(find.byType(Scaffold));

      var ticks = 0;
      Timer? timer;

      try {
        await tester.runAsync(() async {
          final icon = await renderer.render(
            _LifecycleProbe(
              onInit: () {
                timer = Timer.periodic(
                  const Duration(milliseconds: 5),
                  (_) => ticks++,
                );
              },
              onDispose: () => timer?.cancel(),
            ),
            context: context,
            options: MarkerRenderOptions(
              logicalSize: const Size(20, 20),
              pixelRatio: 1.0,
            ),
          );
          expect(icon.bytes, isNotEmpty);

          final ticksAfterRender = ticks;
          await Future<void>.delayed(const Duration(milliseconds: 60));
          expect(
            ticks,
            ticksAfterRender,
            reason:
                'State.dispose must cancel the timer before render() returns',
          );
        });
      } finally {
        timer?.cancel();
      }
    });
  });

  group('Widget rendering integration', () {
    testWidgets('renders simple widget to MarkerIcon', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));
      final renderer = MarkerIconRenderer();

      final icon = await tester.runAsync(
        () => renderer.render(
          Container(width: 50, height: 50, color: Colors.red),
          context: context,
          options: MarkerRenderOptions(
            logicalSize: const Size(50, 50),
            pixelRatio: 1.0,
          ),
        ),
      );

      expect(icon, isA<MarkerIcon>());
      expect(icon!.bytes, isNotEmpty);
      expect(icon.logicalSize, const Size(50, 50));
      expect(icon.pixelRatio, 1.0);
    });

    testWidgets('toBitmapDescriptor extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final descriptor = await tester.runAsync(
        () => Container(width: 40, height: 40, color: Colors.blue)
            .toBitmapDescriptor(
              context: context,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(40, 40),
              ),
            ),
      );

      expect(descriptor, isA<BytesMapBitmap>());
    });

    testWidgets('toMapBitmap extension accepts bitmap options', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final bitmap = await tester.runAsync(
        () => Container(width: 40, height: 40, color: Colors.green).toMapBitmap(
          context: context,
          renderOptions: MarkerRenderOptions(logicalSize: const Size(40, 40)),
          bitmapOptions: const MapBitmapOptions(imagePixelRatio: 2.5),
        ),
      );

      expect(bitmap, isA<BytesMapBitmap>());
      expect(bitmap!.imagePixelRatio, 2.5);
    });

    testWidgets('toGroundOverlayBitmap extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final bitmap = await tester.runAsync(
        () => Container(width: 40, height: 40, color: Colors.orange)
            .toGroundOverlayBitmap(
              context: context,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(40, 40),
              ),
            ),
      );

      expect(bitmap, isA<BytesMapBitmap>());
      expect(bitmap!.bitmapScaling, MapBitmapScaling.none);
    });

    testWidgets('toMarkerIcon extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final icon = await tester.runAsync(
        () =>
            Container(width: 40, height: 40, color: Colors.yellow).toMarkerIcon(
              context: context,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(40, 40),
              ),
            ),
      );

      expect(icon, isA<MarkerIcon>());
      expect(icon!.bytes, isNotEmpty);
      expect(icon.logicalSize, const Size(40, 40));
    });

    testWidgets('toBitmapGlyph extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final glyph = await tester.runAsync(
        () => Container(width: 24, height: 24, color: Colors.purple)
            .toBitmapGlyph(
              context: context,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(24, 24),
              ),
            ),
      );

      expect(glyph, isA<BitmapGlyph>());
      expect(glyph!.bitmap, isA<BytesMapBitmap>());
    });

    testWidgets('toPinConfig extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final pinConfig = await tester.runAsync(
        () => Container(width: 24, height: 24, color: Colors.black).toPinConfig(
          context: context,
          backgroundColor: Colors.blue,
          borderColor: Colors.white,
          renderOptions: MarkerRenderOptions(logicalSize: const Size(24, 24)),
        ),
      );

      expect(pinConfig, isA<PinConfig>());
      expect(pinConfig!.glyph, isA<BitmapGlyph>());
    });

    testWidgets('toMarker extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final marker = await tester.runAsync(
        () => Container(width: 32, height: 32, color: Colors.teal).toMarker(
          context: context,
          base: const Marker(
            markerId: MarkerId('widget-marker'),
            position: LatLng(1, 2),
            zIndexInt: 3,
          ),
          renderOptions: MarkerRenderOptions(logicalSize: const Size(32, 32)),
        ),
      );

      expect(marker, isA<Marker>());
      expect(marker!.markerId, const MarkerId('widget-marker'));
      expect(marker.position, const LatLng(1, 2));
      expect(marker.zIndexInt, 3);
    });

    testWidgets('toAdvancedMarker extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final marker = await tester.runAsync(
        () => Container(width: 32, height: 32, color: Colors.indigo)
            .toAdvancedMarker(
              context: context,
              base: AdvancedMarker(
                markerId: const MarkerId('widget-advanced'),
                position: const LatLng(3, 4),
                collisionBehavior:
                    MarkerCollisionBehavior.optionalAndHidesLowerPriority,
              ),
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(32, 32),
              ),
            ),
      );

      expect(marker, isA<AdvancedMarker>());
      expect(marker!.markerId, const MarkerId('widget-advanced'));
      expect(
        marker.collisionBehavior,
        MarkerCollisionBehavior.optionalAndHidesLowerPriority,
      );
    });

    testWidgets('toAdvancedPinMarker extension works', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );

      final context = tester.element(find.byType(Scaffold));

      final marker = await tester.runAsync(
        () => Container(width: 24, height: 24, color: Colors.red)
            .toAdvancedPinMarker(
              context: context,
              base: AdvancedMarker(
                markerId: const MarkerId('ext-pin'),
                position: const LatLng(7, 8),
              ),
              backgroundColor: Colors.white,
              borderColor: Colors.red,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(24, 24),
              ),
            ),
      );

      expect(marker, isA<AdvancedMarker>());
      expect(marker!.markerId, const MarkerId('ext-pin'));
      expect(marker.icon, isA<PinConfig>());
    });
  });

  group('Contextless widget extensions', () {
    testWidgets('toBitmapDescriptor works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final descriptor = await tester.runAsync(
        () => Container(width: 30, height: 30, color: Colors.red)
            .toBitmapDescriptor(
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(30, 30),
                pixelRatio: 1.0,
              ),
            ),
      );

      expect(descriptor, isA<BytesMapBitmap>());
    });

    testWidgets('toPinConfig works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final pinConfig = await tester.runAsync(
        () => Container(width: 24, height: 24, color: Colors.blue).toPinConfig(
          backgroundColor: Colors.black,
          renderOptions: MarkerRenderOptions(
            logicalSize: const Size(24, 24),
            pixelRatio: 1.0,
          ),
        ),
      );

      expect(pinConfig, isA<PinConfig>());
      expect(pinConfig!.glyph, isA<BitmapGlyph>());
    });

    testWidgets('toMapBitmap works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final bitmap = await tester.runAsync(
        () =>
            Container(width: 30, height: 30, color: Colors.orange).toMapBitmap(
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(30, 30),
                pixelRatio: 1.0,
              ),
              bitmapOptions: const MapBitmapOptions(width: 22),
            ),
      );

      expect(bitmap, isA<BytesMapBitmap>());
      expect(bitmap!.width, 22);
    });

    testWidgets('toGroundOverlayBitmap works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final bitmap = await tester.runAsync(
        () => Container(width: 32, height: 20, color: Colors.cyan)
            .toGroundOverlayBitmap(
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(32, 20),
                pixelRatio: 1.0,
              ),
            ),
      );

      expect(bitmap, isA<BytesMapBitmap>());
      expect(bitmap!.bitmapScaling, MapBitmapScaling.none);
    });

    testWidgets('toBitmapGlyph works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final glyph = await tester.runAsync(
        () =>
            Container(width: 20, height: 20, color: Colors.pink).toBitmapGlyph(
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(20, 20),
                pixelRatio: 1.0,
              ),
              bitmapOptions: const MapBitmapOptions(imagePixelRatio: 2.0),
            ),
      );

      expect(glyph, isA<BitmapGlyph>());
      expect((glyph!.bitmap as BytesMapBitmap).imagePixelRatio, 2.0);
    });

    testWidgets('toMarkerIcon works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final icon = await tester.runAsync(
        () =>
            Container(width: 30, height: 30, color: Colors.green).toMarkerIcon(
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(30, 30),
                pixelRatio: 1.0,
              ),
            ),
      );

      expect(icon, isA<MarkerIcon>());
      expect(icon!.logicalSize, const Size(30, 30));
      expect(icon.pixelRatio, 1.0);
    });

    testWidgets('toMarker works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final marker = await tester.runAsync(
        () => Container(width: 28, height: 28, color: Colors.brown).toMarker(
          base: const Marker(
            markerId: MarkerId('top-level-marker'),
            position: LatLng(5, 6),
            zIndexInt: 4,
          ),
          renderOptions: MarkerRenderOptions(
            logicalSize: const Size(28, 28),
            pixelRatio: 1.0,
          ),
        ),
      );

      expect(marker, isA<Marker>());
      expect(marker!.markerId, const MarkerId('top-level-marker'));
      expect(marker.position, const LatLng(5, 6));
      expect(marker.zIndexInt, 4);
    });

    testWidgets('toAdvancedMarker works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final marker = await tester.runAsync(
        () => Container(width: 28, height: 28, color: Colors.deepOrange)
            .toAdvancedMarker(
              base: AdvancedMarker(
                markerId: const MarkerId('top-level-advanced'),
                position: const LatLng(8, 9),
              ),
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(28, 28),
                pixelRatio: 1.0,
              ),
            ),
      );

      expect(marker, isA<AdvancedMarker>());
      expect(marker!.markerId, const MarkerId('top-level-advanced'));
    });

    testWidgets('toAdvancedPinMarker works without context', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final marker = await tester.runAsync(
        () => Container(width: 24, height: 24, color: Colors.teal)
            .toAdvancedPinMarker(
              base: AdvancedMarker(
                markerId: const MarkerId('top-level-pin'),
                position: const LatLng(10, 11),
              ),
              backgroundColor: Colors.black,
              borderColor: Colors.teal,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(24, 24),
                pixelRatio: 1.0,
              ),
            ),
      );

      expect(marker, isA<AdvancedMarker>());
      expect(marker!.markerId, const MarkerId('top-level-pin'));
      expect(marker.icon, isA<PinConfig>());
    });
  });

  group('fail-fast validation on widget extensions', () {
    testWidgets('toMapBitmap rejects invalid bitmap options before rendering', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());

      var prepareRan = false;
      Object? error;
      final renderer = MarkerIconRenderer();

      unawaited(
        const SizedBox()
            .toMapBitmap(
              renderer: renderer,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(8, 8),
                pixelRatio: 1,
                cacheKey: 'fail-fast-bitmap',
                prepare: () async => prepareRan = true,
              ),
              bitmapOptions: const MapBitmapOptions(
                bitmapScaling: MapBitmapScaling.none,
                width: 24,
              ),
            )
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      await tester.pump();

      expect(prepareRan, isFalse);
      expect(error, isA<StateError>());
      expect(renderer.cacheSize, 0);
      expect(renderer.isCached('fail-fast-bitmap'), isFalse);
    });

    testWidgets('widget toMarker rejects an AdvancedMarker base '
        'before rendering', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      var prepareRan = false;
      Object? error;
      final renderer = MarkerIconRenderer();

      unawaited(
        const SizedBox()
            .toMarker(
              base: AdvancedMarker(
                markerId: const MarkerId('fail-fast-advanced'),
                position: const LatLng(1, 2),
              ),
              renderer: renderer,
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(8, 8),
                pixelRatio: 1,
                cacheKey: 'fail-fast-advanced',
                prepare: () async => prepareRan = true,
              ),
            )
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      await tester.pump();

      expect(prepareRan, isFalse);
      expect(error, isA<ArgumentError>());
      expect(renderer.isCached('fail-fast-advanced'), isFalse);
    });

    testWidgets('toPinConfig rejects invalid bitmap options before rendering', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());

      var prepareRan = false;
      Object? error;

      unawaited(
        const SizedBox()
            .toPinConfig(
              renderer: MarkerIconRenderer(),
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(8, 8),
                pixelRatio: 1,
                prepare: () async => prepareRan = true,
              ),
              bitmapOptions: const MapBitmapOptions(
                bitmapScaling: MapBitmapScaling.none,
                imagePixelRatio: 2,
              ),
            )
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      await tester.pump();

      expect(prepareRan, isFalse);
      expect(error, isA<StateError>());
    });

    testWidgets('toAdvancedMarker rejects invalid bitmap options '
        'before rendering', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      var prepareRan = false;
      Object? error;

      unawaited(
        const SizedBox()
            .toAdvancedMarker(
              base: AdvancedMarker(
                markerId: const MarkerId('fail-fast-options'),
                position: const LatLng(1, 2),
              ),
              renderer: MarkerIconRenderer(),
              renderOptions: MarkerRenderOptions(
                logicalSize: const Size(8, 8),
                pixelRatio: 1,
                prepare: () async => prepareRan = true,
              ),
              bitmapOptions: const MapBitmapOptions(width: double.nan),
            )
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      await tester.pump();

      expect(prepareRan, isFalse);
      expect(error, isA<StateError>());
    });
  });

  group('MarkerRenderException', () {
    testWidgets('a widget that throws in build fails the render '
        'and still unmounts', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await tester.runAsync(() async {
        var disposed = false;
        final Future<MarkerIcon> render = renderer.render(
          Column(
            children: [
              _LifecycleProbe(onDispose: () => disposed = true),
              const _ThrowingBuildWidget(),
            ],
          ),
          options: MarkerRenderOptions(
            logicalSize: const Size(16, 16),
            pixelRatio: 1,
            cacheKey: 'boom-build',
          ),
        );

        await expectLater(
          render,
          throwsA(
            isA<MarkerRenderException>()
                .having((e) => e.phase, 'phase', MarkerRenderPhase.build)
                .having((e) => e.cause, 'cause', isA<StateError>()),
          ),
        );
        expect(disposed, isTrue);
        expect(renderer.isCached('boom-build'), isFalse);

        final MarkerIcon ok = await renderer.render(
          const ColoredBox(color: Colors.red),
          options: MarkerRenderOptions(
            logicalSize: const Size(8, 8),
            pixelRatio: 1,
          ),
        );
        expect(ok.bytes, isNotEmpty);
      });
    });

    testWidgets('a render object that throws in performLayout fails '
        'the render', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await tester.runAsync(() async {
        await expectLater(
          renderer.render(
            const _ThrowingLayoutWidget(),
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1,
            ),
          ),
          throwsA(
            isA<MarkerRenderException>().having(
              (e) => e.phase,
              'phase',
              MarkerRenderPhase.layout,
            ),
          ),
        );
      });
    });

    testWidgets('a painter that throws in paint fails the render', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await tester.runAsync(() async {
        await expectLater(
          renderer.render(
            const CustomPaint(painter: _ThrowingPainter()),
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1,
            ),
          ),
          throwsA(
            isA<MarkerRenderException>().having(
              (e) => e.phase,
              'phase',
              MarkerRenderPhase.paint,
            ),
          ),
        );
      });
    });

    testWidgets('restores FlutterError.onError after failed and successful '
        'renders', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();
      final FlutterExceptionHandler? before = FlutterError.onError;

      await tester.runAsync(() async {
        await expectLater(
          renderer.render(
            const _ThrowingBuildWidget(),
            options: MarkerRenderOptions(
              logicalSize: const Size(8, 8),
              pixelRatio: 1,
            ),
          ),
          throwsA(isA<MarkerRenderException>()),
        );
        expect(identical(FlutterError.onError, before), isTrue);

        await renderer.render(
          const ColoredBox(color: Colors.green),
          options: MarkerRenderOptions(
            logicalSize: const Size(8, 8),
            pixelRatio: 1,
          ),
        );
        expect(identical(FlutterError.onError, before), isTrue);
      });
    });

    testWidgets('a throwing State.dispose does not fail a successful render', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await tester.runAsync(() async {
        final reported = <FlutterErrorDetails>[];
        final FlutterExceptionHandler? previous = FlutterError.onError;
        FlutterError.onError = reported.add;
        try {
          final MarkerIcon icon = await renderer.render(
            const _ThrowingDisposeProbe(),
            options: MarkerRenderOptions(
              logicalSize: const Size(8, 8),
              pixelRatio: 1,
            ),
          );
          expect(icon.bytes, isNotEmpty);
        } finally {
          FlutterError.onError = previous;
        }
        expect(
          reported.map((d) => d.exception.toString()),
          anyElement(contains('dispose exploded')),
        );
      });
    });

    testWidgets('a throwing State.dispose does not mask the primary '
        'build error', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await tester.runAsync(() async {
        final FlutterExceptionHandler? previous = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {};
        try {
          await expectLater(
            renderer.render(
              const Column(
                children: [_ThrowingDisposeProbe(), _ThrowingBuildWidget()],
              ),
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1,
              ),
            ),
            throwsA(
              isA<MarkerRenderException>().having(
                (e) => e.phase,
                'phase',
                MarkerRenderPhase.build,
              ),
            ),
          );
        } finally {
          FlutterError.onError = previous;
        }
      });
    });
  });

  group('detached tree localization', () {
    testWidgets('does not install the captured locale as an app '
        'Localizations scope', (tester) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        Localizations(
          locale: const Locale('ar'),
          delegates: const [DefaultWidgetsLocalizations.delegate],
          child: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(Localizations.maybeLocaleOf(capturedContext), const Locale('ar'));

      final renderer = MarkerIconRenderer(enableCaching: false);
      Locale? seenInsideMarker = const Locale('xx');

      await tester.runAsync(() async {
        await renderer.render(
          _LocaleRecorder(onLocale: (locale) => seenInsideMarker = locale),
          context: capturedContext,
          options: MarkerRenderOptions(
            logicalSize: const Size(8, 8),
            pixelRatio: 1,
          ),
        );
      });

      expect(seenInsideMarker, isNull);
    });
  });

  group('glyph and pin descriptor identity', () {
    MarkerIcon buildIcon() => MarkerIcon(
      bytes: _onePixelPng(),
      logicalSize: const Size(1, 1),
      pixelRatio: 1.0,
    );

    test('toBitmapGlyph returns the identical glyph for equal options', () {
      final icon = buildIcon();

      final BitmapGlyph first = icon.toBitmapGlyph();
      final BitmapGlyph second = icon.toBitmapGlyph();
      expect(identical(first, second), isTrue);

      final BitmapGlyph sized = icon.toBitmapGlyph(
        options: const MapBitmapOptions(width: 24),
      );
      expect(identical(first, sized), isFalse);
      expect(
        identical(
          sized,
          icon.toBitmapGlyph(options: const MapBitmapOptions(width: 24)),
        ),
        isTrue,
      );
    });

    test('toPinConfig returns the identical pin for equal arguments', () {
      final icon = buildIcon();

      final PinConfig first = icon.toPinConfig(
        backgroundColor: const Color(0xFF112233),
        borderColor: const Color(0xFF445566),
      );
      final PinConfig second = icon.toPinConfig(
        backgroundColor: const Color(0xFF112233),
        borderColor: const Color(0xFF445566),
      );
      expect(identical(first, second), isTrue);

      final PinConfig recolored = icon.toPinConfig(
        backgroundColor: const Color(0xFF000000),
        borderColor: const Color(0xFF445566),
      );
      expect(identical(first, recolored), isFalse);
    });

    test('advanced pin markers rebuilt from one icon stay equal', () {
      final icon = buildIcon();
      final base = AdvancedMarker(
        markerId: const MarkerId('stable-pin'),
        position: const LatLng(3, 4),
      );

      final AdvancedMarker first = icon.toAdvancedPinMarker(
        base: base,
        backgroundColor: const Color(0xFF112233),
      );
      final AdvancedMarker second = icon.toAdvancedPinMarker(
        base: base,
        backgroundColor: const Color(0xFF112233),
      );

      expect(first == second, isTrue);
    });
  });

  group('imageLoadTimeout', () {
    test('rejects a non-positive timeout', () {
      expect(
        () => MarkerIconRenderer(imageLoadTimeout: Duration.zero),
        throwsArgumentError,
      );
      expect(
        () => MarkerIconRenderer(imageLoadTimeout: const Duration(seconds: -1)),
        throwsArgumentError,
      );
      expect(
        MarkerIconRenderer(imageLoadTimeout: null).imageLoadTimeout,
        isNull,
      );
    });

    testWidgets('fails a render whose image never decodes within the '
        'timeout and releases the image permit', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());

      final renderer = MarkerIconRenderer(
        enableCaching: false,
        maxConcurrentImageLoads: 1,
        imageLoadTimeout: const Duration(milliseconds: 200),
      );

      await tester.runAsync(() async {
        final gate = Completer<ui.Image>();
        final stalled = _GatedImageProvider(gate);

        await expectLater(
          renderer
              .render(
                Image(image: stalled),
                options: MarkerRenderOptions(
                  logicalSize: const Size(16, 16),
                  pixelRatio: 1,
                  imageDependencies: <MarkerImageDependency>[
                    MarkerImageDependency(stalled),
                  ],
                ),
              )
              .timeout(const Duration(seconds: 5)),
          throwsA(
            isA<MarkerImageLoadException>().having(
              (e) => e.cause,
              'cause',
              isA<TimeoutException>(),
            ),
          ),
        );

        final healthy = MemoryImage(_onePixelPng());
        final MarkerIcon icon = await renderer
            .render(
              Image(image: healthy),
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1,
                imageDependencies: <MarkerImageDependency>[
                  MarkerImageDependency(healthy),
                ],
              ),
            )
            .timeout(const Duration(seconds: 5));
        expect(icon.bytes, isNotEmpty);
      });
    });
  });

  group('cache API contracts', () {
    Future<MarkerIcon> renderKeyed(
      WidgetTester tester,
      MarkerIconRenderer renderer,
      Object key, {
      double side = 16,
    }) async {
      final icon = await tester.runAsync(
        () => renderer.render(
          const ColoredBox(color: Colors.orange),
          options: MarkerRenderOptions(
            logicalSize: Size(side, side),
            pixelRatio: 1,
            cacheKey: key,
          ),
        ),
      );
      return icon!;
    }

    testWidgets('removeFromCache removes every size and DPR variant', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await renderKeyed(tester, renderer, 'multi', side: 16);
      await renderKeyed(tester, renderer, 'multi', side: 24);
      expect(renderer.cacheSize, 2);

      renderer.removeFromCache('multi');

      expect(renderer.cacheSize, 0);
      expect(renderer.isCached('multi'), isFalse);
      expect(renderer.peekCache('multi'), isNull);
    });

    testWidgets('peekCache returns the most recently used variant without '
        'bumping LRU order', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer(maxCacheEntries: 2);

      await renderKeyed(tester, renderer, 'k1');
      await renderKeyed(tester, renderer, 'k2');

      final MarkerIcon? peeked = renderer.peekCache('k1');
      expect(peeked, isNotNull);

      await renderKeyed(tester, renderer, 'k3');

      expect(renderer.isCached('k1'), isFalse);
      expect(renderer.isCached('k2'), isTrue);
      expect(renderer.isCached('k3'), isTrue);
    });

    testWidgets('peekCache returns the most recently used variant of a key', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      await renderKeyed(tester, renderer, 'k', side: 16);
      final MarkerIcon larger = await renderKeyed(
        tester,
        renderer,
        'k',
        side: 24,
      );
      expect(identical(renderer.peekCache('k'), larger), isTrue);

      final MarkerIcon smallerAgain = await renderKeyed(
        tester,
        renderer,
        'k',
        side: 16,
      );
      expect(identical(renderer.peekCache('k'), smallerAgain), isTrue);
    });

    testWidgets('a cache hit bumps the entry in LRU order', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer(maxCacheEntries: 2);

      await renderKeyed(tester, renderer, 'k1');
      await renderKeyed(tester, renderer, 'k2');
      await renderKeyed(tester, renderer, 'k1');
      await renderKeyed(tester, renderer, 'k3');

      expect(renderer.isCached('k1'), isTrue);
      expect(renderer.isCached('k2'), isFalse);
      expect(renderer.isCached('k3'), isTrue);
    });

    testWidgets('cache hits hand out icons whose descriptors are identical', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();

      final MarkerIcon first = await renderKeyed(tester, renderer, 'stable');
      final MarkerIcon second = await renderKeyed(tester, renderer, 'stable');

      expect(identical(first, second), isTrue);
      expect(identical(first.toMapBitmap(), second.toMapBitmap()), isTrue);
    });

    testWidgets('concurrent same-key renders run prepare only once', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer();
      var prepareCount = 0;

      final results = await tester.runAsync(
        () => Future.wait<MarkerIcon>([
          renderer.render(
            const SizedBox(),
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              pixelRatio: 1,
              cacheKey: 'prepare-once',
              prepare: () async => prepareCount++,
            ),
          ),
          renderer.render(
            const SizedBox(),
            options: MarkerRenderOptions(
              logicalSize: const Size(24, 24),
              pixelRatio: 1,
              cacheKey: 'prepare-once',
              prepare: () async => prepareCount++,
            ),
          ),
        ]),
      );

      expect(identical(results![0], results[1]), isTrue);
      expect(prepareCount, 1);
    });

    testWidgets('a failed image dependency releases the image permit for '
        'the next job', (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final renderer = MarkerIconRenderer(
        enableCaching: false,
        maxConcurrentImageLoads: 1,
      );

      await tester.runAsync(() async {
        await expectLater(
          renderer.render(
            const Image(image: _FailingImageProvider()),
            options: MarkerRenderOptions(
              logicalSize: const Size(16, 16),
              pixelRatio: 1,
              imageDependencies: <MarkerImageDependency>[
                const MarkerImageDependency(_FailingImageProvider()),
              ],
            ),
          ),
          throwsA(isA<MarkerImageLoadException>()),
        );

        final healthy = MemoryImage(_onePixelPng());
        final MarkerIcon icon = await renderer
            .render(
              Image(image: healthy),
              options: MarkerRenderOptions(
                logicalSize: const Size(16, 16),
                pixelRatio: 1,
                imageDependencies: <MarkerImageDependency>[
                  MarkerImageDependency(healthy),
                ],
              ),
            )
            .timeout(const Duration(seconds: 5));
        expect(icon.bytes, isNotEmpty);
      });
    });
  });
}
