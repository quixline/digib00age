// The notices the app owes for the library that unpacks CBRs (v2.9 Item 4):
// registered with Flutter, and shown from Settings → About.
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/licences.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the unpacking library\'s notices are registered', () async {
    registerLicences();

    final entry = await LicenseRegistry.licenses
        .firstWhere((e) => e.packages.contains(libarchivePackage));
    final text = entry.paragraphs.map((p) => p.text).join('\n');

    // The library and the wrapper that carries it to Android, then each of the
    // libraries bundled in that.
    for (final words in [
      'libarchive',
      'libarchive-android',
      'Apache License',
      'bzip2',
      'liblzma',
      'LZ4',
      'Zstandard',
      'Mbed TLS',
    ]) {
      expect(text, contains(words), reason: words);
    }
  });

  testWidgets('Settings has an Open-source licences row', (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    registerLicences();
    final settings = await loadSettings();
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(settings: settings, api: FakeApi()),
    ));
    await tester.scrollUntilVisible(find.text('Open-source licences'), 200,
        scrollable: find.byType(Scrollable).first);

    await tester.tap(find.text('Open-source licences'));
    // The page reads the notices from the asset, which takes real time.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.text(libarchivePackage), findsWidgets);
  });
}
