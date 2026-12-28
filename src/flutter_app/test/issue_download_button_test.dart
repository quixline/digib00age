// The Download button on the issue page, and the series page picking up the
// change on return. DownloadService itself is covered in
// download_service_test.dart; here it is replaced so each state can be held.
import 'dart:async';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/screens/issue_detail_screen.dart';
import 'package:digib00age/screens/series_detail_screen.dart';
import 'package:digib00age/services/download_mover.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _PageApi extends FakeApi {
  String formatGroup = 'Series';
  bool favourite = false;
  bool flagged = false;
  String readStatus = 'unread';
  Map<String, dynamic> seriesIssue = {'id': 7, 'number': '1'};

  @override
  Future<Issue> getIssue(int id) async => Issue.fromJson({
        'id': id,
        'series': 'The Foundry',
        'number': '1',
        'title': 'Pilot',
        'format_group': formatGroup,
        'favorites': favourite,
        'flagged_for_review': flagged,
        'read_status': readStatus,
      });

  @override
  Future<Map<String, dynamic>> getSeriesDetail(int anchorId,
      {String? field, String? value, String? q}) async => {
        'series': 'The Foundry',
        'issues': [seriesIssue],
      };
}

class _FakeDownloads extends DownloadService {
  _FakeDownloads(_PageApi api, SettingsService settings)
      : super(api, settings, LocalCbzService());

  final entries = <int, DownloadedIssue>{};
  final calls = <(int, String, String?, String?)>[];
  // Created inside download() so it belongs to the test's fake-async zone.
  late Completer<void> gate;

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
  Future<DownloadedIssue> download(int issueId,
      {required String series, String? number, String? title}) async {
    calls.add((issueId, series, number, title));
    gate = Completer<void>();
    await gate.future;
    add(issueId);
    return entries[issueId]!;
  }

  @override
  Future<void> delete(int issueId) async => entries.remove(issueId);
}

void main() {
  late _PageApi api;
  late _FakeDownloads downloads;
  late SyncService sync;

  setUp(() async {
    api = _PageApi();
    final settings = await loadSettings();
    downloads = _FakeDownloads(api, settings);
    sync = SyncService(api, SyncStore(settings.prefs), settings, downloads);
  });

  // The screens live in a nested navigator in the app (ShellScreen), so the
  // tests host them the same way.
  Future<void> host(WidgetTester tester, Widget Function() screen,
      {Route<dynamic>? Function(RouteSettings)? routes}) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: Navigator(
          onGenerateRoute: (s) => s.name == '/' || routes == null
              ? MaterialPageRoute(builder: (_) => Scaffold(body: screen()))
              : routes(s),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  Future<void> hostIssue(WidgetTester tester,
          {Future<LocalFile?> Function(int)? onDevice, DownloadMover? mover}) =>
      host(
          tester,
          () => IssueDetailScreen(
              issueId: 7,
              api: api,
              downloads: downloads,
              sync: sync,
              onDevice: onDevice,
              mover: mover));

  // A copy of issue 7 on this device: the download if there is one, and
  // otherwise a matched file.
  LocalFile copy({required bool download}) => LocalFile(
        location: download ? '/app/7.cbz' : 'content://x/foundry',
        title: 'The Foundry #1',
        fileName: download ? 'The Foundry 1.cbz' : 'foundry.cbz',
        shortLocation: download ? 'In app' : 'Download/Comics',
        fullLocation:
            download ? 'In app' : 'Internal storage / Download / Comics',
        status: LocalStatus.serverAndDevice,
        issueId: download ? 7 : null,
        linkedIssueId: download ? null : 7,
        sizeBytes: 3 * 1024 * 1024,
      );

  testWidgets(
      'a series row has its cover full height, its marks and a side bar',
      (tester) async {
    api.seriesIssue = {
      'id': 7,
      'number': '1',
      'title': 'Pilot',
      'year': 2016,
      'page_count': 68,
      'summary': 'A lone figure drags an enormous ark through the desert. ' * 4,
      'read_status': 'reading',
      'current_page': 30,
      'favorites': true,
      'flagged_for_review': true,
    };
    await host(tester,
        () => SeriesDetailScreen(anchorId: 7, api: api, downloads: downloads, sync: sync));

    final row = tester.getRect(find.byKey(const Key('issue-row')));
    final cover = tester.getRect(find.byKey(const Key('list-cover')));
    final stripe = tester.getRect(find.byKey(const Key('row-stripe')));
    // Inside the row's frame.
    expect([cover.top, cover.bottom], [row.top + 1, row.bottom - 1]);
    expect([stripe.top, stripe.bottom], [row.top + 1, row.bottom - 1]);
    expect(cover.width, 115);
    expect(cover.left, stripe.right);
    // 30 of its 68 pages (44%), from the bottom.
    final fill = tester.getRect(find.byKey(const Key('row-stripe-fill')));
    expect(fill.bottom, stripe.bottom);
    expect(fill.height / stripe.height, closeTo(0.44, 0.001));
    expect(find.byKey(const Key('favourite-mark')), findsOneWidget);
    expect(find.byKey(const Key('flag-mark')), findsOneWidget);
    expect(find.byKey(const Key('progress-track')), findsNothing);
  });

  testWidgets("a matched file's issue page says On this device and does "
      'nothing on tap', (tester) async {
    await hostIssue(tester, onDevice: (_) async => copy(download: false));

    expect(find.text('ON THIS DEVICE'), findsOneWidget);
    expect(find.text('foundry.cbz'), findsOneWidget);
    expect(find.text('Internal storage / Download / Comics · 3 MB'),
        findsOneWidget);
    expect(find.textContaining('Move'), findsNothing);
    expect(find.text('Download'), findsNothing);

    await tester.tap(find.text('✓ On this device'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(downloads.calls, isEmpty);
  });

  testWidgets('a download says Downloaded and shows the box', (tester) async {
    downloads.add(7);
    await hostIssue(tester, onDevice: (_) async => copy(download: true));

    expect(find.text('✓ Downloaded'), findsOneWidget);
    expect(find.text('ON THIS DEVICE'), findsOneWidget);
    expect(find.text('The Foundry 1.cbz'), findsOneWidget);
    expect(find.text('In app · 3 MB'), findsOneWidget);
  });

  const note = 'Move it to a folder to see it in your file manager and keep it '
      'if the app is uninstalled. Still one copy.';

  testWidgets("a download's box offers the move, then shows the moved file",
      (tester) async {
    downloads.add(7);
    final mover = FakeMover()
      ..onMoved = (id) async => downloads.entries.remove(id);
    await hostIssue(tester,
        mover: mover,
        onDevice: (id) async =>
            copy(download: downloads.entries.containsKey(id)));
    expect(find.text(note), findsOneWidget);

    await tester.tap(find.text('Move to a folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Moving…'), findsOneWidget);

    mover.finish((outcome: MoveOutcome.moved, folder: 'Download/Comics'));
    await tester.pumpAndSettle();

    expect(mover.calls, [7]);
    expect(find.text('foundry.cbz'), findsOneWidget);
    expect(find.text('✓ On this device'), findsOneWidget);
    expect(find.text('Move to a folder'), findsNothing);
    expect(find.text(note), findsNothing);
  });

  // v2.18 Item 4: the side bar's Delete download, in the box too.
  testWidgets("a download's box has Delete download, which asks, then deletes",
      (tester) async {
    downloads.add(7);
    await hostIssue(tester,
        mover: FakeMover(),
        onDevice: (id) async =>
            downloads.entries.containsKey(id) ? copy(download: true) : null);
    expect(find.text('Move to a folder'), findsOneWidget);
    expect(
        tester.getCenter(find.text('Delete download')).dy,
        greaterThan(tester.getCenter(find.text('Move to a folder')).dy));

    await tester.tap(find.text('Delete download'));
    await tester.pumpAndSettle();
    expect(find.text('Delete download?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(downloads.entries.keys, [7]);

    await tester.tap(find.text('Delete download'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(downloads.entries, isEmpty);
    expect(find.text('ON THIS DEVICE'), findsNothing);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('Delete download shows even where folders are not supported',
      (tester) async {
    downloads.add(7);
    await hostIssue(tester,
        mover: FakeMover()..supported = false,
        onDevice: (_) async => copy(download: true));
    expect(find.text('Delete download'), findsOneWidget);
  });

  testWidgets('a matched file has no Delete download', (tester) async {
    await hostIssue(tester, onDevice: (_) async => copy(download: false));
    expect(find.text('Delete download'), findsNothing);
  });

  testWidgets('a matched file has no move', (tester) async {
    await hostIssue(tester,
        mover: FakeMover(), onDevice: (_) async => copy(download: false));

    expect(find.text('Move to a folder'), findsNothing);
    expect(find.text(note), findsNothing);
  });

  testWidgets('no move where folders are not supported', (tester) async {
    downloads.add(7);
    await hostIssue(tester,
        mover: FakeMover()..supported = false,
        onDevice: (_) async => copy(download: true));

    expect(find.text('ON THIS DEVICE'), findsOneWidget);
    expect(find.text('Move to a folder'), findsNothing);
    expect(find.text(note), findsNothing);
  });

  testWidgets('no copy, no box', (tester) async {
    await hostIssue(tester, onDevice: (_) async => null);

    expect(find.text('ON THIS DEVICE'), findsNothing);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('a new download shows its box', (tester) async {
    await hostIssue(tester,
        onDevice: (id) async => downloads.entries.containsKey(id)
            ? copy(download: true)
            : null);

    await tester.tap(find.text('Download'));
    await tester.pump();
    downloads.gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('ON THIS DEVICE'), findsOneWidget);
  });

  testWidgets("removing a download leaves a matched file's box",
      (tester) async {
    downloads.add(7);
    await hostIssue(tester,
        onDevice: (id) async =>
            copy(download: downloads.entries.containsKey(id)));

    await tester.tap(find.text('✓ Downloaded'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(find.text('foundry.cbz'), findsOneWidget);
    expect(find.text('✓ On this device'), findsOneWidget);
  });

  testWidgets('the cover carries the star, the flag and the bar',
      (tester) async {
    api
      ..favourite = true
      ..flagged = true
      ..readStatus = 'read';
    await hostIssue(tester);

    expect(find.byKey(const Key('favourite-mark')), findsOneWidget);
    expect(find.byKey(const Key('flag-mark')), findsOneWidget);
    expect(find.byKey(const Key('progress-track')), findsOneWidget);
    final words = tester.widget<Text>(find.text('★ In Favourites'));
    expect(words.style!.color, AppColors.dark.favouriteText);
  });

  testWidgets('an unread comic has a cover with nothing on it',
      (tester) async {
    await hostIssue(tester);

    expect(find.byKey(const Key('favourite-mark')), findsNothing);
    expect(find.byKey(const Key('flag-mark')), findsNothing);
    expect(find.byKey(const Key('progress-track')), findsNothing);
  });

  testWidgets('sits under Add to Favourites', (tester) async {
    await hostIssue(tester);

    expect(
      tester.getTopLeft(find.text('Download')).dy,
      greaterThan(tester.getTopLeft(find.text('★ Add to Favourites')).dy),
    );
  });

  testWidgets('Singles have the button too', (tester) async {
    api.formatGroup = 'Singles';
    await hostIssue(tester);

    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('downloads the issue, showing progress and then Downloaded',
      (tester) async {
    await hostIssue(tester);

    await tester.tap(find.text('Download'));
    await tester.pump();
    expect(find.text('Downloading…'), findsOneWidget);
    await tester.tap(find.text('Downloading…'));
    expect(downloads.calls, [(7, 'The Foundry', '1', 'Pilot')]);

    downloads.gate.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('✓ Downloaded'), findsOneWidget);
  });

  testWidgets('a failed download says why and offers Download again',
      (tester) async {
    await hostIssue(tester);

    await tester.tap(find.text('Download'));
    await tester.pump();
    downloads.gate.completeError(Exception('no space'));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Download failed: Exception: no space'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('a CBR the app can not read says why and keeps nothing',
      (tester) async {
    await hostIssue(tester);

    await tester.tap(find.text('Download'));
    await tester.pump();
    downloads.gate
        .completeError(ArchiveUnreadable(UnreadableReason.passwordProtected));
    await tester.pump();
    await tester.pump();

    expect(
        find.textContaining("Couldn't download this comic. This comic is "
            "locked with a password, which the app can't use."),
        findsOneWidget);
    expect(find.textContaining('FormatException'), findsNothing);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('removing a download can be cancelled', (tester) async {
    downloads.add(7);
    await hostIssue(tester);

    await tester.tap(find.text('✓ Downloaded'));
    await tester.pumpAndSettle();
    expect(find.text('Delete download?'), findsOneWidget);
    expect(find.text('This deletes the offline copy from this device.'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Delete download?'), findsNothing);
    expect(downloads.entries.keys, [7]);
    expect(find.text('✓ Downloaded'), findsOneWidget);
  });

  testWidgets('removing a download deletes it and stays on the page',
      (tester) async {
    downloads.add(7);
    await hostIssue(tester);

    await tester.tap(find.text('✓ Downloaded'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(downloads.entries, isEmpty);
    expect(find.byType(IssueDetailScreen), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('series page shows a download made on the issue page', (tester) async {
    await host(
      tester,
      () => SeriesDetailScreen(anchorId: 1, api: api, downloads: downloads, sync: sync),
      routes: (s) => MaterialPageRoute(
        builder: (context) => TextButton(
          onPressed: () {
            downloads.add(s.arguments as int);
            Navigator.of(context).pop();
          },
          child: const Text('download and go back'),
        ),
      ),
    );
    expect(find.byIcon(Icons.download_for_offline_outlined), findsOneWidget);

    await tester.tap(find.text('The Foundry').last); // the issue row
    await tester.pumpAndSettle();
    await tester.tap(find.text('download and go back'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.download_done), findsOneWidget);
  });

  // BUG-061: both buttons used to pop the series page and leave the dialog up.
  // The page is pushed over another one, as in the app, so a wrong pop shows.
  Future<void> openSeriesRemoveDialog(WidgetTester tester) async {
    downloads.add(7);
    await host(
      tester,
      () => Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  SeriesDetailScreen(anchorId: 1, api: api, downloads: downloads, sync: sync))),
          child: const Text('open series'),
        ),
      ),
    );
    await tester.tap(find.text('open series'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.download_done));
    await tester.pumpAndSettle();
    expect(find.text('Delete download?'), findsOneWidget);
  }

  testWidgets('series page: cancelling a removal closes only the dialog',
      (tester) async {
    await openSeriesRemoveDialog(tester);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Delete download?'), findsNothing);
    expect(find.byType(SeriesDetailScreen), findsOneWidget);
    expect(downloads.entries.keys, [7]);
  });

  testWidgets('series page: Remove deletes the download and stays on the page',
      (tester) async {
    await openSeriesRemoveDialog(tester);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(find.text('Delete download?'), findsNothing);
    expect(find.byType(SeriesDetailScreen), findsOneWidget);
    expect(downloads.entries, isEmpty);
    expect(find.byIcon(Icons.download_for_offline_outlined), findsOneWidget);
  });
}
