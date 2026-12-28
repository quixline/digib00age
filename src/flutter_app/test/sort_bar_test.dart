// The basic sort bar (v2.18 Item 7): its rules, and the bar on a server
// screen.
import 'package:digib00age/models/comic_info.dart';
import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/series.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/screens/browse_screen.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sorting.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/az_rail.dart';
import 'package:digib00age/widgets/nav_rail.dart' show NavKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Series _series(int id, String name,
        {int? year,
        int? latestYear,
        String? added,
        List<String> genres = const [],
        List<String> formats = const [],
        bool favourite = false}) =>
    Series.fromJson({
      'series_anchor_id': id,
      'series': name,
      'format_group': 'Series',
      'issue_count': 2,
      'cover_path': '/api/cover/$id',
      'year': ?year,
      'latest_year': ?latestYear,
      'date_added': ?added,
      'genres': genres,
      'formats': formats,
      'favorites': favourite,
    });

final _cards = [
  _series(1, 'The Bravo',
      year: 1978,
      latestYear: 1990,
      added: '2026-01-03T00:00:00',
      genres: ['Action'],
      formats: ['Series']),
  _series(2, 'alpha',
      year: 2016,
      latestYear: 2016,
      added: '2026-01-01T00:00:00',
      genres: ['Action', 'Science Fiction'],
      formats: ['Limited Series'],
      favourite: true),
  _series(3, 'Charlie', year: 1978, latestYear: 1978),
];

List<String> _names(List<Series> s) => [for (final c in s) c.name];

LocalFile _file(String title,
        {DateTime? read, int? stamp, ComicInfo? info, bool favourite = false}) =>
    LocalFile(
      location: '/c/$title.cbz',
      title: title,
      fileName: '$title.cbz',
      shortLocation: 'c',
      fullLocation: '/c',
      status: favourite ? LocalStatus.serverAndDevice : LocalStatus.deviceOnly,
      lastReadAt: read,
      stamp: stamp,
      comicInfo: info,
      server: favourite
          ? ServerDetails.fromJson(
              {'issue_id': 9, 'series': title, 'favorites': true})
          : null,
    );

ComicInfo _info({String? series, int? year, String? format, List<String> genres = const []}) =>
    ComicInfo(series: series, year: year, format: format, genres: genres);

class _Api extends FakeApi {
  @override
  Future<List<Series>> getLibrary({
    String? group,
    int? tabId,
    String? field,
    String? value,
    String? q,
  }) async =>
      _cards;
}

void main() {
  group('the server screens', () {
    test('A–Z goes by title without "The" or case, and turns round', () {
      const az = SortSetting.serverStart;
      expect(_names(organiseSeries(_cards, az)), ['alpha', 'The Bravo', 'Charlie']);
      expect(_names(organiseSeries(_cards, az.copyWith(desc: true))),
          ['Charlie', 'The Bravo', 'alpha']);
    });

    test('Newest by the latest issue, Recent by when it came in', () {
      const s = SortSetting(sort: SortKey.newest, desc: true);
      expect(_names(organiseSeries(_cards, s)), ['alpha', 'The Bravo', 'Charlie']);
      expect(
          _names(organiseSeries(
              _cards, const SortSetting(sort: SortKey.recent, desc: true))),
          ['The Bravo', 'alpha', 'Charlie']);
    });

    test('Favourites, Format, Genre and Year keep what has them', () {
      const az = SortSetting.serverStart;
      expect(_names(organiseSeries(_cards, az.copyWith(favourites: true))), ['alpha']);
      expect(_names(organiseSeries(_cards, az.copyWith(format: 'Series'))), ['The Bravo']);
      expect(_names(organiseSeries(_cards, az.copyWith(genre: 'Action'))),
          ['alpha', 'The Bravo']);
      expect(_names(organiseSeries(_cards, az.copyWith(year: '1978'))),
          ['The Bravo', 'Charlie']);
    });

    test('the menus offer what the cards have, years newest first', () {
      final o = seriesSortOptions(_cards);
      expect(o.formats, ['Limited Series', 'Series']);
      expect(o.genres, ['Action', 'Science Fiction']);
      expect(o.years, ['2016', '1978']);
    });
  });

  group('Local files', () {
    final files = [
      _file('Bravo',
          read: DateTime.utc(2026, 12, 1),
          stamp: 300,
          info: _info(year: 1978, format: 'Series', genres: ['Action'])),
      _file('alpha',
          stamp: 100,
          info: _info(year: 2016, genres: ['Action']),
          favourite: true),
      _file('Charlie', read: DateTime.utc(2026, 12, 20)),
      _file('zz', info: _info(series: 'Delta', year: 1978), stamp: 200),
    ];
    List<String> titles(List<LocalFile> f) => [for (final x in f) x.title];

    test('start as the page always listed them: the last read first', () {
      expect(titles(organiseLocalFiles(files, SortSetting.localStart)),
          ['Charlie', 'Bravo', 'alpha', 'zz']);
    });

    test('A–Z goes by the title the card shows', () {
      expect(
          titles(organiseLocalFiles(
              files, const SortSetting(sort: SortKey.alpha))),
          ['alpha', 'Bravo', 'Charlie', 'zz']);
      // "zz" says it is Delta, but its card says zz.
      final renamed = [files[3], _file('Echo'), _file('The Apple')];
      expect(titles(organiseLocalFiles(renamed, const SortSetting(sort: SortKey.alpha))),
          ['The Apple', 'Echo', 'zz']);
    });

    test('recently added and year: what isn’t known goes last either way', () {
      expect(
          titles(organiseLocalFiles(
              files, const SortSetting(sort: SortKey.added, desc: true))),
          ['Bravo', 'zz', 'alpha', 'Charlie']);
      expect(
          titles(organiseLocalFiles(
              files, const SortSetting(sort: SortKey.added))),
          ['alpha', 'zz', 'Bravo', 'Charlie']);
      expect(
          titles(organiseLocalFiles(
              files, const SortSetting(sort: SortKey.year))),
          ['Bravo', 'zz', 'alpha', 'Charlie']);
    });

    test('the filters come from ComicInfo; Favourites keeps matched ones', () {
      const az = SortSetting(sort: SortKey.alpha);
      expect(titles(organiseLocalFiles(files, az.copyWith(year: '1978'))),
          ['Bravo', 'zz']);
      expect(titles(organiseLocalFiles(files, az.copyWith(genre: 'Action'))),
          ['alpha', 'Bravo']);
      expect(titles(organiseLocalFiles(files, az.copyWith(format: 'Series'))),
          ['Bravo']);
      expect(titles(organiseLocalFiles(files, az.copyWith(favourites: true))),
          ['alpha']);
      final o = localSortOptions(files);
      expect([o.formats, o.genres, o.years], [
        ['Series'],
        ['Action'],
        ['2016', '1978'],
      ]);
    });
  });

  group('what is set', () {
    test('chips in the bar’s order, one at a time, and Clear all keeps the sort',
        () {
      const s = SortSetting(
          sort: SortKey.year,
          desc: true,
          favourites: true,
          format: 'Series',
          genre: 'Action',
          year: '1978');
      expect([for (final c in s.chips) c.label],
          ['Favourites', 'Format: Series', 'Genre: Action', 'Year: 1978']);
      expect(s.without(SortChip.genre).genre, '');
      expect(s.without(SortChip.favourites).favourites, isFalse);
      expect(s.cleared, const SortSetting(sort: SortKey.year, desc: true));
    });

    test('kept as text, and what can’t be read back is the start', () {
      const s = SortSetting(sort: SortKey.newest, desc: true, genre: 'Action');
      expect(
          SortSetting.fromJsonText(
              s.toJsonText(), serverSorts, SortSetting.serverStart),
          s);
      expect(
          SortSetting.fromJsonText(null, serverSorts, SortSetting.serverStart),
          SortSetting.serverStart);
      expect(SortSetting.fromJsonText('{oops', localSorts, SortSetting.localStart),
          SortSetting.localStart);
      // A local sort isn't one the server screens have.
      expect(
          SortSetting.fromJsonText('{"sort":"read","desc":"x","year":1978}',
                  serverSorts, SortSetting.serverStart)
              .sort,
          SortKey.alpha);
    });
  });

  group('on a server screen', () {
    late SettingsService settings;
    setUp(() async => settings = await loadSettings());

    Future<void> browse(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: BrowseScreen(
            api: _Api(),
            settings: settings,
            filter: const BrowseFilter(kind: NavKind.all, label: 'All'),
            viewMode: ViewMode.list,
            onViewModeChanged: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester, String name) =>
        tester.getTopLeft(find.text(name).first).dy;

    testWidgets('sort, filter with a chip, Clear all, and it is kept',
        (tester) async {
      await browse(tester);
      expect(find.text('Sort: A–Z'), findsOneWidget);
      // The bar's buttons sit side by side, each only as wide as its words.
      expect(tester.getSize(find.byKey(const Key('format-menu'))).width,
          lessThan(200));
      expect(tester.getTopLeft(find.byKey(const Key('year-menu'))).dy,
          tester.getTopLeft(find.byKey(const Key('sort-menu'))).dy);
      expect(top(tester, 'alpha'), lessThan(top(tester, 'Charlie')));

      await tester.tap(find.byKey(const Key('sort-direction')));
      await tester.pumpAndSettle();
      expect(top(tester, 'Charlie'), lessThan(top(tester, 'alpha')));

      await tester.tap(find.byKey(const Key('sort-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Recent'));
      await tester.pumpAndSettle();
      expect(find.text('Sort: Recent'), findsOneWidget);
      // Recent, high to low: the last to come in first.
      expect(top(tester, 'The Bravo'), lessThan(top(tester, 'alpha')));

      // A new sort turns the arrow to its own way: Recent newest first, and
      // A–Z back to A first.
      expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
      await tester.tap(find.byKey(const Key('sort-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'A–Z'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      expect(top(tester, 'alpha'), lessThan(top(tester, 'Charlie')));
      await tester.tap(find.byKey(const Key('sort-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Recent'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('year-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, '1978'));
      await tester.pumpAndSettle();
      expect(find.text('Year: 1978'), findsOneWidget);
      expect(find.text('alpha'), findsNothing);
      expect(find.text('2 Titles'), findsNothing,
          reason: 'All counts comics, two to a card here');
      expect(find.text('4 Titles'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove Year: 1978'));
      await tester.pumpAndSettle();
      expect(find.text('alpha'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sort-favourites')));
      await tester.pumpAndSettle();
      expect(find.text('Charlie'), findsNothing);
      await tester.tap(find.byKey(const Key('sort-clear-all')));
      await tester.pumpAndSettle();
      expect(find.text('Charlie'), findsOneWidget);
      expect(find.text('Sort: Recent'), findsOneWidget, reason: 'the sort stays');

      // Opened again, the screen is as it was left.
      await tester.pumpWidget(const SizedBox());
      await browse(tester);
      expect(find.text('Sort: Recent'), findsOneWidget);
    });

    testWidgets('the A–Z rail is there only when sorted A to Z', (tester) async {
      await browse(tester);
      expect(find.byType(AzRail), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      settings.keepSort(
          'all', const SortSetting(sort: SortKey.newest).toJsonText());
      await browse(tester);
      expect(find.byType(AzRail), findsNothing);
    });
  });
}
