import 'dart:convert';

import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:digib00age/widgets/offline_library_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  String download(int id, String series) => jsonEncode({
        'issueId': id,
        'series': series,
        'number': '1',
        'title': null,
        'localFilePath': '/nowhere/$id.cbz',
        'pageCount': 3,
        'downloadedAt': DateTime.now().toUtc().toIso8601String(),
      });

  testWidgets('lists downloads and marks only the unsynced one', (tester) async {
    final settings = await loadSettings({
      'downloaded_issues': [download(7, 'Alpha'), download(8, 'Beta')],
    });
    final api = FakeApi();
    final localCbz = LocalCbzService();
    final store = SyncStore(settings.prefs)
      ..recordProgress(7, currentPage: 1, status: 'reading');

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: OfflineLibraryView(
          settings: settings,
          localCbz: localCbz,
          downloads: DownloadService(api, settings, localCbz),
          syncService: SyncService(
              api, store, settings, DownloadService(api, settings, localCbz)),
          onRetry: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    ListTile tile(String title) => tester.widget<ListTile>(
        find.ancestor(of: find.text(title), matching: find.byType(ListTile)));
    expect((tile('Alpha #1').subtitle as Text).data, endsWith('· Not synced'));
    expect((tile('Beta #1').subtitle as Text).data, isNot(contains('Not synced')));
  });
}
