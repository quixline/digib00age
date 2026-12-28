// The issue page's Add to Reading Queue button (v2.18 Item 3): it reads
// "Queued" once pressed and asks the server, as the web page does.
import 'package:digib00age/models/issue.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/screens/issue_detail_screen.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _Api extends FakeApi {
  bool queued = false;
  final queueCalls = <(int, bool)>[];
  bool refuse = false;

  @override
  Future<Issue> getIssue(int id) async => Issue.fromJson({
        'id': id,
        'series': 'The Foundry',
        'queued_for_reading': queued,
      });

  @override
  Future<void> setQueued(int issueId, bool queued) async {
    queueCalls.add((issueId, queued));
    if (refuse) throw ApiException(500, '');
  }
}

void main() {
  late _Api api;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings();
    final downloads = DownloadService(api, settings, LocalCbzService());
    final sync = SyncService(api, SyncStore(settings.prefs), settings, downloads);
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: IssueDetailScreen(
            issueId: 7, api: api, downloads: downloads, sync: sync),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  setUp(() => api = _Api());

  testWidgets('Add to Reading Queue becomes Queued and asks the server',
      (tester) async {
    await open(tester);
    expect(find.text('Add to Reading Queue'), findsOneWidget);

    await tester.tap(find.text('Add to Reading Queue'));
    await tester.pump();
    expect(find.text('Queued'), findsOneWidget);
    expect(api.queueCalls, [(7, true)]);

    await tester.tap(find.text('Queued'));
    await tester.pump();
    expect(find.text('Add to Reading Queue'), findsOneWidget);
    expect(api.queueCalls, [(7, true), (7, false)]);
  });

  testWidgets('an issue already queued shows Queued in the accent',
      (tester) async {
    api.queued = true;
    await open(tester);
    final words = tester.widget<Text>(find.text('Queued'));
    expect(words.style?.color, AppColors.dark.accentText);
  });

  testWidgets('a refused change goes back', (tester) async {
    api.refuse = true;
    await open(tester);
    await tester.tap(find.text('Add to Reading Queue'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Add to Reading Queue'), findsOneWidget);
  });
}
