// Go offline (v2.18 Item 5): kept until Go online is pressed, and while it's
// set nothing is asked of the server, as with no server set.
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/server_images.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

void main() {
  tearDown(() => serverImagesOffline = false);

  group('the server is not asked', () {
    test('an offline service has no server and pings nobody', () async {
      final asked = <Uri>[];
      final api = ApiService('http://quixy:9800', offline: true);
      expect(api.hasServer, isFalse);
      await http.runWithClient(() async {
        expect(await api.checkConnection(), isFalse);
        expect((await api.pingDetails()).reachable, isFalse);
        expect(await api.androidUpdate(), isNull);
        await expectLater(api.getLibrary(), throwsA(isA<NoServerSet>()));
      }, () => MockClient((r) async {
            asked.add(r.url);
            return http.Response('', 200);
          }));
      expect(asked, isEmpty);
      // The address is kept, for when it goes back online.
      expect(api.baseUrl, 'http://quixy:9800');
      api.offline = false;
      expect(api.hasServer, isTrue);
    });

    test("no server picture is fetched while offline", () async {
      ApiService('http://quixy:9800', offline: true);
      expect(serverImagesOffline, isTrue);
      final asked = <Uri>[];
      final service = CappedFileService(1024,
          client: MockClient((r) async {
            asked.add(r.url);
            return http.Response('', 200);
          }));
      await expectLater(service.get('http://quixy:9800/api/cover/1'),
          throwsA(isA<ServerOffline>()));
      expect(asked, isEmpty);
    });

    test('a service made to test an address leaves the pictures off',
        () async {
      ApiService('http://quixy:9800', offline: true);
      ApiService('http://other:9800');
      expect(serverImagesOffline, isTrue);
    });

    test('going online fetches pictures again', () {
      final api = ApiService('http://quixy:9800', offline: true);
      api.offline = false;
      expect(serverImagesOffline, isFalse);
    });
  });

  group('Settings', () {
    late SettingsService settings;
    late ApiService api;

    Future<void> show(WidgetTester tester,
        [Map<String, Object> values = const {}]) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      settings = await loadSettings(values);
      api = ApiService(settings.serverUrl, offline: settings.offline);
      await tester.pumpWidget(MaterialApp(
        theme: buildDarkTheme(),
        home: SettingsScreen(settings: settings, api: api),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('Go offline takes effect at once and is kept', (tester) async {
      await show(tester, {'server_url': 'http://quixy:9800'});
      expect(find.byType(OfflineNotice), findsNothing);

      await tester.tap(find.text('Go offline'));
      await tester.pumpAndSettle();

      expect(settings.offline, isTrue);
      expect(api.hasServer, isFalse);
      expect(find.byType(OfflineNotice), findsOneWidget);
      expect(find.text('Go online'), findsOneWidget);
      expect(find.text('Go offline'), findsNothing);
      // Kept for the next start.
      expect((await SettingsService.load()).offline, isTrue);
    });

    testWidgets('Go online undoes it', (tester) async {
      await show(tester, {'server_url': 'http://quixy:9800', 'go_offline': true});
      expect(find.byType(OfflineNotice), findsOneWidget);

      await tester.tap(find.text('Go online'));
      await tester.pumpAndSettle();

      expect(settings.offline, isFalse);
      expect(api.hasServer, isTrue);
      expect(find.byType(OfflineNotice), findsNothing);
      expect(find.text('Go offline'), findsOneWidget);
    });

    testWidgets('with no server set, neither button shows', (tester) async {
      await show(tester);
      expect(find.text('Go offline'), findsNothing);
      expect(find.text('Go online'), findsNothing);
    });

    testWidgets('Test connection still works while offline', (tester) async {
      await show(tester, {'server_url': 'http://quixy:9800', 'go_offline': true});
      final asked = <String>[];
      await http.runWithClient(() async {
        await tester.tap(find.text('Test connection'));
        await tester.pumpAndSettle();
      }, () => MockClient((r) async {
            asked.add(r.url.toString());
            return http.Response('', 200);
          }));
      expect(asked, ['http://quixy:9800/api/ping']);
      expect(find.text('Connected successfully'), findsOneWidget);
      // Testing doesn't go online.
      expect(settings.offline, isTrue);
      expect(serverImagesOffline, isTrue);
    });

    testWidgets('Check for updates says it has gone offline', (tester) async {
      await show(tester, {'server_url': 'http://quixy:9800', 'go_offline': true});
      await tester.scrollUntilVisible(find.text('Check for updates'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Check for updates'));
      await tester.pump();
      expect(find.textContaining('You have gone offline'), findsOneWidget);
    });
  });
}
