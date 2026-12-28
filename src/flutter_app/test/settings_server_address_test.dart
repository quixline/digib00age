// The server address typed in Settings is used as it will be saved: with
// "http://" and no trailing slash (BUG-070).
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

void main() {
  late SettingsService settings;
  late ApiService api;
  late List<String> asked;

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('settings'));
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester,
      [Map<String, Object> values = const {}]) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    settings = await loadSettings(values);
    api = ApiService(settings.serverUrl);
    asked = [];
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    SettingsScreen(settings: settings, api: api))),
            child: const Text('settings'),
          ),
        ),
      ),
    ));
    await open(tester);
  }

  // Taps Test connection against a server that answers any ping.
  Future<void> testConnection(WidgetTester tester) => http.runWithClient(
        () async {
          await tester.tap(find.text('Test connection'));
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          asked.add(request.url.toString());
          return http.Response('', 200);
        }),
      );

  for (final (typed, used) in [
    ('192.168.1.10:9800', 'http://192.168.1.10:9800'),
    ('http://192.168.1.10:9800/', 'http://192.168.1.10:9800'),
    ('  quixy:9800//  ', 'http://quixy:9800'),
    ('https://comics.example/', 'https://comics.example'),
    // A keyboard may capitalise the scheme.
    ('Http://quixy:9800', 'http://quixy:9800'),
    ('HTTPS://Comics.example/', 'https://Comics.example'),
  ]) {
    testWidgets('"$typed" is tested as $used', (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), typed);

      await testConnection(tester);

      // A request writes a host name in small letters.
      expect(asked, [Uri.parse('$used/api/ping').toString()]);
      expect(find.text('Connected successfully'), findsOneWidget);
    });

    testWidgets('"$typed" is used as $used once saved', (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), typed);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(settings.serverUrl, used);
      expect(api.baseUrl, used);
    });
  }

  for (final typed in ['', '   ', 'http://', 'HTTPS://', '/']) {
    testWidgets('saving "$typed" keeps the address there was', (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), 'quixy:9800');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      // Its message goes before the next one can show.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await open(tester);

      await tester.enterText(find.byType(TextField), typed);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(settings.serverUrl, 'http://quixy:9800');
      expect(api.baseUrl, 'http://quixy:9800');
      expect(
          find.text("Settings saved. The server address was empty, so it "
              "wasn't changed."),
          findsOneWidget);
    });
  }

  group("a streamed issue's unsent place (v2.17 Item 8)", () {
    Future<List<int>> afterSaving(WidgetTester tester, String typed) async {
      await show(tester, {'server_url': 'http://quixy:9800'});
      SyncStore(settings.prefs)
          .recordProgress(20, currentPage: 4, status: 'reading');
      await tester.enterText(find.byType(TextField), typed);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      return [
        for (final p in SyncStore(settings.prefs).dirtyItems()) p.issueId
      ];
    }

    testWidgets('is dropped when the address changes', (tester) async {
      expect(await afterSaving(tester, 'otherbox:9800'), isEmpty);
    });

    testWidgets('stays when the same address is saved again', (tester) async {
      expect(await afterSaving(tester, 'quixy:9800/'), [20]);
    });
  });

  group('plain http outside the home network (v2.17 Item 5)', () {
    const warning = "This connection isn't encrypted";

    testWidgets('is warned about as it is typed', (tester) async {
      await show(tester);

      await tester.enterText(find.byType(TextField), 'comics.example.com:9800');
      await tester.pump();
      expect(find.text(warning), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'https://comics.example.com');
      await tester.pump();
      expect(find.text(warning), findsNothing);
    });

    for (final typed in ['192.168.0.5:9800', 'quixy:9800', 'nas.local']) {
      testWidgets('"$typed" is not warned about', (tester) async {
        await show(tester);

        await tester.enterText(find.byType(TextField), typed);
        await tester.pump();

        expect(find.text(warning), findsNothing);
      });
    }

    testWidgets('is only a warning: the address is still saved', (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), '8.8.8.8:9800');
      await tester.pump();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(settings.serverUrl, 'http://8.8.8.8:9800');
    });
  });
}
