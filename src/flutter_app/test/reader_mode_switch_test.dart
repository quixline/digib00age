// Keeping your place: switching between scroll and page mode, opening an issue
// part-way through and jumping with the slider must all show the page asked
// for, and report no other (BUG-063).
import 'dart:ui' as ui;

import 'package:digib00age/widgets/comic_page_view.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const count = 30;

/// Page shapes, and the screen they are read on.
class Book {
  const Book(this.name, this.screen, this.sizeOf);
  final String name;
  final Size screen;
  final Size Function(int page) sizeOf;
}

final books = [
  Book('portrait pages', const Size(600, 1000), (_) => const Size(60, 90)),
  Book('with double-page spreads', const Size(600, 1000),
      (p) => p % 4 == 2 ? const Size(60, 40) : const Size(60, 90)),
  Book('pages taller than the screen', const Size(1000, 600), (_) => const Size(60, 90)),
];

final pictures = <Size, ui.Image>{};
final pngs = <Size, Uint8List>{};

class _Streamed extends ImageProvider<_Streamed> {
  const _Streamed(this.page, this.size);
  final int page;
  final Size size;

  @override
  Future<_Streamed> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Streamed key, ImageDecoderCallback decode) =>
      // Arrives a little later, as a download would.
      OneFrameImageStreamCompleter(Future.delayed(
          const Duration(milliseconds: 100),
          () => ImageInfo(image: pictures[size]!.clone())));

  @override
  bool operator ==(Object other) => other is _Streamed && other.page == page;

  @override
  int get hashCode => page;
}

class _Downloaded extends LocalCbzService {
  _Downloaded(Book book)
      : pages = [for (var i = 0; i < count; i++) Uint8List.fromList(pngs[book.sizeOf(i)]!)];
  final List<Uint8List> pages;

  @override
  Uint8List readPage(String filePath, int index) => pages[index];
}

/// Holds the current page and mode the way the reader screens do.
class Reader {
  Reader(this.tester, this.book, {required this.streamed, this.manga = false});
  final WidgetTester tester;
  final Book book;
  final bool streamed;
  final bool manga;

  late final service = _Downloaded(book);
  final key = GlobalKey();
  late void Function(void Function()) _setState;
  ReadingMode mode = ReadingMode.scroll;
  int current = 0;
  final reports = <int>[];

  Future<void> open({required ReadingMode mode, int at = 0}) async {
    this.mode = mode;
    current = at;
    tester.view.physicalSize = book.screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          _setState = setState;
          void changed(int page) {
            reports.add(page);
            setState(() => current = page);
          }

          return streamed
              ? ComicPageView(
                  key: key,
                  pageUrls: [for (var i = 0; i < count; i++) '$i'],
                  mode: this.mode,
                  reversePages: manga,
                  initialPage: current,
                  onPageChanged: changed,
                  pageSource: (url) =>
                      _Streamed(int.parse(url), book.sizeOf(int.parse(url))),
                )
              : LocalComicPageView(
                  key: key,
                  filePath: '/x.cbz',
                  localCbz: service,
                  pageCount: count,
                  mode: this.mode,
                  reversePages: manga,
                  initialPage: current,
                  onPageChanged: changed,
                );
        }),
      ),
    ));
    await settle();
  }

  /// Runs animations and lets real decoding and fake downloads finish. Only
  /// the downloaded viewer decodes for real, which needs real time to pass.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      if (!streamed) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
      }
      await tester.pump(const Duration(milliseconds: 160));
    }
  }

  Future<void> switchTo(ReadingMode next) async {
    _setState(() => mode = next);
    await settle();
  }

  Future<void> jump(int page) async {
    _setState(() => current = page);
    (key.currentState as dynamic).jumpToPage(page);
    await settle();
  }

  Future<void> scrollBy(double pixels) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, -pixels),
        warnIfMissed: false);
    await settle();
  }

  int _pageOf(Image image) {
    final provider = (image.image as ResizeImage).imageProvider;
    return switch (provider) {
      _Streamed(:final page) => page,
      MemoryImage(:final bytes) =>
        service.pages.indexWhere((p) => identical(p, bytes)),
      _ => -1,
    };
  }

  Map<int, Rect> get visible => {
        for (final e in find.byType(Image).evaluate())
          _pageOf(e.widget as Image): (e.renderObject! as RenderBox)
                  .localToGlobal(Offset.zero) &
              (e.renderObject! as RenderBox).size,
      };

  /// The page covering the middle of the screen.
  int get onScreen {
    final middle = book.screen.center(Offset.zero);
    for (final MapEntry(:key, :value) in visible.entries) {
      if (value.contains(middle)) return key;
    }
    return -1;
  }

  /// [page] starts at the top of the screen, or is on screen at the end of the
  /// list where it cannot be scrolled that far.
  void expectShowing(int page) {
    if (mode == ReadingMode.page) {
      expect(onScreen, page);
      return;
    }
    final rect = visible[page];
    expect(rect, isNotNull, reason: 'page $page is not on screen: ${visible.keys}');
    final last = visible[manga ? 0 : count - 1];
    final atEnd = last != null && last.bottom <= book.screen.height + 1;
    if (!atEnd) expect(rect!.top, closeTo(0, 1.5), reason: 'page $page top');
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final size in [const Size(60, 90), const Size(60, 40)]) {
      final image = await createTestImage(
          width: size.width.toInt(), height: size.height.toInt());
      pictures[size] = image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      pngs[size] = data!.buffer.asUint8List();
    }
  });

  for (final streamed in [true, false]) {
    for (final book in books) {
      group('${streamed ? 'streamed' : 'downloaded'}, ${book.name}:', () {
        Reader reader(WidgetTester tester) => Reader(tester, book, streamed: streamed);

        for (final page in [0, 6, 21, count - 1]) {
          testWidgets('page to scroll keeps page ${page + 1}', (tester) async {
            final r = reader(tester);
            await r.open(mode: ReadingMode.page, at: page);

            await r.switchTo(ReadingMode.scroll);

            r.expectShowing(page);
            expect(r.current, page);
            expect(r.reports.toSet().difference({page}), isEmpty);
          });
        }

        testWidgets('scroll to page keeps the page being read', (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.scroll);
          for (var i = 0; i < 5; i++) {
            await r.scrollBy(book.screen.height * 0.8);
          }
          final reading = r.current;
          expect(reading, greaterThan(0));
          expect(r.onScreen, reading, reason: 'counter matches the screen');

          await r.switchTo(ReadingMode.page);

          r.expectShowing(reading);
          expect(r.current, reading);
        });

        testWidgets('after switching, turning goes to the neighbouring page',
            (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.scroll, at: 12);

          await r.switchTo(ReadingMode.page);
          (r.key.currentState as dynamic).nextPage();
          await r.settle();

          r.expectShowing(13);
          expect(r.current, 13);
        });

        testWidgets('switching back and forth stays put', (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.page, at: 17);

          for (var i = 0; i < 3; i++) {
            await r.switchTo(ReadingMode.scroll);
            r.expectShowing(17);
            await r.switchTo(ReadingMode.page);
            r.expectShowing(17);
          }

          expect(r.current, 17);
        });

        testWidgets('opening in scroll mode part-way through shows that page',
            (tester) async {
          final r = reader(tester);

          await r.open(mode: ReadingMode.scroll, at: 19);

          r.expectShowing(19);
          expect(r.reports.toSet().difference({19}), isEmpty);
        });

        testWidgets('a small scroll does not change the page', (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.scroll, at: 13);

          await r.scrollBy(30);

          expect(r.current, 13);
        });

        testWidgets('the slider jumps to the page asked for, both ways',
            (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.scroll, at: 4);

          for (final page in [23, 8, 0, 15]) {
            await r.jump(page);
            r.expectShowing(page);
            expect(r.current, page);
            // Move off the top of the page before the next jump.
            await r.scrollBy(40);
          }
        });

        testWidgets('page mode picks up where scroll mode got to, each time',
            (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.page, at: 4);
          await r.switchTo(ReadingMode.scroll);
          for (var i = 0; i < 4; i++) {
            await r.scrollBy(book.screen.height * 0.8);
          }
          final reading = r.current;
          expect(reading, greaterThan(4));

          await r.switchTo(ReadingMode.page);

          r.expectShowing(reading);
          expect(r.current, reading);
        });

        testWidgets('earlier pages can still be scrolled back to', (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.scroll, at: 5);

          // More than enough to run into the top, even past tall pages.
          for (var i = 0; i < 25; i++) {
            await r.scrollBy(-book.screen.height * 0.8);
          }

          expect(r.current, 0);
          expect(r.visible[0]!.top, closeTo(0, 1.5));
        });

        testWidgets('reaching the end reports the last page', (tester) async {
          final r = reader(tester);
          await r.open(mode: ReadingMode.scroll, at: count - 4);

          for (var i = 0; i < 15 && r.current < count - 1; i++) {
            await r.scrollBy(book.screen.height * 0.8);
          }

          expect(r.current, count - 1);
        });
      });
    }
  }

  // Short pages never reach the middle of the screen at either end of the list.
  final shortEnds = Book('short first and last pages', const Size(600, 1000),
      (p) => p == 0 || p == count - 1 ? const Size(60, 40) : const Size(60, 90));

  for (final streamed in [true, false]) {
    final viewer = streamed ? 'streamed' : 'downloaded';

    testWidgets('$viewer: a short last page still counts as reached', (tester) async {
      final r = Reader(tester, shortEnds, streamed: streamed);
      await r.open(mode: ReadingMode.scroll, at: count - 4);

      for (var i = 0; i < 8; i++) {
        await r.scrollBy(800);
      }

      expect(r.current, count - 1);
    });

    testWidgets('$viewer: a short first page still counts as reached', (tester) async {
      final r = Reader(tester, shortEnds, streamed: streamed);
      await r.open(mode: ReadingMode.scroll, at: 3);

      for (var i = 0; i < 8; i++) {
        await r.scrollBy(-800);
      }

      expect(r.current, 0);
    });
  }

  testWidgets('manga order: switching to scroll keeps the page', (tester) async {
    final r = Reader(tester, books.first, streamed: true, manga: true);
    await r.open(mode: ReadingMode.page, at: 9);

    await r.switchTo(ReadingMode.scroll);

    r.expectShowing(9);
    expect(r.current, 9);
  });
}
