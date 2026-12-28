// The Local files page (v2.8 Item 2).
import 'package:digib00age/models/comic_info.dart';
import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/screens/local_files_screen.dart';
import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_mover.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/folder_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/services/match_service.dart';
import 'package:digib00age/services/match_store.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/app_header.dart' show SearchHook;
import 'package:digib00age/widgets/folder_tile.dart';
import 'package:digib00age/widgets/local_file_card.dart';
import 'package:digib00age/widgets/local_file_panel.dart';
import 'package:digib00age/widgets/manage_folders_dialog.dart';
import 'package:digib00age/widgets/status_badge.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _link = 'content://com.android.externalstorage.documents/document/'
    'primary%3ADownload%2FComics%2FMoons.cbz';

const _tree = 'content://com.android.externalstorage.documents/tree/'
    'primary%3ADownload%2FComics';
const _scans = 'content://com.android.externalstorage.documents/tree/'
    'primary%3ADocuments%2FScans';

// The link of a file listed through a folder, by its path inside it.
String _at(String tree, String file) => '$tree/document/'
    '${Uri.encodeComponent('${Uri.decodeComponent(tree.split('/').last)}/$file')}';

// What Android lists for a folder holding these files.
List<Map<String, Object?>> _listing(String tree, List<String> files) => [
      for (final file in files)
        foundEntry(_at(tree, file), file.split('/').last,
            path: file.contains('/')
                ? file.substring(0, file.lastIndexOf('/'))
                : '',
            size: 2048),
    ];

/// Gives each location the details set for it, and none otherwise.
class _FakeReader extends FileDetailsReader {
  _FakeReader(super.localCbz, super.files);

  final found = <String, FileDetails>{};
  final asked = <String>[];
  /// Why each file given no details can't be read; none means the app couldn't
  /// tell yet.
  final reasons = <String, UnreadableReason>{};

  @override
  UnreadableReason? unreadableReason(String location) => reasons[location];

  @override
  Future<FileDetails?> read(String location, {int? stamp, int? size}) async {
    asked.add(location);
    final details = found[location];
    if (details != null) await files.saveDetails(details);
    return details;
  }
}

class _Page {
  final opened = <int>[];
  var retries = 0;
  late final FakeApi api;
  final read = <LocalFile>[];
  final localIssues = <LocalFile>[];
  var picks = 0;
  final online = ValueNotifier(true);
  final refresh = ValueNotifier(0);
  late final MemoryFileCatalogue files;
  late final MemoryDeviceLibrary library;
  late final DownloadService downloads;
  late final SyncStore store;
  late final _FakeReader reader;
  late final FakeDeviceChannel android;
  late final FolderService folders;
  late final MatchedCopies copies;
  final matches = MemoryMatchStore();
  final mover = FakeMover();
  DateTime? asOf;
}

void main() {
  Future<_Page> show(
    WidgetTester tester, {
    List<int> downloaded = const [],
    List<(String, String)> openedFiles = const [],
    List<FileDetails> details = const [],
    bool online = true,
    bool canPick = true,
    bool folderSupport = true,
    Map<String, List<String>> folders = const {},
    void Function(_Page page)? prepare,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings({
      'downloaded_issues': [for (final id in downloaded) manifestEntry(id)],
    });
    final api = FakeApi();
    final io = FakeDescriptors();
    final page = _Page();
    page.android = FakeDeviceChannel(io);
    api.onGetIssue = (id) async => serverIssue(id);
    page.api = api;
    final localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    page
      ..files = MemoryFileCatalogue()
      ..library = MemoryDeviceLibrary()
      ..downloads = DownloadService(api, settings, localCbz)
      ..store = SyncStore(settings.prefs)
      ..online.value = online;
    page.reader = _FakeReader(localCbz, page.files);
    var added = 0;
    for (final (location, name) in openedFiles) {
      await page.files.addOpened(OpenedFile(
          location: location,
          name: name,
          addedAt: DateTime.utc(2026, 1, ++added)));
    }
    for (final d in details) {
      await page.files.saveDetails(d);
    }
    page.folders = FolderService(
        DeviceFolders(onAndroid: folderSupport), page.files);
    for (final MapEntry(key: tree, value: names) in folders.entries) {
      final listing = _listing(tree, names);
      page.android.folders[tree] = listing;
      await page.files.addFolder(AddedFolder(
          tree: tree, name: 'Folder', addedAt: DateTime.utc(2026, 1, ++added)));
      await page.files.replaceFolderFiles(tree, [
        for (final f in listing)
          FoundFile(
              location: f['uri'] as String,
              name: f['name'] as String,
              path: f['path'] as String,
              size: f['size'] as int,
              modified: f['modified'] as int),
      ]);
    }
    // The saved answers came from the server the app is set to.
    settings.matchServer = settings.serverUrl;
    prepare?.call(page);
    final copies = MatchedCopies(
      api: api,
      settings: settings,
      syncStore: page.store,
      downloads: page.downloads,
      library: page.library,
      files: page.files,
      matches: page.matches,
    );
    page.copies = copies;
    final hook = SearchHook();
    final service = LocalFilesService(
      folders: page.folders,
      settings: settings,
      downloads: page.downloads,
      syncStore: page.store,
      library: page.library,
      files: page.files,
      localCbz: localCbz,
      matches: page.matches,
    );

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        // The header's search button, as the shell draws it.
        body: Column(children: [
          IconButton(
              tooltip: 'Search',
              icon: const Icon(Icons.search),
              onPressed: () => hook.open?.call()),
          Expanded(child: LocalFilesScreen(
          folders: page.folders,
          service: service,
          matcher: MatchService(
            copies: copies,
            api: api,
            settings: settings,
            downloads: page.downloads,
            syncStore: page.store,
            local: service,
            matches: page.matches,
          ),
          detailsAsOf: () => page.asOf,
          details: page.reader,
          online: page.online,
          sync: SyncService(api, page.store, settings, page.downloads,
              copies: copies),
          refresh: page.refresh,
          onOpenIssue: page.opened.add,
          onRead: page.read.add,
          onAddFile: canPick ? () => page.picks++ : null,
          searchHook: hook,
          onRetry: () => page.retries++,
          mover: page.mover,
          onOpenLocalIssue: (file) async => page.localIssues.add(file),
        )),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    return page;
  }

  const moons = FileDetails(
      location: _link, fingerprint: 'abc', pageCount: 10, sizeBytes: 2048);

  Finder card(String title) => find.ancestor(
      of: find.text(title), matching: find.byType(LocalFileCard));

  LocalStatus badgeOn(WidgetTester tester, String title) => tester
      .widget<StatusBadge>(find.descendant(
          of: card(title), matching: find.byType(StatusBadge)))
      .status;

  // A pill's words also appear in the panel, so look for the pill itself.
  Future<void> choose(WidgetTester tester, LocalFilter filter) async {
    await tester.tap(find.byKey(ValueKey(filter)));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  testWidgets('shows a card per file with its badge, title and location',
      (tester) async {
    await show(tester,
        downloaded: [7], openedFiles: [(_link, 'Moons.cbz')]);

    expect(find.text('LOCAL FILES'), findsOneWidget);
    expect(find.text('2 Files'), findsOneWidget);
    expect(find.byType(LocalFileCard), findsNWidgets(2));
    expect(badgeOn(tester, 'The Foundry #1'), LocalStatus.serverAndDevice);
    expect(badgeOn(tester, 'Moons'), LocalStatus.notChecked);
    expect(find.text('Moons.cbz'), findsOneWidget);
    expect(find.text('The Foundry 1.cbz'), findsOneWidget);
    expect(find.text('Download/Comics'), findsOneWidget);
    expect(find.text('In app'), findsOneWidget);
  });

  testWidgets('choosing a pill filters the cards and the count',
      (tester) async {
    await show(tester,
        downloaded: [7], openedFiles: [(_link, 'Moons.cbz')]);

    await choose(tester, LocalFilter.notChecked);

    expect(find.text('1 File'), findsOneWidget);
    expect(find.text('Moons'), findsOneWidget);
    expect(find.text('The Foundry #1'), findsNothing);

    await choose(tester, LocalFilter.all);
    expect(find.text('2 Files'), findsOneWidget);
  });

  testWidgets('Not checked yet with nothing waiting says so', (tester) async {
    await show(tester, downloaded: [7]);

    await choose(tester, LocalFilter.notChecked);
    expect(find.text('Nothing waiting. Every file has been checked.'),
        findsOneWidget);

    await choose(tester, LocalFilter.deviceOnly);
    expect(find.text('No files match this filter.'), findsOneWidget);
    expect(find.text('0 Files'), findsOneWidget);
  });

  testWidgets('Server + Device opens the issue while online, the panel offline',
      (tester) async {
    final page = await show(tester, downloaded: [7]);

    await tap(tester, find.text('The Foundry #1'));
    expect(page.opened, [7]);
    expect(find.byType(LocalFilePanel), findsNothing);

    page.online.value = false;
    await tap(tester, find.text('The Foundry #1'));
    expect(page.opened, [7]);
    expect(find.byType(LocalFilePanel), findsOneWidget);
  });

  testWidgets('an issue the server cannot give opens the panel',
      (tester) async {
    final page = await show(tester,
        downloaded: [7],
        prepare: (page) =>
            page.api.onGetIssue = (_) async => throw Exception('gone'));

    await tap(tester, find.text('The Foundry #1'));

    expect(page.opened, isEmpty);
    expect(find.byType(LocalFilePanel), findsOneWidget);
  });

  group('matched files', () {
    const paper = ServerDetails(
      issueId: 9,
      series: 'Paper Moons',
      number: '2',
      publisher: 'Tidewater',
      year: 2024,
      favorite: true,
      rating: 4,
      queued: true,
      flagged: true,
    );

    // A file in a folder, read and matched to [paper].
    Future<_Page> matched(
      WidgetTester tester, {
      ServerDetails issue = paper,
      bool online = true,
    }) =>
        show(tester, online: online, folders: {
          _tree: ['Moons.cbz']
        }, details: [
          FileDetails(
              location: _at(_tree, 'Moons.cbz'),
              fingerprint: 'abc',
              stamp: 1,
              pageCount: 10,
              sizeBytes: 2048),
        ], prepare: (page) {
          page.matches.files['abc'] = FileAnswer(issue.issueId);
          page.matches.issues[issue.issueId] = issue;
          page.asOf = DateTime(2026, 11, 28, 18, 40);
        });

    Finder inPanel(String words) => find.descendant(
        of: find.byType(LocalFilePanel), matching: find.text(words));

    testWidgets('a matched favourite shows its mark, in grid and list',
        (tester) async {
      await matched(tester);

      expect(badgeOn(tester, 'Paper Moons #2'), LocalStatus.serverAndDevice);
      expect(
          find.descendant(
              of: card('Paper Moons #2'),
              matching: find.bySemanticsLabel('Favourite')),
          findsOneWidget);

      await tap(tester, find.byTooltip('List view'));

      expect(
          find.descendant(
              of: find.byType(LocalFileRow),
              matching: find.bySemanticsLabel('Favourite')),
          findsOneWidget);
    });

    testWidgets('one that is not a favourite has no mark', (tester) async {
      await matched(tester,
          issue: const ServerDetails(issueId: 9, series: 'Paper Moons'));

      expect(find.bySemanticsLabel('Favourite'), findsNothing);
    });

    testWidgets('a matched file not yet linked opens the panel',
        (tester) async {
      final page = await matched(tester);

      await tap(tester, find.text('Paper Moons #2'));

      expect(page.opened, isEmpty);
      expect(page.api.issueCalls, isEmpty);
      expect(find.byType(LocalFilePanel), findsOneWidget);
      await tap(tester, find.text('Start reading'));
      expect(page.read.single.location, _at(_tree, 'Moons.cbz'));
    });

    // The same file, linked to its issue, on a server that agrees.
    Future<_Page> linked(WidgetTester tester,
        {bool online = true, bool agrees = true}) async {
      final page = await matched(tester, online: online);
      page.copies.links.put(const MatchedIssue(
          issueId: 9,
          fingerprint: 'abc',
          series: 'Paper Moons',
          number: '2'));
      page.api.onMatch = (prints, ids) async => agrees
          ? const MatchReply(files: {'abc': 9}, issues: [paper])
          : const MatchReply();
      page.api.onGetIssue = (id) async =>
          serverIssue(id, series: 'Paper Moons', number: '2');
      page.api.onSync = (_) async => {'results': <Object>[]};
      page.refresh.value++;
      await tester.pumpAndSettle();
      return page;
    }

    testWidgets('tapping a linked file online opens the issue page',
        (tester) async {
      final page = await linked(tester);

      await tap(tester, find.text('Paper Moons #2'));

      expect(page.opened, [9]);
      expect(find.byType(LocalFilePanel), findsNothing);
    });

    testWidgets('offline it opens the panel', (tester) async {
      final page = await linked(tester, online: false);

      await tap(tester, find.text('Paper Moons #2'));

      expect(page.opened, isEmpty);
      expect(find.byType(LocalFilePanel), findsOneWidget);
    });

    testWidgets('a file the server no longer agrees about opens the panel',
        (tester) async {
      final page = await linked(tester, agrees: false);

      await tap(tester, find.text('Paper Moons #2'));

      expect(page.opened, isEmpty);
      expect(find.byType(LocalFilePanel), findsOneWidget);
    });

    testWidgets('marking offline queues progress', (tester) async {
      final page = await linked(tester, online: false);
      page.api.onMatch = null;

      await tap(tester, find.text('Paper Moons #2'));
      await tap(tester, find.text('Mark as read'));

      final record = page.store.find(9)!;
      expect((record.status, record.isDirty), ('read', true));
      expect(find.text('Not synced'), findsOneWidget);
    });

    testWidgets('its panel shows the server details', (tester) async {
      await matched(tester);

      await tap(tester, find.text('Paper Moons #2'));

      for (final words in [
        'FROM YOUR SERVER',
        'Favourite',
        '★ Yes',
        'Your rating',
        '★★★★☆',
        'Reading queue',
        'Queued',
        'Publisher · year',
        'Tidewater · 2024',
        'As of 28 Nov, 18:40.',
        'Moons.cbz',
      ]) {
        expect(inPanel(words), findsOneWidget, reason: words);
      }
      expect(find.textContaining('View only'), findsNothing);
      expect(find.textContaining('review'), findsNothing);
    });

    testWidgets('what the server does not know says so or is left out',
        (tester) async {
      await matched(tester,
          issue: const ServerDetails(issueId: 9, series: 'Paper Moons'));

      await tap(tester, find.text('Paper Moons'));

      for (final words in ['No', 'Not rated', 'Not queued']) {
        expect(inPanel(words), findsOneWidget, reason: words);
      }
      expect(inPanel('Publisher · year'), findsNothing);
    });

    testWidgets('offline the panel says as of and view only', (tester) async {
      await matched(tester, online: false);

      await tap(tester, find.text('Paper Moons #2'));

      expect(inPanel('As of 28 Nov, 18:40. View only while offline.'),
          findsOneWidget);
    });

    testWidgets('a file with no match has no server box', (tester) async {
      await show(tester,
          openedFiles: [(_link, 'Moons.cbz')], details: [moons]);

      await tap(tester, find.text('Moons'));

      expect(find.text('FROM YOUR SERVER'), findsNothing);
    });

    testWidgets('the banner dates the server details', (tester) async {
      await matched(tester, online: false);

      expect(
          find.text('Server offline. Showing files on this tablet. Server '
              'details are as of 28 Nov, 18:40.'),
          findsOneWidget);
    });
  });

  group('asking the server', () {
    // A file whose details arrive while the page is up.
    Future<_Page> reading(WidgetTester tester, {bool online = true}) => show(
            tester,
            online: online,
            openedFiles: [(_link, 'Moons.cbz')],
            prepare: (page) {
          page.reader.found[_link] = moons;
          page.api.onMatch = (prints, ids) async => MatchReply(files: {
                'abc': 9
              }, issues: const [
                ServerDetails(issueId: 9, series: 'Paper Moons')
              ]);
        });

    testWidgets('newly read files are checked once, without looping',
        (tester) async {
      final page = await reading(tester);

      expect(find.text('Paper Moons'), findsOneWidget);
      expect(badgeOn(tester, 'Paper Moons'), LocalStatus.serverAndDevice);
      expect(page.api.matchCalls.single.fingerprints, ['abc']);
    });

    testWidgets('a server that can\'t answer yet is not asked over and over',
        (tester) async {
      final page = await show(tester,
          openedFiles: [(_link, 'Moons.cbz')],
          details: [moons],
          prepare: (page) => page.api.onMatch =
              (_, _) async => const MatchReply(complete: false));

      expect(page.api.matchCalls, hasLength(1));
      expect(badgeOn(tester, 'Moons'), LocalStatus.notChecked);
    });

    testWidgets('a place queued by a check is sent', (tester) async {
      final page = await show(tester,
          openedFiles: [(_link, 'Moons.cbz')], prepare: (page) {
        page.reader.found[_link] = moons;
        page.library.comics['abc'] = DeviceComic(
            fingerprint: 'abc',
            name: 'Moons',
            location: _link,
            pageCount: 10,
            currentPage: 4,
            status: 'reading',
            lastReadAt: DateTime.utc(2026, 11, 1));
        page.api.onMatch = (prints, ids) async => const MatchReply(files: {
              'abc': 9
            }, issues: [
              ServerDetails(issueId: 9, series: 'Paper Moons')
            ]);
        page.api.onSync = (_) async => {
              'results': [
                {
                  'issue_id': 9,
                  'outcome': 'client_applied',
                  'current_page': 4,
                  'status': 'reading'
                }
              ]
            };
      });

      expect(
          (page.api.syncPayloads.single['items'] as List)
              .single['current_page'],
          4);
      // The card catches up once it has gone.
      expect(find.text('Not synced'), findsNothing);
    });

    testWidgets('nothing is asked while offline', (tester) async {
      final page = await reading(tester, online: false);

      await tester.fling(find.text('Moons'), const Offset(0, 500), 1000);
      await tester.pumpAndSettle();

      expect(page.api.matchCalls, isEmpty);
    });

    testWidgets('pull to refresh checks again', (tester) async {
      final page = await reading(tester);
      page.api.matchCalls.clear();

      await tester.fling(
          find.text('Paper Moons'), const Offset(0, 500), 1000);
      await tester.pumpAndSettle();

      expect(page.api.matchCalls.single.fingerprints, ['abc']);
    });

    testWidgets('the filters follow the answers', (tester) async {
      await reading(tester);

      await choose(tester, LocalFilter.serverAndDevice);
      expect(find.text('1 File'), findsOneWidget);

      await choose(tester, LocalFilter.notChecked);
      expect(find.text('0 Files'), findsOneWidget);
    });
  });

  testWidgets('offline shows the banner with Retry', (tester) async {
    final page = await show(tester, online: false);
    const words = 'Server offline. Showing files on this tablet.';

    expect(find.text(words), findsOneWidget);
    await tap(tester, find.text('Retry'));
    expect(page.retries, 1);

    page.online.value = true;
    await tester.pumpAndSettle();
    expect(find.text(words), findsNothing);
  });

  testWidgets('a device file opens the panel with its details and actions',
      (tester) async {
    final page = await show(tester,
        openedFiles: [(_link, 'Moons.cbz')], details: [moons]);

    await tap(tester, find.text('Moons'));

    final panel = find.byType(LocalFilePanel);
    for (final words in [
      'Moons.cbz',
      'Internal storage / Download / Comics',
      '2 KB · 10 pages',
      'Mark as read',
      'Remove from list (the file is kept)',
    ]) {
      expect(find.descendant(of: panel, matching: find.text(words)),
          findsOneWidget,
          reason: words);
    }
    expect(find.text('Delete download'), findsNothing);

    await tap(tester, find.text('Start reading'));
    expect(page.read.single.location, _link);
    expect(panel, findsNothing);
  });

  group('the Issue page button (v2.18 Item 6)', () {
    testWidgets("opens a device file's own page", (tester) async {
      final page = await show(tester,
          openedFiles: [(_link, 'Moons.cbz')], details: [moons]);

      await tap(tester, find.text('Moons'));
      await tap(tester, find.text('Issue page'));

      expect(page.localIssues.single.location, _link);
      expect(page.opened, isEmpty);
    });

    testWidgets("opens a download's server page, even offline", (tester) async {
      final page = await show(tester, downloaded: [7], online: false);

      await tap(tester, find.text('The Foundry #1'));
      await tap(tester, find.text('Issue page'));

      expect(page.opened, [7]);
      expect(page.localIssues, isEmpty);
    });
  });

  group('the sort bar (v2.18 Item 7)', () {
    const ashes = 'content://com.android.externalstorage.documents/document/'
        'primary%3ADownload%2FComics%2FAshes.cbz';
    // Reading order in the grid: row by row, then along the row.
    bool before(WidgetTester tester, String a, String b) {
      final x = tester.getTopLeft(find.text(a));
      final y = tester.getTopLeft(find.text(b));
      return x.dy < y.dy || (x.dy == y.dy && x.dx < y.dx);
    }

    testWidgets('sorts the cards and filters by what their ComicInfo says',
        (tester) async {
      await show(tester, openedFiles: [
        (_link, 'Moons.cbz'),
        (ashes, 'Ashes.cbz'),
      ], details: [
        moons.withComicInfo(const ComicInfo(year: 1978, genres: ['Action'])),
        const FileDetails(location: ashes, fingerprint: 'def', pageCount: 4),
      ]);
      expect(find.text('Sort: Recently read'), findsOneWidget);
      expect(find.text('★ Favourites'), findsNothing,
          reason: 'no server is set, so there are no favourites');

      await tap(tester, find.byKey(const Key('sort-menu')));
      await tap(tester,
          find.widgetWithText(CheckedPopupMenuItem<String>, 'A–Z'));
      expect(before(tester, 'Ashes', 'Moons'), isTrue);
      await tap(tester, find.byKey(const Key('sort-direction')));
      expect(before(tester, 'Moons', 'Ashes'), isTrue);

      await tap(tester, find.byKey(const Key('year-menu')));
      await tap(tester,
          find.widgetWithText(CheckedPopupMenuItem<String>, '1978'));
      expect(find.text('1 File'), findsOneWidget);
      expect(find.text('Ashes'), findsNothing);
      expect(find.text('Year: 1978'), findsOneWidget);

      await tap(tester, find.byKey(const Key('sort-clear-all')));
      expect(find.text('2 Files'), findsOneWidget);
    });
  });

  testWidgets('deleting a download asks first, then removes the card',
      (tester) async {
    final page = await show(tester, downloaded: [7], online: false);

    await tap(tester, find.text('The Foundry #1'));
    await tap(tester, find.text('Delete download'));
    expect(find.text('Delete download?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(page.downloads.list(), hasLength(1));

    await tap(tester, find.text('The Foundry #1'));
    await tap(tester, find.text('Delete download'));
    await tap(tester, find.text('Remove'));
    // Deleting the file is real storage work, outside the test's clock.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();

    expect(page.downloads.list(), isEmpty);
    expect(find.byType(LocalFileCard), findsNothing);
  });

  testWidgets('removing a file takes its card away', (tester) async {
    final page = await show(tester, openedFiles: [(_link, 'Moons.cbz')]);

    await tap(tester, find.text('Moons'));
    await tap(tester, find.text('Remove from list (the file is kept)'));

    expect(find.byType(LocalFileCard), findsNothing);
    expect(page.files.listed, isEmpty);
    expect(page.android.argumentsOf('releaseAccess'), [_link]);
  });

  testWidgets('marking as read changes the card', (tester) async {
    final page = await show(tester,
        openedFiles: [(_link, 'Moons.cbz')], details: [moons]);
    expect(find.bySemanticsLabel('Read'), findsNothing);

    await tap(tester, find.text('Moons'));
    await tap(tester, find.text('Mark as read'));

    expect(find.bySemanticsLabel('Read'), findsOneWidget);
    expect(page.library.comics['abc']!.status, 'read');

    await tap(tester, find.text('Moons'));
    expect(find.text('Read again'), findsOneWidget);
    await tap(tester, find.text('Mark as unread'));
    expect(find.bySemanticsLabel('Read'), findsNothing);
  });

  testWidgets('a part-read download says so and can be continued',
      (tester) async {
    await show(tester,
        downloaded: [7],
        online: false,
        prepare: (page) => page.store
            .recordProgress(7, currentPage: 2, status: 'reading'));

    expect(find.bySemanticsLabel('67% Read'), findsOneWidget);
    expect(find.text('Not synced'), findsOneWidget);
    await tap(tester, find.text('The Foundry #1'));
    expect(find.text('Continue reading'), findsOneWidget);
  });

  testWidgets("a file that couldn't be read offers no mark", (tester) async {
    await show(tester, openedFiles: [(_link, 'Moons.cbz')]);

    await tap(tester, find.text('Moons'));

    expect(find.text('Start reading'), findsOneWidget);
    expect(find.text('Mark as read'), findsNothing);
  });

  testWidgets('list view shows the same files', (tester) async {
    await show(tester, downloaded: [7], openedFiles: [(_link, 'Moons.cbz')]);

    await tap(tester, find.byTooltip('List view'));

    expect(find.byType(LocalFileCard), findsNothing);
    expect(find.byType(LocalFileRow), findsNWidgets(2));
    expect(find.text('Moons'), findsOneWidget);
    expect(find.text('The Foundry #1'), findsOneWidget);

    await tap(tester, find.byTooltip('Grid view'));
    expect(find.byType(LocalFileCard), findsNWidgets(2));
  });

  testWidgets('with nothing listed, says so and offers Add file',
      (tester) async {
    final page = await show(tester);

    expect(find.text('No files on this tablet yet'), findsOneWidget);
    expect(find.text('0 Files'), findsOneWidget);

    // The one in the empty state.
    await tap(tester, find.text('Add file').last);
    expect(page.picks, 1);
  });

  testWidgets("no Add file button when the platform can't pick",
      (tester) async {
    await show(tester, canPick: false);

    expect(find.text('Add file'), findsNothing);
  });

  group('folders', () {
    final dialog = find.byType(ManageFoldersDialog);
    Finder inDialog(String words) =>
        find.descendant(of: dialog, matching: find.text(words));

    testWidgets('Manage folders lists folders with their counts',
        (tester) async {
      await show(tester, folders: {
        _tree: ['a.cbz', 'Zines/b.cbz'],
        _scans: ['c.cbz'],
      });
      expect(
          tester.getTopLeft(find.text('Manage folders')).dx,
          lessThan(tester.getTopLeft(find.text('Add file')).dx));

      await tap(tester, find.text('Manage folders'));

      for (final words in [
        'Folders on this tablet',
        'Download/Comics',
        '2 files',
        'Documents/Scans',
        '1 file',
        "Removing a folder doesn't delete any files, and your reading places "
            "are kept. The whole Download folder can't be added, only a "
            'folder inside it.',
        'Add a folder',
      ]) {
        expect(inDialog(words), findsOneWidget, reason: words);
      }
      expect(inDialog('Remove'), findsNWidgets(2));

      tester.view.physicalSize = const Size(736, 1280);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('adding from the dialog shows the new files', (tester) async {
      final page = await show(tester);
      page.android.picksFolder = {'uri': _tree, 'name': 'Comics'};
      page.android.folders[_tree] = _listing(_tree, ['Moons.cbz']);

      await tap(tester, find.text('Manage folders'));
      await tap(tester, inDialog('Add a folder'));

      expect(inDialog('1 file'), findsOneWidget);
      expect(card('Moons'), findsOneWidget);

      await tap(tester, find.byTooltip('Close'));
      expect(dialog, findsNothing);
      expect(find.text('1 File'), findsOneWidget);
    });

    testWidgets('adding an included folder says so', (tester) async {
      final page = await show(tester, folders: {
        _tree: ['a.cbz'],
      });
      page.android.picksFolder = {'uri': _tree, 'name': 'Comics'};

      await tap(tester, find.text('Manage folders'));
      expect(inDialog('That folder is already included.'), findsNothing);
      await tap(tester, inDialog('Add a folder'));

      expect(inDialog('That folder is already included.'), findsOneWidget);
      expect(page.files.added, hasLength(1));
    });

    testWidgets('removing a folder takes its files off the page',
        (tester) async {
      final page = await show(tester, folders: {
        _tree: ['a.cbz'],
      });
      expect(card('a'), findsOneWidget);

      await tap(tester, find.text('Manage folders'));
      await tap(tester, inDialog('Remove'));

      expect(card('a'), findsNothing);
      expect(inDialog('Download/Comics'), findsNothing);
      expect(page.files.added, isEmpty);
    });

    testWidgets('an unreachable folder says so', (tester) async {
      final page = await show(tester, folders: {
        _tree: ['a.cbz'],
      });
      page.android.folders.clear();
      await page.folders.scan();

      await tap(tester, find.text('Manage folders'));

      expect(inDialog("Can't be reached. Is the card in the tablet?"),
          findsOneWidget);
      expect(inDialog('1 file'), findsNothing);
      expect(inDialog('Remove'), findsOneWidget);
    });

    testWidgets('a CBR is "Checking…" until the app has tried it (v2.9 Item 5)',
        (tester) async {
      final page = await show(tester, folders: {
        _tree: ['Ledger.cbr'],
      });

      // The app can't tell why yet, so the card says it is still looking.
      expect(find.descendant(
              of: card('Ledger'), matching: find.text('Checking…')),
          findsOneWidget);
      expect(find.descendant(
              of: card('Ledger'), matching: find.byType(StatusBadge)),
          findsNothing);
      // It was tried, as a CBZ is, and gave no details.
      expect(page.reader.asked, [_at(_tree, 'Ledger.cbr')]);
      expect(find.text('CBR not supported yet'), findsNothing);

      await tap(tester, find.text('Ledger'));

      final panel = find.byType(LocalFilePanel);
      expect(find.descendant(of: panel, matching: find.text('Checking…')),
          findsOneWidget);
      expect(
          find.descendant(
              of: panel,
              matching: find.text('The app is still reading this file.')),
          findsOneWidget);
      expect(find.descendant(of: panel, matching: find.text('Start reading')),
          findsNothing);
    });

    testWidgets("a CBR that can't be read gives its reason on the card, the "
        'row and the panel, with no reading', (tester) async {
      await show(tester, folders: {
        _tree: ['Ledger.cbr'],
      }, prepare: (page) {
        page.reader.reasons[_at(_tree, 'Ledger.cbr')] =
            UnreadableReason.passwordProtected;
      });

      expect(find.descendant(
              of: card('Ledger'), matching: find.text('Password-protected')),
          findsOneWidget);
      expect(find.text('Checking…'), findsNothing);
      expect(find.descendant(
              of: card('Ledger'), matching: find.byType(StatusBadge)),
          findsNothing);

      await tap(tester, find.byTooltip('List view'));
      expect(find.text('Password-protected'), findsOneWidget);
      expect(find.text('Unread'), findsNothing);

      await tap(tester, find.text('Ledger'));
      final panel = find.byType(LocalFilePanel);
      for (final words in [
        'Ledger.cbr',
        'Internal storage / Download / Comics',
        '2 KB',
        'Password-protected',
        "This comic is locked with a password, which the app can't use.",
      ]) {
        expect(find.descendant(of: panel, matching: find.text(words)),
            findsOneWidget,
            reason: words);
      }
      for (final words in [
        'Start reading',
        'Mark as read',
        'Unread',
        'Remove from list (the file is kept)',
        "CBR isn't supported yet",
        "Support is coming. For now this file can't be opened.",
        'Convert it to CBZ on your server with Convert Archives.',
      ]) {
        expect(find.descendant(of: panel, matching: find.text(words)),
            findsNothing,
            reason: words);
      }
    });

    testWidgets('a reason conversion can fix carries the hint in the panel',
        (tester) async {
      await show(tester, folders: {
        _tree: ['Ledger.cbr'],
      }, prepare: (page) {
        page.reader.reasons[_at(_tree, 'Ledger.cbr')] =
            UnreadableReason.solidRar4;
      });

      await tap(tester, find.text('Ledger'));

      final panel = find.byType(LocalFilePanel);
      for (final words in [
        'Old RAR format',
        "This CBR uses an old kind of RAR (solid RAR4) that can't be opened a "
            'page at a time.',
        'Convert it to CBZ on your server with Convert Archives.',
      ]) {
        expect(find.descendant(of: panel, matching: find.text(words)),
            findsOneWidget,
            reason: words);
      }
    });

    testWidgets('a CBR the app can read is a card that opens for reading '
        '(v2.9 Item 4)', (tester) async {
      await show(tester, folders: {
        _tree: ['Ledger.cbr'],
      }, details: [
        FileDetails(
            location: _at(_tree, 'Ledger.cbr'),
            fingerprint: 'led',
            stamp: 1,
            pageCount: 10,
            sizeBytes: 2048),
      ]);

      expect(find.text('CBR not supported yet'), findsNothing);
      expect(find.text('Checking…'), findsNothing);
      expect(find.descendant(
              of: card('Ledger'), matching: find.byType(StatusBadge)),
          findsOneWidget);

      await tap(tester, find.text('Ledger'));

      expect(find.text('Start reading'), findsOneWidget);
      expect(find.text("CBR isn't supported yet"), findsNothing);
    });

    testWidgets("a folder file's panel explains how to remove it",
        (tester) async {
      await show(tester, folders: {
        _tree: ['a.cbz'],
      });

      await tap(tester, find.text('a'));

      expect(
          find.text('This file is in a folder you added. To take it off the '
              'list, remove that folder in Manage folders.'),
          findsOneWidget);
      expect(find.text('Start reading'), findsOneWidget);
      expect(find.text('Remove from list (the file is kept)'), findsNothing);
    });

    testWidgets('the empty state offers Add a folder', (tester) async {
      final page = await show(tester);

      expect(
          find.text('Add a folder of comics. digib00age reads them where they '
              'are, so nothing is copied. Comics you download from your server '
              'appear here too.'),
          findsOneWidget);
      expect(
          find.text("Android doesn't allow the whole Download folder to be "
              'added. Choose a folder inside it, such as Download/Comics.'),
          findsOneWidget);
      // Add a folder comes first.
      expect(tester.getTopLeft(find.text('Add a folder')).dx,
          lessThan(tester.getTopLeft(find.text('Add file').last).dx));

      page.android.picksFolder = {'uri': _tree, 'name': 'Comics'};
      page.android.folders[_tree] = _listing(_tree, ['Moons.cbz']);
      await tap(tester, find.text('Add a folder'));

      expect(card('Moons'), findsOneWidget);
    });

    testWidgets('adding from the empty state an included folder says so',
        (tester) async {
      final page = await show(tester, folders: {_tree: []});
      page.android.picksFolder = {'uri': _tree, 'name': 'Comics'};

      await tap(tester, find.text('Add a folder'));

      expect(find.text('That folder is already included.'), findsOneWidget);
    });

    testWidgets('no folder buttons where unsupported', (tester) async {
      await show(tester, folderSupport: false, canPick: false);

      expect(find.text('Manage folders'), findsNothing);
      expect(find.text('Add a folder'), findsNothing);
      expect(find.byTooltip('Folder view'), findsNothing);
      expect(
          find.text('Add a comic from this tablet, or download one from your '
              'server, and it appears here.'),
          findsOneWidget);
    });
  });

  group('folder view', () {
    Finder tile(String name) => find.ancestor(
        of: find.descendant(
            of: find.byType(FolderTile), matching: find.text(name)),
        matching: find.byType(FolderTile));

    // What a tile says about its folder.
    Finder holds(String name, String words) =>
        find.descendant(of: tile(name), matching: find.text(words));

    String crumb(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('crumb'))).data!;

    List<String> cards(WidgetTester tester) => [
          for (final c in tester
              .widgetList<LocalFileCard>(find.byType(LocalFileCard)))
            c.file.title,
        ];

    Future<_Page> showFolders(WidgetTester tester) async {
      final page = await show(
        tester,
        downloaded: [7],
        openedFiles: [(_link, 'Loose.cbz')],
        folders: {
          _tree: ['Top.cbz', 'Zines/Z.cbz', 'Zines/Old/O.cbz'],
          _scans: ['s.cbz'],
        },
      );
      await tap(tester, find.byTooltip('Folder view'));
      return page;
    }

    testWidgets('the top level shows the folders and the downloads',
        (tester) async {
      await showFolders(tester);

      expect(crumb(tester), 'Folders on this tablet');
      expect(find.text('← Back'), findsNothing);
      expect(find.byType(FolderTile), findsNWidgets(3));
      expect(holds('Downloaded in app', '1 file'), findsOneWidget);
      expect(holds('Download/Comics', '1 folder · 1 file'), findsOneWidget);
      expect(holds('Documents/Scans', '1 file'), findsOneWidget);
      expect(cards(tester), ['Loose']);
      expect(find.text('6 Files'), findsOneWidget);
      // Folders come before files.
      expect(tester.getTopLeft(tile('Downloaded in app')).dx,
          lessThan(tester.getTopLeft(find.byType(LocalFileCard)).dx));

      await tap(tester, tile('Downloaded in app'));
      expect(crumb(tester), 'Downloaded in app');
      expect(cards(tester), ['The Foundry #1']);
    });

    testWidgets('opening a folder shows its subfolders and files',
        (tester) async {
      await showFolders(tester);

      await tap(tester, tile('Download/Comics'));

      expect(crumb(tester), 'Download/Comics');
      expect(find.byType(FolderTile), findsOneWidget);
      expect(holds('Zines', '1 folder · 1 file'), findsOneWidget);
      expect(cards(tester), ['Top']);

      await tap(tester, tile('Zines'));
      expect(crumb(tester), 'Download/Comics / Zines');
      expect(holds('Old', '1 file'), findsOneWidget);
      expect(cards(tester), ['Z']);

      // Search still covers everything.
      await tap(tester, find.byTooltip('Search'));
      await tester.enterText(find.byType(TextField), 'loose');
      await tester.pumpAndSettle();
      expect(find.byType(LocalFileCard), findsOneWidget);
    });

    testWidgets('Back goes up a level, and from the top leaves the page as '
        'before', (tester) async {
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
        await tester.pumpAndSettle();
      }

      await showFolders(tester);
      await tap(tester, tile('Download/Comics'));
      await tap(tester, tile('Zines'));
      await tap(tester, tile('Old'));

      await tap(tester, find.text('← Back'));
      expect(crumb(tester), 'Download/Comics / Zines');
      await androidBack();
      expect(crumb(tester), 'Download/Comics');
      await androidBack();
      expect(crumb(tester), 'Folders on this tablet');
      expect(left, 0);

      await androidBack();
      expect(left, 1);

      // In another view Back isn't taken, wherever folder view was left.
      await tap(tester, tile('Download/Comics'));
      await tap(tester, find.byTooltip('Grid view'));
      await androidBack();
      expect(left, 2);
      await tap(tester, find.byTooltip('Folder view'));
      expect(crumb(tester), 'Download/Comics');
    });

    testWidgets('a filter applies inside a folder', (tester) async {
      await showFolders(tester);
      await tap(tester, tile('Download/Comics'));

      await choose(tester, LocalFilter.serverAndDevice);

      expect(cards(tester), isEmpty);
      expect(tile('Zines'), findsOneWidget);
      // The count is the filter's total, wherever the files are.
      expect(find.text('1 File'), findsOneWidget);

      await choose(tester, LocalFilter.all);
      await tap(tester, find.text('← Back'));
      await tap(tester, tile('Downloaded in app'));
      await choose(tester, LocalFilter.notChecked);
      expect(find.text('Nothing waiting. Every file has been checked.'),
          findsOneWidget);
      expect(find.text('← Back'), findsOneWidget);
    });

    testWidgets('a folder removed while open returns to the top',
        (tester) async {
      final page = await showFolders(tester);
      await tap(tester, tile('Download/Comics'));
      await tap(tester, tile('Zines'));

      await page.folders.remove(_tree);
      page.refresh.value++;
      await tester.pumpAndSettle();

      expect(crumb(tester), 'Folders on this tablet');
      expect(tile('Download/Comics'), findsNothing);
    });

    testWidgets('a subfolder that has gone returns to the top',
        (tester) async {
      final page = await showFolders(tester);
      await tap(tester, tile('Download/Comics'));
      await tap(tester, tile('Zines'));

      page.android.folders[_tree] = _listing(_tree, ['Top.cbz']);
      await page.folders.scan();
      page.refresh.value++;
      await tester.pumpAndSettle();

      expect(crumb(tester), 'Folders on this tablet');
    });

    testWidgets('tiles fit a portrait tablet and large text', (tester) async {
      await showFolders(tester);

      tester.view.physicalSize = const Size(736, 1280);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('moving a download', () {
    Future<void> openPanel(WidgetTester tester, _Page page) =>
        tap(tester, find.text('The Foundry #1'));

    testWidgets("a download's panel offers it beside Delete download",
        (tester) async {
      final page = await show(tester, downloaded: [7], online: false);
      await openPanel(tester, page);

      expect(find.text('Move to a folder'), findsOneWidget);
      expect(tester.getCenter(find.text('Move to a folder')).dy,
          tester.getCenter(find.text('Delete download')).dy);
    });

    testWidgets("a folder's file has none", (tester) async {
      await show(tester, folders: {
        _tree: ['Moons.cbz']
      });

      await tap(tester, find.text('Moons'));

      expect(find.byType(LocalFilePanel), findsOneWidget);
      expect(find.text('Move to a folder'), findsNothing);
    });

    testWidgets('nor does a download where folders are not supported',
        (tester) async {
      final page = await show(tester,
          downloaded: [7],
          online: false,
          prepare: (page) => page.mover.supported = false);
      await openPanel(tester, page);

      expect(find.text('Delete download'), findsOneWidget);
      expect(find.text('Move to a folder'), findsNothing);
    });

    testWidgets('afterwards the card shows the folder and waiting progress '
        'is sent', (tester) async {
      final page = await show(tester, downloaded: [7], online: false);
      page.api.onSync = (_) async => {'results': <Object>[]};
      page.mover.onMoved = (id) async {
        page.downloads.forget(id);
        final listing = _listing(_tree, ['The Foundry 1.cbz']);
        await page.files.addFolder(AddedFolder(
            tree: _tree, name: 'Comics', addedAt: DateTime.utc(2026)));
        await page.files.replaceFolderFiles(_tree, [
          for (final f in listing)
            FoundFile(
                location: f['uri'] as String,
                name: f['name'] as String,
                path: '',
                size: 2048,
                modified: 1),
        ]);
        page.store.recordProgress(7, currentPage: 2, status: 'reading');
      };
      await openPanel(tester, page);

      await tester.tap(find.text('Move to a folder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Moving…'), findsOneWidget);
      page.mover
          .finish((outcome: MoveOutcome.moved, folder: 'Download/Comics'));
      await tester.pumpAndSettle();

      expect(page.mover.calls, [7]);
      expect(find.text('Moved to Download/Comics'), findsOneWidget);
      expect(find.text('Download/Comics'), findsOneWidget);
      expect(find.text('In app'), findsNothing);
      expect(page.api.syncPayloads, hasLength(1));
    });
  });

  // v2.18 Item 10: the results are the page's cards, in a grid.
  testWidgets('search finds a file by name', (tester) async {
    await show(tester, downloaded: [7], openedFiles: [(_link, 'Moons.cbz')]);

    await tap(tester, find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField), 'moon');
    await tester.pumpAndSettle();

    expect(find.byType(LocalFileCard), findsOneWidget);
    expect(card('Moons'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('1 Title'), findsOneWidget);

    await tap(tester, card('Moons'));
    expect(find.byType(LocalFilePanel), findsOneWidget);
  });

  testWidgets('covers arrive after the list, and a failed one leaves its card',
      (tester) async {
    final page = await show(
      tester,
      downloaded: [7],
      openedFiles: [(_link, 'Moons.cbz')],
      prepare: (page) => page.reader.found[_link] = const FileDetails(
          location: _link,
          fingerprint: 'abc',
          pageCount: 10,
          coverPath: '/covers/abc.png'),
    );

    expect(page.reader.asked, containsAll([_link, '/nowhere/7.cbz']));
    expect(find.byType(LocalFileCard), findsNWidgets(2));
    expect(tester.widget<LocalFileCard>(card('Moons')).file.coverPath,
        '/covers/abc.png');
  });

  testWidgets('details can bring a saved place with them, which reorders',
      (tester) async {
    await show(
      tester,
      openedFiles: [('content://x/a', 'Alpha.cbz'), (_link, 'Moons.cbz')],
      prepare: (page) {
        page.reader.found[_link] = moons;
        page.library.comics['abc'] = DeviceComic(
            fingerprint: 'abc',
            name: 'Moons.cbz',
            location: _link,
            pageCount: 10,
            currentPage: 5,
            status: 'reading',
            lastReadAt: DateTime.utc(2026));
      },
    );

    expect(find.bySemanticsLabel('50% Read'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Moons')).dx,
        lessThan(tester.getTopLeft(find.text('Alpha')).dx));
  });

  testWidgets('reloads when asked', (tester) async {
    final page = await show(tester);

    await page.files.addOpened(OpenedFile(
        location: _link, name: 'Moons.cbz', addedAt: DateTime.utc(2026)));
    page.refresh.value++;
    await tester.pumpAndSettle();

    expect(find.text('Moons'), findsOneWidget);
  });

  testWidgets('fits a portrait tablet and large text', (tester) async {
    await show(tester, downloaded: [7], openedFiles: [(_link, 'Moons.cbz')]);

    tester.view.physicalSize = const Size(736, 1280);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(LocalFileCard), findsNWidgets(2));
  });
}
