// The diagnostic report (v2.14 Item 10), and the Copy row in Settings.
import 'dart:io';

import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/app_version.dart';
import 'package:digib00age/services/diagnostic_report.dart';
import 'package:digib00age/services/error_log.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

String report({
  bool serverSet = true,
  bool reachable = true,
  String? serverVersion = '1.1.0',
  List<String> lines = const ['2026-12-19 10:00:00 WARN  sync: Could not send 1 saved place(s)'],
  List<String> hidden = const ['http://192.168.1.10:9800'],
}) =>
    buildDiagnosticReport(
      version: '1.1.0',
      system: 'android Linux 5.10',
      dart: '3.12.2',
      screen: '1280 x 800 dp, density 2.00',
      theme: 'dark',
      readingMode: 'page',
      titlesPerPage: 25,
      serverSet: serverSet,
      serverReachable: reachable,
      serverVersion: serverVersion,
      counts: const ReportCounts(
          watchedFolders: 2,
          comicsOnDevice: 120,
          openedOnTheirOwn: 3,
          matchedToServer: 100,
          downloads: 5,
          waitingToSync: 4),
      logLines: lines,
      now: DateTime.utc(2026, 12, 19, 10, 30),
      hidden: hidden,
    );

void main() {
  test('the report says what is running, how it is set up and what is on the device', () {
    final out = report();

    for (final part in [
      'Version: 1.1.0',
      'System: android Linux 5.10',
      'Screen: 1280 x 800 dp',
      'Theme: dark',
      'Reading mode: page',
      'Server set: yes',
      'Gone offline: no',
      'Answered just now: yes',
      'Server version: 1.1.0',
      'Watched folders: 2',
      'Comics in watched folders: 120 (3 more opened on their own)',
      'Matched to the server: 100',
      'Downloaded for offline: 5',
      'Places waiting to be sent: 4',
      'Made: 2026-12-19 10:30:00 UTC',
    ]) {
      expect(out, contains(part), reason: part);
    }
  });

  test('the last log lines are in it, and an empty log says so', () {
    expect(report(), contains('WARN  sync: Could not send 1 saved place(s)'));
    expect(report(lines: const []), contains('(the log is empty)'));
  });

  test("the server's address never appears, even in a log line", () {
    final out = report(lines: const ["The server at http://192.168.1.10:9800 didn't answer."]);

    expect(out, isNot(contains('192.168.1.10')));
    expect(out, contains("The server at <server> didn't answer."));
  });

  test('no server set leaves out the questions about it; no version says unknown', () {
    expect(report(serverSet: false), isNot(contains('Answered just now')));
    expect(report(serverVersion: null), contains('Server version: unknown'));
    expect(report(reachable: false), contains('Answered just now: no'));
  });

  test('the footer says what is left out', () {
    expect(report(), contains("Not included: the server's address, the list of watched folders"));
  });

  group('Settings', () {
    late SettingsService settings;
    String? copied;

    setUp(() {
      copied = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
    });
    tearDown(() {
      ErrorLog.stop();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<void> openSettings(WidgetTester tester,
        {String? server = 'http://quixy:9800'}) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      settings = await loadSettings({'server_url': ?server});
      final api = ApiService(settings.serverUrl);
      await tester.pumpWidget(MaterialApp(
        theme: buildDarkTheme(),
        home: SettingsScreen(
          settings: settings,
          api: api,
          reportCounts: () async => const ReportCounts(downloads: 7),
        ),
      ));
    }

    testWidgets('shows the real version, not a fixed one', (tester) async {
      await openSettings(tester);

      expect(find.text('digib00age v$appVersion'), findsOneWidget);
      expect(find.text('digib00age v1.0'), findsNothing);
    });

    testWidgets('Copy diagnostic report puts the report on the clipboard and says nothing was sent',
        (tester) async {
      await openSettings(tester);

      await http.runWithClient(() async {
        await tester.ensureVisible(find.text('Copy diagnostic report'));
        await tester.tap(find.text('Copy diagnostic report'));
        await tester.pumpAndSettle();
      }, () => MockClient((request) async => http.Response('{"status":"ok","version":"1.1.0"}', 200)));

      expect(copied, isNotNull);
      expect(copied, contains('digib00age tablet app diagnostic report'));
      expect(copied, contains('Version: $appVersion'));
      expect(copied, contains('Server version: 1.1.0'));
      expect(copied, contains('Downloaded for offline: 7'));
      expect(copied, isNot(contains(settings.serverUrl)));
      expect(copied, contains('Server set: yes'));
      expect(find.textContaining('Nothing was sent anywhere'), findsOneWidget);
    });

    testWidgets("the server's host on its own is kept out too (v2.17 Item 11)",
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('digib00age_report_');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Written before the log knew the address.
      ErrorLog.start(dir);
      ErrorLog.warn('sync', 'Connection refused, address = quixy, port = 50432');
      await openSettings(tester);

      await http.runWithClient(() async {
        await tester.ensureVisible(find.text('Copy diagnostic report'));
        await tester.tap(find.text('Copy diagnostic report'));
        await tester.pumpAndSettle();
      }, () => MockClient((request) async => http.Response('{"status":"ok"}', 200)));

      expect(copied, contains('address = <server>, port = 50432'));
      expect(copied, isNot(contains('quixy')));
    });

    testWidgets('with no server set, says so and asks no one (v2.17 Item 6)',
        (tester) async {
      final asked = <Uri>[];
      await http.runWithClient(() async {
        await openSettings(tester, server: null);
        await tester.ensureVisible(find.text('Copy diagnostic report'));
        await tester.tap(find.text('Copy diagnostic report'));
        await tester.pumpAndSettle();
      }, () => MockClient((request) async {
            asked.add(request.url);
            return http.Response('{}', 200);
          }));

      expect(copied, contains('Server set: no'));
      expect(asked, isEmpty);
    });
  });
}
