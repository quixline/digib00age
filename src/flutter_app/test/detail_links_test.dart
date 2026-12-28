// Genre, format, writer and artist on the series and issue pages open a list of
// everything that has them, as on the web.
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/models/series.dart';
import 'package:digib00age/screens/browse_screen.dart';
import 'package:digib00age/screens/issue_detail_screen.dart';
import 'package:digib00age/screens/series_detail_screen.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/nav_rail.dart' show NavKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _Api extends FakeApi {
  Map<String, dynamic> issue = {
    'format': 'Series',
    'count': 4,
    'genres': ['Adventure'],
    'writer': 'ignored',
    'writers': [
      {'person_id': 901, 'name': 'Maya Okafor'},
    ],
    'pencillers': [
      {'person_id': 902, 'name': 'Tomas Reyes'},
    ],
  };

  @override
  Future<Issue> getIssue(int id) async => Issue.fromJson({
    'id': id,
    'series': 'The Foundry',
    'title': 'Pilot',
    ...issue,
  });

  final seriesCalls = <(int, String?, String?)>[];

  @override
  Future<Map<String, dynamic>> getSeriesDetail(
    int anchorId, {
    String? field,
    String? value,
    String? q,
  }) async {
    seriesCalls.add((anchorId, field, value));
    return {
      'series': 'The Foundry',
      'genres': ['Adventure'],
      'issues': <Map<String, dynamic>>[],
    };
  }

  final libraryCalls = <(String?, String?)>[];

  @override
  Future<List<Series>> getLibrary({
    String? group,
    int? tabId,
    String? field,
    String? value,
    String? q,
  }) async {
    libraryCalls.add((field, value));
    return [
      Series.fromJson({
        'series_anchor_id': 7,
        'series': 'The Foundry',
        'format_group': 'Series',
        'issue_count': 2,
        'cover_path': '/api/cover/7',
      }),
    ];
  }
}

void main() {
  late _Api api;
  late SettingsService settings;
  late DownloadService downloads;
  late SyncService sync;
  final pushed = <RouteSettings>[];

  setUp(() async {
    api = _Api();
    pushed.clear();
    settings = await loadSettings();
    downloads = DownloadService(api, settings, LocalCbzService());
    sync = SyncService(api, SyncStore(settings.prefs), settings, downloads);
  });

  // In a nested navigator, as in the app; whatever a link pushes is noted.
  Future<void> host(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: Navigator(
            onGenerateRoute: (s) {
              if (s.name != '/') pushed.add(s);
              return MaterialPageRoute(
                builder: (_) =>
                    Scaffold(body: s.name == '/' ? screen : const Text('next')),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> issuePage(WidgetTester tester) => host(
    tester,
    IssueDetailScreen(issueId: 7, api: api, downloads: downloads, sync: sync),
  );

  Future<void> press(WidgetTester tester, String words) async {
    await tester.tap(find.text(words));
    await tester.pumpAndSettle();
  }

  BrowseFilter filter() {
    expect(pushed.single.name, '/browse');
    return pushed.single.arguments! as BrowseFilter;
  }

  for (final (words, field, value, label) in [
    ('Adventure', 'genre', 'Adventure', 'Genre: Adventure'),
    ('Maya Okafor', 'writer', '901', 'Writer: Maya Okafor'),
    ('Tomas Reyes', 'artist', '902', 'Artist: Tomas Reyes'),
  ]) {
    testWidgets('pressing the $field on an issue page lists what has it', (
      tester,
    ) async {
      await issuePage(tester);

      await press(tester, words);

      final f = filter();
      expect(
        [f.field, f.value, f.label, f.kind],
        [field, value, label, NavKind.all],
      );
    });
  }

  testWidgets('the format of a series of several opens the series', (
    tester,
  ) async {
    await issuePage(tester);

    await press(tester, 'Series');

    expect(pushed.single.name, '/series');
    expect(pushed.single.arguments, 7);
  });

  testWidgets('any other format lists what has it', (tester) async {
    api.issue = {'format': 'Annual', 'count': 4};
    await issuePage(tester);

    await press(tester, 'Annual');

    expect([filter().field, filter().value], ['format', 'Annual']);
  });

  testWidgets('a writer the server has no person for is only words', (
    tester,
  ) async {
    api.issue = {'writer': 'Solo'};
    await issuePage(tester);

    await press(tester, 'Solo');

    expect(pushed, isEmpty);
  });

  testWidgets('pressing a genre on a series page lists what has it', (
    tester,
  ) async {
    await host(
      tester,
      SeriesDetailScreen(
        anchorId: 7,
        api: api,
        downloads: downloads,
        sync: sync,
      ),
    );

    await press(tester, 'Adventure');

    expect([filter().field, filter().value], ['genre', 'Adventure']);
  });

  testWidgets(
    'a series page opened from such a list asks only for what matches',
    (tester) async {
      await host(
        tester,
        SeriesDetailScreen(
          anchorId: 7,
          field: 'writer',
          value: '901',
          api: api,
          downloads: downloads,
          sync: sync,
        ),
      );

      expect(api.seriesCalls, [(7, 'writer', '901')]);
    },
  );

  testWidgets(
    'the list asks the server for the field, has a way back, and hands the '
    'field to the series it opens',
    (tester) async {
      await host(
        tester,
        BrowseScreen(
          api: api,
          settings: settings,
          filter: const BrowseFilter(
            kind: NavKind.all,
            label: 'Writer: Maya Okafor',
            field: 'writer',
            value: '901',
          ),
          viewMode: ViewMode.list,
          onViewModeChanged: (_) {},
        ),
      );

      expect(api.libraryCalls, [('writer', '901')]);
      expect(find.text('WRITER: MAYA OKAFOR'), findsOneWidget);
      expect(find.text('← Back'), findsOneWidget);

      await press(tester, 'The Foundry');

      expect(pushed.single.name, '/series');
      final route = pushed.single.arguments! as SeriesRoute;
      expect([route.anchorId, route.field, route.value], [7, 'writer', '901']);
    },
  );
}
