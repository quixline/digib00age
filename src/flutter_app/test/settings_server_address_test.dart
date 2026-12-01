// The server address typed in Settings is used as it will be saved: with
// "http://" and no trailing slash (BUG-070).
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

void main() {
  late SettingsService settings;
  late ApiService api;
  late List<String> asked;

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    settings = await loadSettings();
    api = ApiService(settings.serverUrl);
    asked = [];
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: SettingsScreen(settings: settings, api: api),
    ));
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
    ('192.168.0.151:9800', 'http://192.168.0.151:9800'),
    ('http://192.168.0.151:9800/', 'http://192.168.0.151:9800'),
    ('  quixy:9800//  ', 'http://quixy:9800'),
    ('https://comics.example/', 'https://comics.example'),
  ]) {
    testWidgets('"$typed" is tested as $used', (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), typed);

      await testConnection(tester);

      expect(asked, ['$used/api/ping']);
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
}
