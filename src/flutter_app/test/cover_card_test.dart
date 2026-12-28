// The desktop reader's card on the app's cards: in a grid the cover and then
// the words under it, with no frame; in a list a framed row with a side bar.
import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/series.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/card_face.dart';
import 'package:digib00age/widgets/cover_card.dart';
import 'package:digib00age/widgets/folder_tile.dart';
import 'package:digib00age/widgets/local_file_card.dart';
import 'package:digib00age/widgets/page_backdrop.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CoverCardData data({
  String title = 'Arcadia',
  String? year = '2016',
  String? count = '211 pages',
  String state = 'unread',
  int percent = 0,
  bool favourite = false,
  bool flagged = false,
  int? rating,
  List<String> genres = const ['Fiction', 'Horror'],
  bool strip = false,
  VoidCallback? onTap,
}) => CoverCardData(
  title: title,
  year: year,
  count: count,
  coverUrl: null,
  state: state,
  progressPercent: percent,
  favourite: favourite,
  flagged: flagged,
  rating: rating,
  genres: genres,
  strip: strip,
  onTap: onTap ?? () {},
);

Future<void> pump(
  WidgetTester tester,
  Widget child, {
  ThemeData? theme,
  double width = 180,
  double? height,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? buildDarkTheme(),
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) => SizedBox(
              width: width,
              height: height ?? CoverCard.heightFor(context, width),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The cover of a grid card: the box the marks and the bar sit in.
Rect coverRect(WidgetTester tester) =>
    tester.getRect(find.byKey(const Key('grid-cover')));

/// How much of a list row's side bar is filled, 0 to 1, from its bottom end.
double stripeFill(WidgetTester tester) {
  final track = tester.getRect(find.byKey(const Key('row-stripe')));
  final filled = find.byKey(const Key('row-stripe-fill'));
  if (filled.evaluate().isEmpty) return 0;
  final fill = tester.getRect(filled);
  expect(fill.bottom, track.bottom, reason: 'fills from the bottom');
  expect(fill.width, track.width);
  return fill.height / track.height;
}

void expectFlushBar(WidgetTester tester, Rect cover, double full) {
  final track = tester.getRect(find.byKey(const Key('progress-track')));
  final fill = tester.getRect(find.byKey(const Key('progress-fill')));
  expect(
    [track.left, track.right, track.bottom],
    [cover.left, cover.right, cover.bottom],
  );
  expect(track.height, AppMarks.barHeight);
  expect(fill.width, closeTo(track.width * full, 0.01));
}

/// The cover is the card's top and sides, rounded and lifted off the page.
void expectPlainCard(WidgetTester tester) {
  final card = tester.getRect(find.byType(GridFace));
  final cover = coverRect(tester);
  expect(
    [cover.left, cover.right, cover.top],
    [card.left, card.right, card.top],
  );
  final box = tester.widget<CoverBox>(find.byType(CoverBox));
  expect(box.key, const Key('grid-cover'));
  final boxes = find.descendant(
    of: find.byType(GridFace),
    matching: find.byType(DecoratedBox),
  );
  for (var i = 0; i < boxes.evaluate().length; i++) {
    // Badges on the cover have edges of their own; a card's face is as wide
    // as the card.
    if (tester.getRect(boxes.at(i)).width < card.width) continue;
    final decoration = tester.widget<DecoratedBox>(boxes.at(i)).decoration;
    if (decoration is! BoxDecoration) continue;
    expect(decoration.gradient, isNull, reason: 'no filled card face');
    expect(decoration.border, isNull, reason: 'no frame');
  }
}

BoxDecoration rowFrame(WidgetTester tester) =>
    tester
            .widget<DecoratedBox>(
              find
                  .descendant(
                    of: find.byType(RowFace),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            )
            .decoration
        as BoxDecoration;

double opacityOfRow(WidgetTester tester) => tester
    .widget<Opacity>(
      find.descendant(of: find.byType(RowFace), matching: find.byType(Opacity)),
    )
    .opacity;

const file = LocalFile(
  location: 'content://x/Moons.cbz',
  title: 'Moons',
  fileName: 'Moons.cbz',
  shortLocation: 'Download',
  fullLocation: 'Download',
  status: LocalStatus.deviceOnly,
  readState: 'reading',
  pageCount: 10,
  currentPage: 5,
);

void main() {
  group('a grid card', () {
    testWidgets('is the cover and the words under it, with no frame', (
      tester,
    ) async {
      await pump(tester, CoverCard(data: data()));

      expectPlainCard(tester);
      final title = tester.getRect(find.text('Arcadia'));
      expect(title.top, greaterThan(coverRect(tester).bottom));
      expect(title.left, coverRect(tester).left);
    });

    testWidgets('looks the same in the light theme', (tester) async {
      await pump(tester, CoverCard(data: data()), theme: buildLightTheme());

      expectPlainCard(tester);
      expect(
        tester.widget<Text>(find.text('Arcadia')).style!.color,
        AppColors.light.textPrimary,
      );
    });

    testWidgets('can be tapped', (tester) async {
      var taps = 0;
      await pump(tester, CoverCard(data: data(onTap: () => taps++)));

      await tester.tap(find.text('Arcadia'));

      expect(taps, 1);
    });
  });

  group('a library card', () {
    testWidgets('shows the title, "year · genre" and the count', (
      tester,
    ) async {
      await pump(tester, CoverCard(data: data()));

      for (final words in ['Arcadia', '2016 · Fiction', '211 pages']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      expect(find.textContaining('Horror'), findsNothing);
    });

    testWidgets('without a genre or rating leaves them out', (tester) async {
      await pump(tester, CoverCard(data: data(genres: const [], rating: 0)));

      expect(find.text('2016'), findsOneWidget);
      expect(find.textContaining('★'), findsNothing);
    });

    testWidgets('on a Home strip says only the count and year', (tester) async {
      await pump(tester, CoverCard(data: data(strip: true, rating: 4)));

      expect(find.text('211 pages · 2016'), findsOneWidget);
      expect(find.textContaining('Fiction'), findsNothing);
      expect(find.textContaining('★'), findsNothing);
    });

    testWidgets('shows a star for each point of the rating', (tester) async {
      await pump(tester, CoverCard(data: data(rating: 4)));

      expect(find.text('★★★★'), findsOneWidget);
    });

    testWidgets('unread has no bar', (tester) async {
      await pump(tester, CoverCard(data: data()));

      expect(find.byKey(const Key('progress-track')), findsNothing);
    });

    testWidgets('part-read has a flush bar as full as the place reached', (
      tester,
    ) async {
      await pump(tester, CoverCard(data: data(state: 'progress', percent: 25)));

      expectFlushBar(tester, coverRect(tester), 0.25);
      expect(find.bySemanticsLabel('25% Read'), findsOneWidget);
      expect(find.text('25% Read'), findsNothing);
    });

    testWidgets('read has a full bar', (tester) async {
      await pump(tester, CoverCard(data: data(state: 'read')));

      expectFlushBar(tester, coverRect(tester), 1);
      expect(find.bySemanticsLabel('Read'), findsOneWidget);
    });

    testWidgets('marks a favourite with a star at the top right', (
      tester,
    ) async {
      await pump(tester, CoverCard(data: data(favourite: true)));

      expect(find.bySemanticsLabel('Favourite'), findsOneWidget);
      final cover = coverRect(tester);
      final star = tester.getRect(find.byKey(const Key('favourite-mark')));
      expect(
        [cover.right - star.right, star.top - cover.top, star.width],
        [6, 6, AppMarks.size],
      );
      expect(find.byKey(const Key('flag-mark')), findsNothing);
    });

    testWidgets('marks a comic flagged for review at the bottom right', (
      tester,
    ) async {
      await pump(tester, CoverCard(data: data(flagged: true)));

      expect(find.bySemanticsLabel('Flagged for review'), findsOneWidget);
      final cover = coverRect(tester);
      final flag = tester.getRect(find.byKey(const Key('flag-mark')));
      expect(
        [cover.right - flag.right, cover.bottom - flag.bottom, flag.width],
        [6, 9, AppMarks.size],
      );
    });

    for (final width in [150.0, 160.0, 188.0]) {
      testWidgets('fits long words and large text at $width wide', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await pump(
          tester,
          CoverCard(
            data: data(
              title: 'The Extraordinarily Long Adventures of Somebody #100',
              count: '1,000 pages',
              rating: 5,
              genres: const ['Science Fiction and Fantasy'],
            ),
          ),
          width: width,
        );

        expect(tester.takeException(), isNull);
      });
    }
  });

  group('a list row', () {
    Future<void> row(WidgetTester tester, CoverCardData card) => pump(
      tester,
      Column(children: [CoverListRow(data: card)]),
      width: 600,
      height: 400,
    );

    testWidgets(
      'is framed, with a cover as wide as the web\'s filling its height',
      (tester) async {
        await row(tester, data());

        expect(rowFrame(tester).border, isNotNull);
        expect(rowFrame(tester).borderRadius, BorderRadius.circular(10));
        expect(rowFrame(tester).color, AppColors.dark.surfaceCard);
        final card = tester.getRect(find.byType(RowFace));
        final cover = tester.getRect(find.byKey(const Key('list-cover')));
        expect(cover.width, RowFace.coverWidth);
        expect(RowFace.coverWidth, 115);
        // Inside the frame's line, and past the side bar.
        expect(cover.left, card.left + 1 + 3);
        expect([cover.top, cover.bottom], [card.top + 1, card.bottom - 1]);
      },
    );

    testWidgets('says the count and year on one line, and how far', (
      tester,
    ) async {
      await row(tester, data(state: 'progress', percent: 25, rating: 3));

      expect(find.text('211 pages · 2016'), findsOneWidget);
      expect(find.text('Fiction · Horror'), findsOneWidget);
      expect(find.text('25% Read'), findsOneWidget);
      expect(find.text('★★★'), findsOneWidget);
    });

    testWidgets('is dimmed once read, and not before', (tester) async {
      await row(tester, data(state: 'read'));
      expect(opacityOfRow(tester), 0.8);

      await row(tester, data(state: 'progress', percent: 25));
      expect(opacityOfRow(tester), 1);
    });

    testWidgets('has a bar down its left edge and none on its cover', (
      tester,
    ) async {
      await row(tester, data(state: 'progress', percent: 25));

      expect(find.byKey(const Key('progress-track')), findsNothing);
      final card = tester.getRect(find.byType(RowFace));
      final stripe = tester.getRect(find.byKey(const Key('row-stripe')));
      expect(
        [stripe.left, stripe.top, stripe.bottom],
        [card.left + 1, card.top + 1, card.bottom - 1],
      );
      expect(
        tester.getRect(find.byKey(const Key('list-cover'))).left,
        stripe.right,
      );
      expect(stripeFill(tester), closeTo(0.25, 0.001));
    });

    testWidgets('fills its side bar as far as the comic is read', (
      tester,
    ) async {
      await row(tester, data(state: 'progress', percent: 40));
      expect(stripeFill(tester), closeTo(0.4, 0.001));

      await row(tester, data(state: 'read'));
      expect(stripeFill(tester), 1);

      await row(tester, data());
      expect(stripeFill(tester), 0);
    });
  });

  group('device cards', () {
    testWidgets('a file is a plain card with a progress bar', (tester) async {
      await pump(tester, LocalFileCard(file: file, onTap: () {}), height: 360);

      expectPlainCard(tester);
      expectFlushBar(tester, coverRect(tester), 0.5);
      expect(find.bySemanticsLabel('50% Read'), findsOneWidget);
      expect(find.text('50% Read'), findsNothing);
      for (final words in ['Moons', 'Moons.cbz', 'Download']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
    });

    testWidgets('a file row has the same frame, cover and side bar', (
      tester,
    ) async {
      await pump(
        tester,
        Column(
          children: [LocalFileRow(file: file, onTap: () {})],
        ),
        width: 700,
        height: 400,
      );

      expect(rowFrame(tester).border, isNotNull);
      final card = tester.getRect(find.byType(RowFace));
      final cover = tester.getRect(find.byKey(const Key('list-cover')));
      expect(cover.width, RowFace.coverWidth);
      expect([cover.top, cover.bottom], [card.top + 1, card.bottom - 1]);
      expect(find.byKey(const Key('progress-track')), findsNothing);
      expect(stripeFill(tester), closeTo(0.5, 0.001));
    });

    testWidgets('a folder is a plain card', (tester) async {
      await pump(
        tester,
        FolderTile(
          tile: const FolderEntryTile(
            name: 'Scans',
            folder: 'content://x',
            path: '',
            folderCount: 0,
            fileCount: 2,
          ),
          onTap: () {},
        ),
        height: 360,
      );

      expectPlainCard(tester);
      expect(find.text('2 files'), findsOneWidget);
    });
  });

  group('behind a page', () {
    Future<int> glows(WidgetTester tester, ThemeData theme) async {
      await pump(tester, const PageBackdrop(), theme: theme, height: 300);
      return find
          .descendant(
            of: find.byType(PageBackdrop),
            matching: find.byType(DecoratedBox),
          )
          .evaluate()
          .length;
    }

    testWidgets('the dark theme is plain', (tester) async {
      expect(await glows(tester, buildDarkTheme()), 0);
    });

    testWidgets('the light theme keeps its glows', (tester) async {
      expect(await glows(tester, buildLightTheme()), 4);
    });
  });

  group('the words for a card', () {
    Series series(Map<String, dynamic> more) =>
        Series.fromJson({'series_anchor_id': 1, 'series': 'Arcadia', ...more});

    test('a single says how many pages', () {
      expect(
        libraryCount(series({'format_group': 'Singles', 'page_count': 211})),
        '211 pages',
      );
      expect(libraryCount(series({'format_group': 'Singles'})), isNull);
    });

    test('a series says how many issues', () {
      expect(libraryCount(series({'issue_count': 6})), '6 issues');
      expect(libraryCount(series({'issue_count': 1})), '1 issue');
    });

    test('one issue standing for itself gives its number', () {
      expect(
        libraryCount(
          series({'issue_count': 1, 'link_as_issue': true, 'number': '4'}),
        ),
        '#4',
      );
    });

    test('a title flagged for review says so', () {
      expect(series({'flagged_for_review': true}).flagged, isTrue);
      expect(series({}).flagged, isFalse);
    });

    test('a home strip card gives pages for a single, else the number', () {
      expect(
        stripCount({'format_group': 'Singles', 'page_count': 96}),
        '96 pages',
      );
      expect(stripCount({'format_group': 'Series', 'number': '7'}), '#7');
      expect(stripCount({'format_group': 'Series', 'number': ''}), isNull);
    });
  });
}
