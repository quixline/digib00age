// A picture with too many pixels is refused before it is decoded, for a card's
// cover and for a page, from the device or the server (v2.17 Item 2).
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/pixel_budget.dart';
import 'package:digib00age/services/unpacked_page_image.dart';
import 'package:digib00age/widgets/comic_page_view.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/png_builder.dart';

/// A comic on the device whose every page is [page].
class _OnePage extends LocalCbzService {
  _OnePage(this.page);
  final Uint8List page;

  @override
  Future<Uint8List> readPageAsync(String filePath, int index) async => page;
}

/// What loading [image] gives: its size, or the error.
Future<Object> _load(ImageProvider image) {
  final done = Completer<Object>();
  final stream = image.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    done.complete(Size(info.image.width.toDouble(), info.image.height.toDouble()));
    info.dispose();
    stream.removeListener(listener);
  }, onError: (error, _) {
    done.complete(error);
    stream.removeListener(listener);
  });
  stream.addListener(listener);
  return done.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 20,000 pixels square: 400 million, packed into a few kilobytes.
  final huge = pngOfSize(20000, 20000, rows: 1);
  late Uint8List small;

  setUpAll(() async {
    final image = await createTestImage(width: 600, height: 900);
    small = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
  });

  setUp(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  group('the limit', () {
    test('is a hundred million pixels', () {
      expect(maxPicturePixels, 100 * 1000 * 1000);
      checkPixels(10000, 10000);
      expect(() => checkPixels(10000, 10001), throwsA(isA<PictureTooLarge>()));
    });

    test("doesn't overflow on the largest a header can say", () {
      expect(() => checkPixels(0x7FFFFFFF, 0x7FFFFFFF),
          throwsA(isA<PictureTooLarge>()));
    });
  });

  group("a card's cover", () {
    test('is refused before it is decoded', () async {
      final watch = Stopwatch()..start();

      await expectLater(coverThumbnail(huge), throwsA(isA<PictureTooLarge>()));
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('is made as before from an ordinary page', () async {
      final png = await coverThumbnail(small);
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();

      expect((frame.image.width, frame.image.height), (360, 540));
      frame.image.dispose();
      codec.dispose();
    });

    test('of a small page is not made bigger', () async {
      final image = await createTestImage(width: 100, height: 150);
      final page = (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
      final codec = await ui.instantiateImageCodec(await coverThumbnail(page));
      final frame = await codec.getNextFrame();

      expect(frame.image.width, 100);
      frame.image.dispose();
      codec.dispose();
    });
  });

  group('a page on the device', () {
    testWidgets('is refused before it is decoded', (tester) async {
      final result = await tester.runAsync(
          () => _load(UnpackedPageImage(_OnePage(huge), '/x.cbz', 0)));

      expect(result, isA<PictureTooLarge>());
    });

    testWidgets('is shown as before', (tester) async {
      final result = await tester.runAsync(
          () => _load(UnpackedPageImage(_OnePage(small), '/x.cbz', 0)));

      expect(result, const Size(600, 900));
    });

    testWidgets('is refused when shrunk for the screen too', (tester) async {
      final result = await tester.runAsync(() => _load(ResizeImage(
          UnpackedPageImage(_OnePage(huge), '/x.cbz', 0),
          width: 1280)));

      expect(result, isA<PictureTooLarge>());
    });
  });

  group('a page from the server', () {
    test('has the limit', () async {
      // Its cache makes a folder.
      await useTempDocumentsDir();

      expect(serverPage('http://server/page/1'), isA<PixelBudgetImage>());
    });

    testWidgets('is refused before it is decoded', (tester) async {
      final result =
          await tester.runAsync(() => _load(PixelBudgetImage(MemoryImage(huge))));

      expect(result, isA<PictureTooLarge>());
    });

    testWidgets('is shown as before, and shrunk as asked', (tester) async {
      final result = await tester.runAsync(() => _load(
          ResizeImage(PixelBudgetImage(MemoryImage(small)), width: 300)));

      expect(result, const Size(300, 450));
    });

    test('is kept apart from the same picture without the limit', () async {
      final bytes = MemoryImage(small);
      final key = await PixelBudgetImage(bytes).obtainKey(ImageConfiguration.empty);

      expect(key, isNot(await bytes.obtainKey(ImageConfiguration.empty)));
      expect(key,
          await PixelBudgetImage(bytes).obtainKey(ImageConfiguration.empty));
      expect(PixelBudgetImage(bytes), PixelBudgetImage(bytes));
    });
  });
}
