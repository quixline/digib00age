// Update notices on the tablet (v2.14 Item 13): the app asks its own server and
// compares versions; the Google Play build (--dart-define=PLAY_BUILD=true)
// has none of it.
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/app_version.dart';
import 'package:digib00age/services/update_notice.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

const _page = 'https://github.com/quixline/digib00age/releases/tag/v9.9.9';

void main() {
  group('versions', () {
    test('are compared number by number, not as text', () {
      expect(compareVersions('1.10.0', '1.9.0')! > 0, isTrue);
      expect(compareVersions('1.2.0', '1.2.1')! < 0, isTrue);
      expect(compareVersions('1.2.0', '1.2.0'), 0);
      expect(compareVersions('1.2', '1.2.0'), isNull);
      expect(compareVersions('1.2.0-beta', '1.2.0'), isNull);
    });

    test('a newer one is told, the same or older is not', () {
      final told = newerThan({'version': '1.2.0', 'url': _page}, '1.1.0');
      expect(told!.version, '1.2.0');
      expect(told.url, _page);
      expect(newerThan({'version': '1.1.0', 'url': _page}, '1.1.0'), isNull);
      expect(newerThan({'version': '1.0.0', 'url': _page}, '1.1.0'), isNull);
    });

    test('nothing told, or something unusable, is no news and never an error', () {
      for (final told in [
        null,
        'x',
        <String, Object?>{},
        {'version': 5, 'url': _page},
        {'version': '1.2.0'},
        {'version': 'soon', 'url': _page},
      ]) {
        expect(newerThan(told, '1.1.0'), isNull, reason: '$told');
      }
    });

    test('only this project\'s GitHub release pages are ever opened', () {
      expect(safeReleaseUrl(_page), _page);
      expect(safeReleaseUrl(releasesPage), releasesPage);
      expect(safeReleaseUrl('https://evil.example/releases'), releasesPage);
      expect(safeReleaseUrl('https://github.com/quixline/digib00age-evil/releases'),
          releasesPage);
      expect(safeReleaseUrl('intent://x#Intent;end'), releasesPage);
    });
  });

  group('Settings > About', () {
    Future<void> show(WidgetTester tester, {required String? server, required http.Client client}) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settings = await loadSettings({'server_url': ?server});
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          theme: buildDarkTheme(),
          home: SettingsScreen(settings: settings, api: ApiService(settings.serverUrl)),
        ));
        await tester.pumpAndSettle();
      }, () => client);
    }

    MockClient server(Object? android, {int code = 200, List<String>? asked}) =>
        MockClient((request) async {
          asked?.add(request.url.path);
          if (request.url.path == '/api/updates') {
            return http.Response(
                '{"server":null,"android":${android == null ? 'null' : '{"version":"$android","url":"$_page"}'},"desktop_reader":null}',
                code);
          }
          return http.Response('{"status":"ok"}', 200);
        });

    testWidgets('a newer version told by the server shows as a row with its number',
        (tester) async {
      await show(tester, server: 'http://quixy:9800', client: server('9.9.9'));

      if (kPlayBuild) {
        expect(find.textContaining('is available'), findsNothing);
        return;
      }
      expect(find.text('Version 9.9.9 is available'), findsOneWidget);
      expect(find.text('You have $appVersion'), findsOneWidget);
    });

    testWidgets('the same version shows no notice', (tester) async {
      await show(tester, server: 'http://quixy:9800', client: server(appVersion));

      expect(find.textContaining('is available'), findsNothing);
    });

    testWidgets('a server that has not checked yet, or is too old, shows no notice and no error',
        (tester) async {
      await show(tester, server: 'http://quixy:9800', client: server(null));
      expect(find.textContaining('is available'), findsNothing);

      await show(tester, server: 'http://quixy:9800', client: server('9.9.9', code: 404));
      expect(find.textContaining('is available'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with no server nothing is asked, and Check for updates is still there',
        (tester) async {
      final asked = <String>[];
      await show(tester, server: '', client: server('9.9.9', asked: asked));

      expect(asked, isEmpty);
      expect(find.text('Check for updates'), kPlayBuild ? findsNothing : findsOneWidget);
    });

    testWidgets('Check for updates with a server says what it knows', (tester) async {
      final asked = <String>[];
      await show(tester, server: 'http://quixy:9800', client: server(null, asked: asked));
      if (kPlayBuild) return;

      await http.runWithClient(() async {
        await tester.ensureVisible(find.text('Check for updates'));
        await tester.tap(find.text('Check for updates'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }, () => server(null, asked: asked));

      expect(find.textContaining("doesn't know of a newer version"), findsOneWidget);
      expect(asked.where((p) => p == '/api/updates').length, 2); // on opening, and when pressed
    });

    testWidgets('the Play build has none of it', (tester) async {
      await show(tester, server: 'http://quixy:9800', client: server('9.9.9'));

      if (!kPlayBuild) {
        expect(find.text('Check for updates'), findsOneWidget);
        return;
      }
      expect(find.text('Check for updates'), findsNothing);
      expect(find.textContaining('is available'), findsNothing);
    });
  });
}
