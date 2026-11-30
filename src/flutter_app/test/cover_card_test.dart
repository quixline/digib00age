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
      expect(find.byKey(const Key('read-mark')), findsNothing);
      expect(find.byKey(const Key('progress-fill')), findsNothing);
    });

    testWidgets('part-read has a bar as full as the place reached',
        (tester) async {
      await pump(
          tester, CoverCard(data: data(state: 'progress', percent: 25)));

      final track = tester.getSize(find.byKey(const Key('progress-track')));
      final fill = tester.getSize(find.byKey(const Key('progress-fill')));
      expect(fill.width, closeTo(track.width * 0.25, 0.01));
      expect(find.bySemanticsLabel('25% Read'), findsOneWidget);
      expect(find.text('25% Read'), findsNothing);
      expect(ribbonLine(tester), AppColors.dark.readGreen);
    });

    testWidgets('read has the dot and a green underline', (tester) async {
      await pump(tester, CoverCard(data: data(state: 'read')));

      expect(find.byKey(const Key('read-mark')), findsOneWidget);
      expect(ribbonLine(tester), AppColors.dark.readGreen);
    });

    testWidgets('marks a favourite', (tester) async {
      await pump(tester, CoverCard(data: data(favourite: true)));

      expect(find.bySemanticsLabel('Favourite'), findsOneWidget);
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

    testWidgets('has the face, with the cover flush on the left',
        (tester) async {
      await row(tester, data());

      expect(face(tester).border, isNull);
      final card = tester.getRect(find.byType(CardFace));
      final cover = tester.getRect(find.byKey(const Key('list-cover')));
      expect(cover.left, card.left);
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
  });

  group('device cards', () {
    testWidgets('a file has the face, a flush cover and a progress bar',
        (tester) async {
      await pump(tester, LocalFileCard(file: file, onTap: () {}),
          height: 360);

      expect(face(tester).border, isNull);
      expectFlushCover(tester);
      expect(find.bySemanticsLabel('50% Read'), findsOneWidget);
      expect(find.text('50% Read'), findsNothing);
      for (final words in ['Moons', 'Moons.cbz', 'Download']) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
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

    test('a home strip card gives pages for a single, else the number', () {
      expect(stripCount({'format_group': 'Singles', 'page_count': 96}),
          '96 pages');
      expect(stripCount({'format_group': 'Series', 'number': '7'}), '#7');
      expect(stripCount({'format_group': 'Series', 'number': ''}), isNull);
    });
  });
}
