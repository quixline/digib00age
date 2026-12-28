// "Report a problem or send feedback" (v2.14 Item 11): the website's contact form, carrying the app, version and platform.
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/app_version.dart';
import 'package:digib00age/theme/tokens.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fakes.dart';

void main() {
  test('the link carries the app, version and platform and nothing else', () {
    final url = Uri.parse(reportProblemUrl());

    expect('${url.scheme}://${url.host}${url.path}', 'https://digib00age.cc/');
    expect(url.fragment, 'contact');
    expect(url.queryParameters, {'app': 'tablet', 'version': appVersion, 'platform': 'android'});
  });

  testWidgets('the About row is there, beside the privacy and terms links', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings();
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: SettingsScreen(settings: settings, api: ApiService(settings.serverUrl)),
    ));

    await tester.ensureVisible(find.text('Report a problem or send feedback'));

    expect(find.text('Report a problem or send feedback'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
  });
}
