// The library's card face on the app's cards: no border, the cover flush with
// the top and sides, and the details the web library shows.
import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/series.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/card_face.dart';
import 'package:digib00age/widgets/cover_card.dart';
import 'package:digib00age/widgets/folder_tile.dart';
import 'package:digib00age/widgets/local_file_card.dart';
import 'package:digib00age/widgets/page_backdrop.dart';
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
  VoidCallback? onTap,
}) =>
    CoverCardData(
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
      onTap: onTap ?? () {},
    );

Future<void> pump(WidgetTester tester, Widget child,
    {ThemeData? theme, double width = 180, double? height}) async {
  await tester.pumpWidget(MaterialApp(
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
  ));
  await tester.pump();
}

BoxDecoration face(WidgetTester tester) => tester
    .widget<DecoratedBox>(find
        .descendant(
            of: find.byType(CardFace), matching: find.byType(DecoratedBox))
        .first)
    .decoration as BoxDecoration;

Color ribbonLine(WidgetTester tester) {
  final box = tester.widget<Container>(find.byKey(const Key('genre-ribbon')));
  return ((box.decoration! as BoxDecoration).border! as Border).bottom.color;
}

/// The cover's box: the Stack the marks and the bar sit in.
Rect coverRect(WidgetTester tester) => tester.getRect(find.descendant(
    of: find.byType(CardFace), matching: find.byType(AspectRatio)));

Color? stripeColour(WidgetTester tester) =>
    tester.widget<Container>(find.byKey(const Key('row-stripe'))).color;

void expectFlushBar(WidgetTester tester, Rect cover, double full) {
  final track = tester.getRect(find.byKey(const Key('progress-track')));
  final fill = tester.getRect(find.byKey(const Key('progress-fill')));
  expect([track.left, track.right, track.bottom],
      [cover.left, cover.right, cover.bottom]);
  expect(track.height, AppMarks.barHeight);
  expect(fill.width, closeTo(track.width * full, 0.01));
}

void expectFlushCover(WidgetTester tester) {
  final card = tester.getRect(find.byType(CardFace));
  final cover = tester.getRect(find.descendant(
      of: find.byType(CardFace), matching: find.byType(AspectRatio)));
  expect(cover.left, card.left);
  expect(cover.right, card.right);
  expect(cover.top, card.top);
}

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
  group('the card face', () {
    testWidgets('is the library gradient with no border', (tester) async {
      await pump(tester, CoverCard(data: data()));

      final decoration = face(tester);
      expect(decoration.border, isNull);
      expect(decoration.borderRadius, BorderRadius.circular(5));
      expect((decoration.gradient! as LinearGradient).colors,
          const [Color(0xFF1B2028), Color(0xFF12161D)]);
    });

    testWidgets('takes the light card colour in the light theme',
        (tester) async {
      await pump(tester, CoverCard(data: data()), theme: buildLightTheme());

      expect((face(tester).gradient! as LinearGradient).colors,
          [AppColors.light.surfaceCard, AppColors.light.surfaceCard]);
    });

    testWidgets('has the cover flush with its top and sides', (tester) async {
      await pump(tester, CoverCard(data: data()));

      expectFlushCover(tester);
    });

    testWidgets('can be tapped', (tester) async {
      var taps = 0;
      await pump(tester, CoverCard(data: data(onTap: () => taps++)));

      await tester.tap(find.text('Arcadia'));

      expect(taps, 1);
    });
  });

  group('a library card', () {
    testWidgets('shows the title, year, first genre and count', (tester) async {
      await pump(tester, CoverCard(data: data()));

      for (final words in ['Arcadia', '2016', 'FICTION', '211 pages']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      expect(find.textContaining('HORROR'), findsNothing);
    });

    testWidgets('without a genre or rating leaves them out', (tester) async {
      await pump(tester, CoverCard(data: data(genres: const [], rating: 0)));

      expect(find.byKey(const Key('genre-ribbon')), findsNothing);
      expect(find.textContaining('★'), findsNothing);
    });

    testWidgets('shows a star for each point of the rating', (tester) async {
      await pump(tester, CoverCard(data: data(rating: 4)));

      expect(find.text('★★★★'), findsOneWidget);
    });

    testWidgets('underlines the genre blue while unread', (tester) async {
      await pump(tester, CoverCard(data: data()));

      expect(ribbonLine(tester), AppColors.dark.accent);
      expect(find.byKey(const Key('progress-track')), findsNothing);
    });

    testWidgets('part-read has a flush bar as full as the place reached',
        (tester) async {
      await pump(
          tester, CoverCard(data: data(state: 'progress', percent: 25)));

      expectFlushBar(tester, coverRect(tester), 0.25);
      expect(find.bySemanticsLabel('25% Read'), findsOneWidget);
      expect(find.text('25% Read'), findsNothing);
      expect(ribbonLine(tester), AppColors.dark.readGreen);
    });

    testWidgets('read has a full bar and a green underline', (tester) async {
      await pump(tester, CoverCard(data: data(state: 'read')));

      expectFlushBar(tester, coverRect(tester), 1);
      expect(find.bySemanticsLabel('Read'), findsOneWidget);
      expect(ribbonLine(tester), AppColors.dark.readGreen);
    });

    testWidgets('marks a favourite with a star at the top right',
        (tester) async {
      await pump(tester, CoverCard(data: data(favourite: true)));

      expect(find.bySemanticsLabel('Favourite'), findsOneWidget);
      final cover = coverRect(tester);
      final star = tester.getRect(find.byKey(const Key('favourite-mark')));
      expect([cover.right - star.right, star.top - cover.top, star.width],
          [6, 6, AppMarks.size]);
      expect(find.byKey(const Key('flag-mark')), findsNothing);
    });

    testWidgets('marks a comic flagged for review at the bottom right',
        (tester) async {
      await pump(tester, CoverCard(data: data(flagged: true)));

      expect(find.bySemanticsLabel('Flagged for review'), findsOneWidget);
      final cover = coverRect(tester);
      final flag = tester.getRect(find.byKey(const Key('flag-mark')));
      expect([cover.right - flag.right, cover.bottom - flag.bottom, flag.width],
          [6, 9, AppMarks.size]);
    });

    for (final width in [150.0, 160.0, 188.0]) {
      testWidgets('fits long words and large text at $width wide',
          (tester) async {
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
          )),
          width: width,
        );

        expect(tester.takeException(), isNull);
      });
    }
  });

  group('a list row', () {
    Future<void> row(WidgetTester tester, CoverCardData card) => pump(
        tester, CoverListRow(data: card),
        width: 600, height: 160);

    testWidgets('has the face, with the cover flush beside its side bar',
        (tester) async {
      await row(tester, data());

      expect(face(tester).border, isNull);
      final card = tester.getRect(find.byType(CardFace));
      final cover = tester.getRect(find.byKey(const Key('list-cover')));
      expect(cover.left, card.left + 3);
      expect(cover.top, card.top);
      expect(cover.bottom, card.bottom);
    });

    testWidgets('keeps the year and count on one line, and says how far',
        (tester) async {
      await row(tester, data(state: 'progress', percent: 25));

      expect(find.text('2016 · 211 pages'), findsOneWidget);
      expect(find.text('Fiction · Horror'), findsOneWidget);
      expect(find.text('25% Read'), findsOneWidget);
    });

    testWidgets('has a bar down its left edge and none on its cover',
        (tester) async {
      await row(tester, data(state: 'progress', percent: 25));

      expect(find.byKey(const Key('progress-track')), findsNothing);
      final card = tester.getRect(find.byType(CardFace));
      final stripe = tester.getRect(find.byKey(const Key('row-stripe')));
      expect([stripe.left, stripe.top, stripe.bottom],
          [card.left, card.top, card.bottom]);
      expect(tester.getRect(find.byKey(const Key('list-cover'))).left,
          stripe.right);
      expect(stripeColour(tester), AppMarks.progress);
    });

    testWidgets('has a green side bar once read and a plain one while unread',
        (tester) async {
      await row(tester, data(state: 'read'));
      expect(stripeColour(tester), AppMarks.progress);

      await row(tester, data());
      expect(stripeColour(tester), isNot(AppMarks.progress));
    });
  });

  group('device cards', () {
    testWidgets('a file has the face, a flush cover and a progress bar',
        (tester) async {
      await pump(tester, LocalFileCard(file: file, onTap: () {}),
          height: 360);

      expect(face(tester).border, isNull);
      expectFlushCover(tester);
      expectFlushBar(tester, coverRect(tester), 0.5);
      expect(find.bySemanticsLabel('50% Read'), findsOneWidget);
      expect(find.text('50% Read'), findsNothing);
      for (final words in ['Moons', 'Moons.cbz', 'Download']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
    });

    testWidgets('a file row has its cover full height and a side bar only',
        (tester) async {
      await pump(tester, LocalFileRow(file: file, onTap: () {}),
          width: 700, height: 160);

      final card = tester.getRect(find.byType(CardFace));
      final cover = tester.getRect(find.byKey(const Key('list-cover')));
      expect([cover.top, cover.bottom], [card.top, card.bottom]);
      expect(find.byKey(const Key('progress-track')), findsNothing);
      expect(stripeColour(tester), AppMarks.progress);
    });

    testWidgets('a folder has the face', (tester) async {
      await pump(
        tester,
        FolderTile(
          tile: const FolderEntryTile(
              name: 'Scans',
              folder: 'content://x',
              path: '',
              folderCount: 0,
              fileCount: 2),
          onTap: () {},
        ),
        height: 360,
      );

      expect(face(tester).border, isNull);
      expectFlushCover(tester);
      expect(find.text('2 files'), findsOneWidget);
    });
  });

  group('behind a page', () {
    Future<int> glows(WidgetTester tester, ThemeData theme) async {
      await pump(tester, const PageBackdrop(), theme: theme, height: 300);
      return find
          .descendant(
              of: find.byType(PageBackdrop),
              matching: find.byType(DecoratedBox))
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
    Series series(Map<String, dynamic> more) => Series.fromJson({
          'series_anchor_id': 1,
          'series': 'Arcadia',
          ...more,
        });

    test('a single says how many pages', () {
      expect(
          libraryCount(series({'format_group': 'Singles', 'page_count': 211})),
          '211 pages');
      expect(libraryCount(series({'format_group': 'Singles'})), isNull);
    });

    test('a series says how many issues', () {
      expect(libraryCount(series({'issue_count': 6})), '6 issues');
      expect(libraryCount(series({'issue_count': 1})), '1 issue');
    });

    test('one issue standing for itself gives its number', () {
      expect(
          libraryCount(series(
              {'issue_count': 1, 'link_as_issue': true, 'number': '4'})),
          '#4');
    });

    test('a title flagged for review says so', () {
      expect(series({'flagged_for_review': true}).flagged, isTrue);
      expect(series({}).flagged, isFalse);
    });

    test('a home strip card gives pages for a single, else the number', () {
      expect(stripCount({'format_group': 'Singles', 'page_count': 96}),
          '96 pages');
      expect(stripCount({'format_group': 'Series', 'number': '7'}), '#7');
      expect(stripCount({'format_group': 'Series', 'number': ''}), isNull);
    });
  });
}
