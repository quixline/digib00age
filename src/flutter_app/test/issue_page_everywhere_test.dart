// An issue page for every issue (v2.18 Item 6): the server's page of a comic
// on this device is kept and shown when the server can't be reached, and a
// comic only on this device has a page of its own, from its ComicInfo.xml.
import 'package:digib00age/models/comic_info.dart';
import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/screens/issue_detail_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/issue_pages.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/local_file_panel.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Map<String, dynamic> _issueJson(int id) => {
      'id': id,
      'series': 'The Foundry',
      'number': '1',
      'title': 'Pilot',
      'format': 'Limited Series',
      'format_group': 'Series',
      'publisher': 'Rebellion',
      'year': 2016,
      'summary': 'Iron and smoke.',
      'genres': ['Science Fiction'],
      'favorites': true,
      'read_status': 'unread',
    };

class _Api extends FakeApi {
  bool reachable = true;
  final asked = <int>[];

  @override
  Future<Issue> getIssue(int id) async {
    asked.add(id);
    if (!reachable) throw const NoServerSet();
    return Issue.fromJson(_issueJson(id));
  }
}

class _Downloads extends DownloadService {
  _Downloads(_Api api, SettingsService settings)
      : super(api, settings, LocalCbzService());

  final entries = <int, DownloadedIssue>{};
  final deleted = <int>[];

  void add(int id) => entries[id] = DownloadedIssue(
        issueId: id,
        series: 'The Foundry',
        localFilePath: '/nowhere/$id.cbz',
        pageCount: 3,
        downloadedAt: DateTime.utc(2026),
      );

  @override
  DownloadedIssue? findByIssueId(int issueId) => entries[issueId];

  @override
  Future<void> delete(int issueId) async {
    deleted.add(issueId);
    entries.remove(issueId);
  }
}

LocalFile _copy({bool download = true, ServerDetails? server, ComicInfo? info, LocalStatus status = LocalStatus.serverAndDevice}) =>
    LocalFile(
      location: download ? '/app/7.cbz' : 'content://x/foundry',
      title: 'The Foundry #1',
      fileName: download ? 'The Foundry 1.cbz' : 'foundry.cbz',
      shortLocation: 'Comics',
      fullLocation: 'Comics / Dredd',
      status: status,
      issueId: download ? 7 : null,
      sizeBytes: 61 * 1024 * 1024,
      fingerprint: 'print',
      pageCount: 32,
      currentPage: 11,
      readState: 'reading',
      server: server,
      comicInfo: info,
    );

void main() {
  late _Api api;
  late _Downloads downloads;
  late SyncService sync;
  late MemoryIssuePages pages;

  setUp(() async {
    api = _Api();
    final settings = await loadSettings();
    downloads = _Downloads(api, settings);
    sync = SyncService(api, SyncStore(settings.prefs), settings, downloads);
    pages = MemoryIssuePages();
  });

  Future<void> host(WidgetTester tester, Widget Function() screen,
      {List<RouteSettings>? pushed}) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      onGenerateRoute: (s) {
        pushed?.add(s);
        return MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('reader')));
      },
      home: Scaffold(
        body: Navigator(
          onGenerateRoute: (_) =>
              MaterialPageRoute(builder: (_) => Scaffold(body: screen())),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Widget issuePage({LocalFile? copy}) => IssueDetailScreen(
        issueId: 7,
        api: api,
        downloads: downloads,
        sync: sync,
        onDevice: (_) async => copy,
        pages: pages,
      );

  group("a server issue's page", () {
    testWidgets('is kept when it is of a comic on this device', (tester) async {
      downloads.add(7);
      await host(tester, () => issuePage(copy: _copy()));
      expect(pages.kept[7]!.json['summary'], 'Iron and smoke.');
      expect(find.textContaining('Offline'), findsNothing);
    });

    testWidgets('is not kept for a comic only on the server', (tester) async {
      await host(tester, issuePage);
      expect(pages.kept, isEmpty);
    });

    testWidgets("is shown from what was kept when the server can't be asked, "
        'with the server-only buttons resting', (tester) async {
      downloads.add(7);
      await pages.keepIssuePage(7, _issueJson(7));
      api.reachable = false;
      await host(tester, () => issuePage(copy: _copy()));

      expect(find.textContaining("Offline. Your server's details as of"), findsOneWidget);
      expect(find.text('Iron and smoke.'), findsOneWidget);
      // This device's own place, not the one kept.
      expect(find.text('Continue Reading'), findsOneWidget);

      // Favourites, the queue and ratings wait for the server.
      await tester.tap(find.text('★ In Favourites'));
      await tester.tap(find.text('Add to Reading Queue'));
      await tester.pump();
      expect(find.text('★ In Favourites'), findsOneWidget);
      expect(find.text('Queued'), findsNothing);
      // No Previous / Next.
      expect(find.text('Previous'), findsNothing);
    });

    testWidgets('a download is deleted from it offline (v2.18 Item 4)', (tester) async {
      downloads.add(7);
      await pages.keepIssuePage(7, _issueJson(7));
      api.reachable = false;
      await host(tester, () => issuePage(copy: _copy()));

      await tester.ensureVisible(find.text('Delete download'));
      await tester.tap(find.text('Delete download'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(downloads.deleted, [7]);
    });

    testWidgets('a matched file with nothing kept shows what the server last '
        'said of it, and reads from this device', (tester) async {
      api.reachable = false;
      final pushed = <RouteSettings>[];
      final server = ServerDetails.fromJson({
        'issue_id': 7,
        'series': 'The Foundry',
        'number': '1',
        'publisher': 'Rebellion',
        'year': 2016,
      });
      await host(tester, () => issuePage(copy: _copy(download: false, server: server)),
          pushed: pushed);

      expect(find.text('Offline. What your server last said about this comic.'), findsOneWidget);
      expect(find.text('Rebellion · 2016'), findsOneWidget);

      await tester.tap(find.text('Continue Reading'));
      await tester.pumpAndSettle();
      expect(pushed.last.name, '/reader/local');
    });

    testWidgets('with neither, the page says it couldn’t be loaded', (tester) async {
      api.reachable = false;
      await host(tester, issuePage);
      expect(find.text('No server is set'), findsOneWidget);
    });
  });

  group("a comic only on this device", () {
    const info = ComicInfo(
      series: 'Judge Dredd',
      title: 'The Cursed Earth',
      number: '1',
      publisher: 'Rebellion',
      year: 2016,
      language: 'en',
      format: 'Limited Series',
      genres: ['Science Fiction', 'Action'],
      writer: 'Pat Mills, John Wagner',
      artist: 'Mike McMahon',
      summary: 'Across the radlands.',
      ageRating: 'Teen',
    );

    testWidgets("shows what its ComicInfo says, and no server's buttons", (tester) async {
      final read = <LocalFile>[];
      final marked = <bool>[];
      final file = _copy(download: false, info: info, status: LocalStatus.deviceOnly);
      await host(
          tester,
          () => LocalIssueScreen(
              file: file,
              onMark: (f, toRead) async {
                marked.add(toRead);
                return null;
              },
              onRead: read.add));

      expect(find.text('Judge Dredd: The Cursed Earth #1'), findsOneWidget);
      expect(find.text('#1'), findsOneWidget);
      expect(find.text('Limited Series'), findsOneWidget);
      expect(find.text('Rebellion · 2016 · English'), findsOneWidget);
      expect(find.text('Science Fiction'), findsOneWidget);
      expect(find.text('Across the radlands.'), findsOneWidget);
      expect(find.text('Mike McMahon'), findsOneWidget);
      expect(find.text('Rated: Teen · 32 pages'), findsOneWidget);
      expect(find.text('Comics / Dredd · 61 MB · Device only'), findsOneWidget);
      expect(find.textContaining("This comic isn't in your server library"), findsOneWidget);
      expect(find.textContaining('Favourites'), findsOneWidget, reason: 'only in the note');
      expect(find.text('Add to Reading Queue'), findsNothing);

      await tester.tap(find.text('Continue Reading'));
      expect(read.single.location, 'content://x/foundry');
      await tester.tap(find.text('Mark as Read'));
      await tester.pump();
      expect(marked, [true]);
    });

    testWidgets('without a ComicInfo, its name and page count', (tester) async {
      await host(
          tester,
          () => LocalIssueScreen(
              file: _copy(download: false, status: LocalStatus.deviceOnly),
              onMark: (_, _) async => null,
              onRead: (_) {}));

      expect(find.text('The Foundry #1'), findsOneWidget);
      expect(find.text('32 pages'), findsOneWidget);
      expect(find.text('Summary'), findsNothing);
      expect(find.text('Credits'), findsNothing);
    });
  });

  testWidgets('the side bar has an Issue page button for a comic that can be read',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    LocalFileAction? chosen;
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showLocalFilePanel(
                context, _copy(download: false, status: LocalStatus.deviceOnly),
                online: false),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final read = tester.getTopLeft(find.text('Continue reading'));
    final page = tester.getTopLeft(find.text('Issue page'));
    expect(page.dy, greaterThan(read.dy), reason: 'under the read button');
    await tester.tap(find.text('Issue page'));
    await tester.pumpAndSettle();
    expect(chosen, LocalFileAction.issuePage);
  });
}
