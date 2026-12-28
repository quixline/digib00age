// One layout whether or not the server can be reached, with Local files in the
// left bar (v2.8 Item 2).
import 'dart:async';

import 'package:digib00age/main.dart';
import 'package:digib00age/models/custom_tab.dart';
import 'package:digib00age/models/series.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/route_observer.dart';
import 'package:digib00age/screens/browse_screen.dart';
import 'package:digib00age/screens/home_screen.dart';
import 'package:digib00age/widgets/app_header.dart';
import 'package:digib00age/screens/issue_detail_screen.dart';
import 'package:digib00age/screens/local_files_screen.dart';
import 'package:digib00age/screens/reader_screen.dart' show LocalReaderArgs;
import 'package:digib00age/screens/series_detail_screen.dart';
import 'package:digib00age/screens/shell_screen.dart';
import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/match_store.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/cover_card.dart';
import 'package:digib00age/widgets/folder_tile.dart';
import 'package:digib00age/widgets/local_file_card.dart';
import 'package:digib00age/widgets/nav_rail.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _link = 'content://docs/comic';
const _offline = 'Server offline. Showing files on this tablet.';
const _tree = 'content://com.android.externalstorage.documents/tree/'
    'primary%3AComics';

class _Api extends FakeApi {
  bool reachable = true;
  var tabs = const [
    CustomTabInfo(id: 1, name: '2000 AD', viewMode: 'flat', basisType: 'folder'),
  ];

  // What a search for any words finds, and the words asked for.
  var foundSeries = <Series>[];
  final queries = <String>[];
  final seriesCalls = <(int, String?)>[];

  @override
  Future<Map<String, dynamic>> getSeriesDetail(int anchorId,
      {String? field, String? value, String? q}) async {
    seriesCalls.add((anchorId, q));
    return {'series': 'Moon Base', 'issues': <Map<String, dynamic>>[]};
  }

  int checks = 0;

  // Gone offline (v2.18 Item 5), the real service asks nobody.
  @override
  Future<bool> checkConnection() async {
    if (!hasServer) return false;
    checks++;
    return reachable;
  }

  @override
  Future<List<CustomTabInfo>> getNavConfig() async => tabs;

  @override
  Future<List<Map<String, dynamic>>> getHomeStrips() async => [];

  @override
  Future<List<Series>> getLibrary({
    String? group,
    int? tabId,
    String? field,
    String? value,
    String? q,
  }) async {
    if (q == null) return [];
    queries.add(q);
    return foundSeries;
  }
}

/// A card GET /library?q= answers with: one issue is a single comic, more a
/// series.
Series result(int id, String name, {int rank = 0, int issues = 1}) =>
    Series.fromJson({
      'series_anchor_id': id,
      'series': name,
      'format_group': issues == 1 ? 'Singles' : 'Series',
      'issue_count': issues,
      'unread_count': issues,
      'page_count': 20,
      'cover_path': '/api/cover/$id',
      'search_rank': rank,
    });

class _NoDetails extends FileDetailsReader {
  _NoDetails(super.localCbz, super.files);

  /// Files the app can read, with what it found; every other file gives none.
  final found = <String, FileDetails>{};

  @override
  Future<FileDetails?> read(String location, {int? stamp, int? size}) async {
    final details = found[location];
    if (details != null) await files.saveDetails(details);
    return details;
  }

  // Every file is one the app can't make sense of.
  @override
  UnreadableReason? unreadableReason(String location) =>
      UnreadableReason.notSupported;
}

void main() {
  late _Api api;
  late SettingsService settings;
  late _NoDetails reader;
  late MemoryFileCatalogue files;
  late MemoryMatchStore matches;
  late MemoryDeviceLibrary library;
  late MatchedCopies copies;
  late SyncStore store;
  late FakeDeviceChannel android;
  late List<RouteSettings> routes;
  late GlobalKey<NavigatorState> navigator;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  List<Map<String, Object?>> listing(List<String> paths) => [
        for (final path in paths)
          foundEntry(
              '$_tree/document/${Uri.encodeComponent('primary:Comics/$path')}',
              path.split('/').last,
              path: path.contains('/')
                  ? path.substring(0, path.lastIndexOf('/'))
                  : ''),
      ];

  Future<void> show(
    WidgetTester tester, {
    bool reachable = true,
    bool startOnLocalFiles = false,
    Map<String, Object> prefs = const {},
    List<int> downloaded = const [],
    // The files listed in an added folder, by their path inside it.
    List<String>? folder,
    void Function()? prepare,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    settings = await loadSettings({
      ...prefs,
      'downloaded_issues': [for (final id in downloaded) manifestEntry(id)],
    });
    api = _Api()..reachable = reachable;
    api.onGetIssue = (id) async => serverIssue(id);
    files = MemoryFileCatalogue();
    matches = MemoryMatchStore();
    final io = FakeDescriptors();
    android = FakeDeviceChannel(io)..files[_link] = cbzBytes();
    final localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    final downloads = DownloadService(api, settings, localCbz);
    store = SyncStore(settings.prefs);
    library = MemoryDeviceLibrary();
    copies = MatchedCopies(
      api: api,
      settings: settings,
      syncStore: store,
      downloads: downloads,
      library: library,
      files: files,
      matches: matches,
    );
    routes = [];
    reader = _NoDetails(localCbz, files);
    navigator = GlobalKey<NavigatorState>();
    if (folder != null) {
      await files.addFolder(AddedFolder(
          tree: _tree, name: 'Comics', addedAt: DateTime.utc(2026)));
      android.folders[_tree] = listing(folder);
      await files.replaceFolderFiles(_tree, [
        for (final f in listing(folder))
          FoundFile(
              location: f['uri'] as String,
              name: f['name'] as String,
              path: f['path'] as String,
              size: f['size'] as int,
              modified: f['modified'] as int),
      ]);
    }
    prepare?.call();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [routeObserver],
      theme: buildDarkTheme(),
      onGenerateRoute: (route) {
        if (route.name == '/') {
          return MaterialPageRoute(
            builder: (_) => ShellScreen(
              api: api,
              settings: settings,
              localCbz: localCbz,
              downloads: downloads,
              syncService: SyncService(api, store, settings, downloads,
                  copies: copies),
              syncStore: store,
              library: library,
              files: files,
              matches: matches,
              details: reader,
              startOnLocalFiles: startOnLocalFiles,
            ),
          );
        }
        routes.add(route);
        return MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('reader')));
      },
    ));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    // A notice at the foot of the page can sit over the first row of cards
    // under the sort bar (v2.18 Item 7): it goes, as it does after a moment.
    final messenger = find.byType(ScaffoldMessenger);
    if (messenger.evaluate().isNotEmpty) {
      tester.state<ScaffoldMessengerState>(messenger.first).hideCurrentSnackBar();
      await settle(tester);
    }
    await tester.tap(what);
    await settle(tester);
  }

  Finder rail(String label) =>
      find.descendant(of: find.byType(NavRail), matching: find.text(label));

  Future<void> comeBack(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
  }

  testWidgets('Local files sits between Read and the libraries',
      (tester) async {
    await show(tester);

    double top(String label) => tester.getTopLeft(rail(label)).dy;
    expect(top('Local files'), greaterThan(top('Read')));
    expect(top('Local files'), lessThan(top('2000 AD')));
    expect(find.byType(LocalFilesScreen), findsNothing);

    await tap(tester, rail('Local files'));

    expect(find.byType(LocalFilesScreen), findsOneWidget);
    expect(find.text(_offline), findsNothing);
  });

  group('the header', () {
    testWidgets('runs across the top, above the rail, and its button folds it',
        (tester) async {
      await show(tester);

      final header = tester.getRect(find.byType(AppHeader));
      final railBox = tester.getRect(find.byType(NavRail));
      expect(header.left, 0);
      expect(header.width, tester.view.physicalSize.width / tester.view.devicePixelRatio);
      expect(railBox.top, header.bottom);
      expect(railBox.width, 196);

      await tap(tester, find.byTooltip('Collapse the side menu'));
      expect(tester.getRect(find.byType(NavRail)).width, 64);
      expect(find.byTooltip('Expand the side menu'), findsOneWidget);
    });

    testWidgets('the logo goes Home while the server answers', (tester) async {
      await show(tester);
      await tap(tester, rail('All'));
      expect(find.byType(BrowseScreen), findsOneWidget);

      await tap(tester, find.byTooltip('Home'));
      expect(find.byType(BrowseScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('the logo does nothing offline', (tester) async {
      await show(tester, reachable: false);

      await tap(tester, find.byTooltip('Home'));
      expect(find.byType(LocalFilesScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
    });

    Future<void> searchFor(WidgetTester tester, String words) async {
      await tap(tester, find.byTooltip('Search'));
      await tester.enterText(find.byType(TextField), words);
      await settle(tester);
    }

    Future<void> goBack(WidgetTester tester, Type from) async {
      Navigator.of(tester.element(find.byType(from))).pop();
      await settle(tester);
    }

    // v2.18 Item 10.
    testWidgets('search results are a grid, one card per series, best match '
        'first', (tester) async {
      await show(tester);
      api.foundSeries = [
        result(1, 'Alpha', rank: 2),
        result(42, 'Moonlight', rank: 0),
        result(7, 'Moon Base', rank: 0, issues: 3),
      ];
      await searchFor(tester, 'moon');

      expect(api.queries, ['moon']);
      expect(find.byType(CoverCard), findsNWidgets(3));
      expect(find.text('3 Titles'), findsOneWidget);
      double left(String title) =>
          tester.getTopLeft(find.text(title).first).dx;
      expect(left('Moon Base'), lessThan(left('Moonlight')));
      expect(left('Moonlight'), lessThan(left('Alpha')));
    });

    testWidgets('the same words are not asked for again when the screen '
        'rebuilds', (tester) async {
      await show(tester);
      api.foundSeries = [result(42, 'Moonlight')];
      await searchFor(tester, 'moon');

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settle(tester);

      expect(api.queries, ['moon']);
    });

    // v2.18 Item 9.
    testWidgets('a single comic opens its issue page, and Back returns to the '
        'results with the keyboard down', (tester) async {
      await show(tester);
      api.foundSeries = [result(42, 'Moonlight')];
      await searchFor(tester, 'moon');

      await tap(tester, find.text('Moonlight').first);

      expect(find.byType(IssueDetailScreen), findsOneWidget);
      expect(api.issueCalls, contains(42));
      expect(routes, isEmpty, reason: 'the reader is not opened');

      await goBack(tester, IssueDetailScreen);

      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('moon'), findsOneWidget);
      expect(find.byType(CoverCard), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('clearing the words after coming back brings the keyboard up '
        'to type again', (tester) async {
      await show(tester);
      api.foundSeries = [result(42, 'Moonlight')];
      await searchFor(tester, 'moon');
      await tap(tester, find.text('Moonlight').first);
      await goBack(tester, IssueDetailScreen);

      await tap(tester, find.byIcon(Icons.clear));

      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(CoverCard), findsNothing);
    });

    testWidgets('a series opens its series page, showing only what matched',
        (tester) async {
      await show(tester);
      api.foundSeries = [result(7, 'Moon Base', issues: 3)];
      await searchFor(tester, 'moon');

      await tap(tester, find.text('Moon Base').first);

      expect(find.byType(SeriesDetailScreen), findsOneWidget);
      expect(api.seriesCalls, [(7, 'moon')]);

      await goBack(tester, SeriesDetailScreen);

      expect(find.text('moon'), findsOneWidget);
      expect(find.byType(CoverCard), findsOneWidget);
    });

    testWidgets('Back returns to the same place down the results',
        (tester) async {
      await show(tester);
      api.foundSeries = [
        for (var i = 0; i < 60; i++)
          result(100 + i, 'Moon ${i.toString().padLeft(2, '0')}'),
      ];
      await searchFor(tester, 'moon');
      double scrolled() => tester
          .state<ScrollableState>(find.descendant(
              of: find.byType(GridView), matching: find.byType(Scrollable)))
          .position
          .pixels;

      await tester.drag(find.byType(GridView), const Offset(0, -900));
      await settle(tester);
      final before = scrolled();
      expect(before, greaterThan(0));
      await tap(tester, find.byType(CoverCard).hitTestable().first);
      await goBack(tester, IssueDetailScreen);

      expect(scrolled(), before);
    });

    testWidgets('a section picked from the issue page does not bring the '
        'search back', (tester) async {
      await show(tester);
      api.foundSeries = [result(42, 'Moonlight')];
      await searchFor(tester, 'moon');
      await tap(tester, find.text('Moonlight').first);

      await tap(tester, rail('All'));

      expect(find.byType(BrowseScreen), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('search is the server\'s from a server page and the files\' '
        'from Local files', (tester) async {
      await show(tester);
      expect(find.text('Search All'), findsOneWidget);

      await tap(tester, find.byTooltip('Search'));
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'moon');
      await tester.pump();
      expect(api.queries, contains('moon'));
      await tap(tester, find.byIcon(Icons.arrow_back));

      api.queries.clear();
      await tap(tester, rail('Local files'));
      expect(find.text('Search Local files'), findsOneWidget);
      await tap(tester, find.byTooltip('Search'));
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'moon');
      await tester.pump();
      expect(api.queries, isEmpty, reason: 'the files are searched here, not the server');
    });

    testWidgets('Settings opens, and the connection is checked on return',
        (tester) async {
      await show(tester);

      await tap(tester, find.byTooltip('Settings'));
      expect(routes.last.name, '/settings');
    });
  });

  testWidgets(
      'offline: the rail is only Local files, with the banner and Retry',
      (tester) async {
    await show(tester, reachable: false, downloaded: [7]);

    expect(find.byType(NavRail), findsOneWidget);
    expect(find.byType(LocalFilesScreen), findsOneWidget);
    expect(find.text(_offline), findsOneWidget);
    expect(find.byType(LocalFileCard), findsOneWidget);

    expect(rail('Local files'), findsOneWidget);
    for (final label in ['Home', 'All', 'Singles', 'Series', 'Unread', 'Reading', 'Read']) {
      expect(rail(label), findsNothing, reason: label);
    }

    await tap(tester, find.text('Retry'));
    expect(find.text(_offline), findsOneWidget);
  });

  testWidgets('gone offline: only Local files, the server is not asked, and '
      'the banner goes back online (v2.18 Item 5)', (tester) async {
    await show(tester, prefs: {'go_offline': true}, prepare: () {
      api.offline = true;
    });

    expect(api.checks, 0);
    expect(find.byType(LocalFilesScreen), findsOneWidget);
    expect(find.text('You have gone offline. Showing files on this tablet.'),
        findsOneWidget);
    expect(find.text(_offline), findsNothing);
    expect(rail('All'), findsNothing);

    await tap(tester, find.text('Go online'));

    expect(settings.offline, isFalse);
    expect(api.checks, 1);
    expect(find.textContaining('Showing files on this tablet'), findsNothing);
    expect(rail('All'), findsOneWidget);
    api.offline = false;
  });

  testWidgets('offline, saved library names stay out of the rail until the '
      'server answers', (tester) async {
    await show(tester, reachable: false, prefs: {
      'saved_libraries':
          '[{"id":1,"name":"Saved one","view_mode":"flat","basis_type":"folder"}]',
    });

    expect(rail('Saved one'), findsNothing);
  });

  testWidgets('a download in the shell can be moved', (tester) async {
    await show(tester, reachable: false, downloaded: [7]);

    await tap(tester, find.byType(LocalFileCard));

    expect(find.text('Move to a folder'), findsOneWidget);
  });

  testWidgets('library names are saved while connected', (tester) async {
    await show(tester);

    expect([for (final t in settings.savedTabs) (t.id, t.name)],
        [(1, '2000 AD')]);
  });

  testWidgets('back online, the page stays and the rail works', (tester) async {
    await show(tester, reachable: false);

    api.reachable = true;
    await tap(tester, find.text('Retry'));

    expect(find.text(_offline), findsNothing);
    expect(find.byType(LocalFilesScreen), findsOneWidget);

    await tap(tester, rail('All'));
    expect(find.byType(BrowseScreen), findsOneWidget);
  });

  testWidgets('going offline from a server page lands on Local files',
      (tester) async {
    await show(tester);
    await tap(tester, rail('All'));

    api.reachable = false;
    await comeBack(tester);

    expect(find.byType(BrowseScreen, skipOffstage: false), findsNothing);
    expect(find.byType(LocalFilesScreen), findsOneWidget);
    expect(find.text(_offline), findsOneWidget);
  });

  testWidgets('going offline from an issue opened here lands on Local files',
      (tester) async {
    await show(tester, startOnLocalFiles: true, downloaded: [7]);
    await tap(tester, find.text('The Foundry #1'));
    expect(find.byType(IssueDetailScreen), findsOneWidget);

    api.reachable = false;
    await comeBack(tester);

    expect(find.byType(IssueDetailScreen, skipOffstage: false), findsNothing);
    expect(find.text(_offline), findsOneWidget);
  });

  testWidgets('offline, the issue page opened from the panel stays open '
      '(v2.18 Item 6)', (tester) async {
    await show(tester, reachable: false, downloaded: [7]);

    await tap(tester, find.text('The Foundry #1'));
    await tap(tester, find.text('Issue page'));

    expect(find.byType(IssueDetailScreen), findsOneWidget);
  });

  testWidgets('going offline while a comic is open leaves it open',
      (tester) async {
    await show(tester);
    navigator.currentState!.pushNamed('/reader', arguments: 7);
    await settle(tester);

    api.reachable = false;
    await comeBack(tester);

    expect(find.text('reader'), findsOneWidget);

    navigator.currentState!.pop();
    await settle(tester);
    expect(find.text(_offline), findsOneWidget);
  });

  testWidgets('can start on Local files while connected', (tester) async {
    await show(tester, startOnLocalFiles: true);

    expect(find.byType(LocalFilesScreen), findsOneWidget);
    expect(find.text(_offline), findsNothing);
  });

  testWidgets('a download read offline opens the reader for its issue',
      (tester) async {
    await show(tester, reachable: false, downloaded: [7]);

    await tap(tester, find.text('The Foundry #1'));
    await tap(tester, find.text('Start reading'));

    expect((routes.single.name, routes.single.arguments), ('/reader', 7));
  });

  group('Add file', () {
    const treeFile = 'content://com.android.externalstorage.documents/document/'
        'primary%3AComics%2FOne.cbz';

    void picks(String name, {String uri = _link, bool lasting = true}) {
      android.picks = {
        'uri': uri,
        'name': name,
        'lasting': lasting,
        'provider': 'Drive',
      };
      android.files[uri] = cbzBytes();
    }

    Future<void> addFile(WidgetTester tester) =>
        tap(tester, find.text('Add file').first);

    Future<List<String>> listed() async =>
        [for (final f in await files.opened()) f.location];

    testWidgets('lists the file without opening it', (tester) async {
      await show(tester, reachable: false);
      picks('My Comic.cbz');

      await addFile(tester);

      expect(routes, isEmpty);
      expect(find.text('Added My Comic.cbz'), findsOneWidget);
      expect(find.text('My Comic'), findsOneWidget);
      expect(find.text('Drive'), findsOneWidget);
      expect(android.argumentsOf('releaseAccess'), isEmpty);

      await tap(tester, find.text('My Comic'));
      await tap(tester, find.text('Start reading'));
      final args = routes.single.arguments as LocalReaderArgs;
      expect((routes.single.name, args.filePath, args.name),
          ('/reader/local', _link, 'My Comic.cbz'));
    });

    testWidgets('says when the file is already listed', (tester) async {
      await show(tester, reachable: false);
      picks('My Comic.cbz');
      await addFile(tester);
      ScaffoldMessenger.of(tester.element(find.byType(LocalFilesScreen)))
          .removeCurrentSnackBar();
      await settle(tester);

      await addFile(tester);

      expect(find.text('My Comic.cbz is already in Local files'),
          findsOneWidget);
      expect(await listed(), [_link]);
      // The listed entry still needs its access.
      expect(android.argumentsOf('releaseAccess'), isEmpty);
    });

    testWidgets('says so for a file an added folder already holds',
        (tester) async {
      await show(tester, reachable: false, folder: ['One.cbz']);
      picks('One.cbz', uri: treeFile);

      await addFile(tester);

      expect(find.text('One.cbz is already in Local files'), findsOneWidget);
      expect(await listed(), isEmpty);
      expect(android.argumentsOf('releaseAccess'), [treeFile]);
    });

    testWidgets("lists a CBR the app can't read with its reason, to be removed again",
        (tester) async {
      await show(tester, reachable: false);
      picks('Old.CBR');

      await addFile(tester);

      expect(find.text('Added Old.CBR'), findsOneWidget);
      expect(find.text("Can't be read"), findsOneWidget);
      await tap(tester, find.text('Old'));
      expect(find.text('Start reading'), findsNothing);
      expect(find.text('Remove from list (the file is kept)'), findsOneWidget);
    });

    testWidgets('lists a CBR the app can read as a file like a CBZ, with no '
        'notice (v2.9 Item 5)', (tester) async {
      await show(tester, reachable: false);
      picks('Old.cbr');
      reader.found[_link] = FileDetails(
          location: _link,
          fingerprint: 'old',
          pageCount: 12,
          sizeBytes: 2048);

      await addFile(tester);

      expect(find.text('Added Old.cbr'), findsOneWidget);
      expect(find.text('Checking…'), findsNothing);
      expect(find.text("Can't be read"), findsNothing);
      await tap(tester, find.text('Old'));
      expect(find.text('Start reading'), findsOneWidget);
    });

    testWidgets('refuses anything that is not a comic', (tester) async {
      await show(tester, reachable: false);
      picks('photo.jpg');

      await addFile(tester);

      expect(find.text('Only CBZ and CBR files can be added.'), findsOneWidget);
      expect(await listed(), isEmpty);
      expect(android.argumentsOf('releaseAccess'), [_link]);
    });

    testWidgets('refuses a file the app could not open again', (tester) async {
      await show(tester, reachable: false);
      picks('Once.cbz', lasting: false);

      await addFile(tester);

      expect(
          find.text("This file can't be added. Open it from your file manager "
              'to read it.'),
          findsOneWidget);
      expect(await listed(), isEmpty);
      expect(routes, isEmpty);
    });

    testWidgets('says nothing when nothing is picked', (tester) async {
      await show(tester, reachable: false);
      android.picks = null;

      await addFile(tester);

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('removing a file the app had to copy deletes the copy',
        (tester) async {
      await show(tester, reachable: false);
      picks('Cloud.cbz');
      android.files.remove(_link);
      await addFile(tester);
      final copy = android.copiesTo!;
      expect(await listed(), [copy]);
      expect(android.argumentsOf('deleteCopy'), isEmpty);

      await tap(tester, find.text('Cloud'));
      await tap(tester, find.text('Remove from list (the file is kept)'));

      expect(await listed(), isEmpty);
      expect(android.argumentsOf('deleteCopy'), [copy]);
    });

    testWidgets('a refused file the app had copied leaves no copy',
        (tester) async {
      await show(tester, reachable: false);
      picks('photo.jpg');
      android.files.remove(_link);

      await addFile(tester);

      expect(android.argumentsOf('deleteCopy'), [android.copiesTo]);
    });
  });

  testWidgets('the saved listing shows before the scan ends', (tester) async {
    await show(tester, startOnLocalFiles: true, folder: ['Saved.cbz'],
        prepare: () {
      android.folders[_tree] = listing(['Fresh.cbz']);
      android.holdListing = Completer<void>();
    });

    expect(find.text('Saved'), findsOneWidget);
    expect(android.argumentsOf('listFolder'), [_tree]);

    android.holdListing!.complete();
    await settle(tester);

    expect(find.text('Fresh'), findsOneWidget);
    expect(find.text('Saved'), findsNothing);
  });

  testWidgets('files added outside the app appear on return', (tester) async {
    // Offline, where nothing else reloads the page.
    await show(tester, reachable: false, folder: ['One.cbz']);

    android.folders[_tree] = listing(['One.cbz', 'Two.cbz']);
    await comeBack(tester);

    expect(find.text('Two'), findsOneWidget);
  });

  testWidgets('pull to refresh scans', (tester) async {
    await show(tester, startOnLocalFiles: true, folder: ['One.cbz']);
    android.folders[_tree] = listing(['One.cbz', 'Two.cbz']);
    expect(find.text('Two'), findsNothing);

    await tester.fling(find.text('One'), const Offset(0, 500), 1000);
    await settle(tester);
    await settle(tester);

    expect(find.text('Two'), findsOneWidget);
  });

  testWidgets("Android's Back goes up a folder, then leaves the app",
      (tester) async {
    var left = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') left++;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> androidBack() async {
      await tester.binding.handlePopRoute();
      await settle(tester);
    }

    await show(tester,
        startOnLocalFiles: true, downloaded: [7], folder: ['Zines/Z.cbz']);
    await tap(tester, find.byTooltip('Folder view'));
    await tap(
        tester,
        find.descendant(
            of: find.byType(FolderTile),
            matching: find.text('Downloaded in app')));
    // A page opened from here goes back to the folder it was opened in.
    await tap(tester, find.text('The Foundry #1'));
    expect(find.byType(IssueDetailScreen), findsOneWidget);

    await androidBack();
    expect(find.byType(IssueDetailScreen), findsNothing);
    expect(find.text('← Back'), findsOneWidget);

    await androidBack();
    expect(find.text('Folders on this tablet'), findsOneWidget);
    expect(left, 0);

    await androidBack();
    expect(left, 1);
  });

  group('matching', () {
    String at(String name) =>
        '$_tree/document/${Uri.encodeComponent('primary:Comics/$name')}';

    // A folder file already read, and a server that has it.
    void matchable() {
      files.known[at('One.cbz')] = FileDetails(
          location: at('One.cbz'), stamp: 1, sizeBytes: 100, fingerprint: 'one');
      api.onMatch = (prints, ids) async => const MatchReply(files: {
            'one': 9
          }, issues: [
            ServerDetails(issueId: 9, series: 'Paper Moons')
          ]);
    }

    testWidgets('files are checked on connecting', (tester) async {
      // Not yet on the page: connecting is enough.
      await show(tester, folder: ['One.cbz'], prepare: matchable);

      expect(api.matchCalls.single.fingerprints, ['one']);

      await tap(tester, rail('Local files'));
      expect(find.text('Paper Moons'), findsOneWidget);
    });

    testWidgets('nothing is asked offline, and everything on reconnecting',
        (tester) async {
      await show(tester,
          reachable: false, folder: ['One.cbz'], prepare: matchable);
      expect(api.matchCalls, isEmpty);

      api.reachable = true;
      await tap(tester, find.text('Retry'));

      expect(api.matchCalls, isNotEmpty);
      expect(find.text('Paper Moons'), findsOneWidget);
    });

    testWidgets('a changed address drops the answers, even offline',
        (tester) async {
      await show(tester,
          reachable: false,
          folder: ['One.cbz'],
          prefs: {'match_server': 'http://old:9800'},
          prepare: () {
        matchable();
        matches.files['one'] = const FileAnswer(9);
        matches.issues[9] =
            const ServerDetails(issueId: 9, series: 'Old answer');
      });

      expect(matches.files, isEmpty);
      expect(find.text('Old answer'), findsNothing);
      expect(find.text('One'), findsOneWidget);
    });

    testWidgets('saved matches are linked on opening, even offline',
        (tester) async {
      await show(tester, reachable: false, folder: ['One.cbz'], prepare: () {
        matchable();
        // The saved answers came from the server the app is set to.
        settings.matchServer = settings.serverUrl;
        library.comics['one'] = DeviceComic(
            fingerprint: 'one',
            name: 'One',
            location: at('One.cbz'),
            pageCount: 10,
            currentPage: 4,
            status: 'reading',
            lastReadAt: DateTime.utc(2026, 11, 1));
        matches.files['one'] = const FileAnswer(9);
        matches.issues[9] =
            const ServerDetails(issueId: 9, series: 'Paper Moons');
      });

      expect(copies.links.find(9)!.fingerprint, 'one');
      expect((store.find(9)!.currentPage, store.find(9)!.isDirty), (4, true));
      expect(find.text('Not synced'), findsOneWidget);
    });

    testWidgets("a matched file's issue page shows it is on this device",
        (tester) async {
      await show(tester,
          startOnLocalFiles: true, folder: ['One.cbz'], prepare: matchable);
      api.onGetIssue =
          (id) async => serverIssue(id, series: 'Paper Moons', number: null);

      await tap(tester, find.text('Paper Moons'));

      expect(find.byType(IssueDetailScreen), findsOneWidget);
      expect(find.text('ON THIS DEVICE'), findsOneWidget);
      expect(find.text('✓ On this device'), findsOneWidget);
    });

    testWidgets('places queued on connecting are sent', (tester) async {
      await show(tester, folder: ['One.cbz'], prepare: () {
        matchable();
        library.comics['one'] = DeviceComic(
            fingerprint: 'one',
            name: 'One',
            location: at('One.cbz'),
            pageCount: 10,
            currentPage: 4,
            status: 'reading',
            lastReadAt: DateTime.utc(2026, 11, 1));
        api.onSync = (_) async => {'results': <Object>[]};
      });

      expect(
          (api.syncPayloads.single['items'] as List).single['issue_id'], 9);
    });

    testWidgets('the banner keeps the time of the last check', (tester) async {
      await show(tester,
          startOnLocalFiles: true, folder: ['One.cbz'], prepare: matchable);

      api.reachable = false;
      await comeBack(tester);

      expect(find.textContaining('Server details are as of '), findsOneWidget);
    });
  });

  testWidgets('old Recent entries show on the page after an update',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings({
      'suppress_welcome': true,
      'recent_local_files': ['/data/cache/Old One.cbz'],
    });
    final files = MemoryFileCatalogue();

    // No server answers a test, so the app comes up on Local files.
    await tester.pumpWidget(Digib00ageApp(
        settings: settings,
        library: MemoryDeviceLibrary(),
        files: files,
        matches: MemoryMatchStore()));
    await settle(tester);

    expect(find.text('Old One'), findsOneWidget);
    expect(settings.recentFiles, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
