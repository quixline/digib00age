// Launch routing, the welcome screen's two ways on and its "Don't show this
// again" box.
import 'package:digib00age/main.dart';
import 'package:digib00age/screens/local_files_screen.dart';
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/screens/shell_screen.dart';
import 'package:digib00age/screens/welcome_screen.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  setUp(() {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger;
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });

  Future<SettingsService> launch(WidgetTester tester,
      [Map<String, Object> prefs = const {}]) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings(prefs);
    await tester.pumpWidget(Digib00ageApp(
        settings: settings,
        library: MemoryDeviceLibrary(),
        files: MemoryFileCatalogue()));
    await tester.pumpAndSettle();
    return settings;
  }

  Future<void> tickDontShow(WidgetTester tester) async {
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
  }

  testWidgets('first launch shows only the welcome screen', (tester) async {
    await launch(tester);

    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.byType(ShellScreen, skipOffstage: false), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('suppressed welcome launches straight into the shell', (tester) async {
    await launch(tester, {'suppress_welcome': true});

    expect(find.byType(ShellScreen), findsOneWidget);
    expect(find.byType(WelcomeScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('the box is saved as soon as it is ticked', (tester) async {
    final settings = await launch(tester);

    await tickDontShow(tester);
    expect(settings.suppressWelcome, isTrue);

    await tickDontShow(tester);
    expect(settings.suppressWelcome, isFalse);
  });

  testWidgets('Browse local files opens Local files', (tester) async {
    await launch(tester);

    await tester.tap(find.text('Browse local files'));
    await tester.pumpAndSettle();

    expect(find.byType(LocalFilesScreen), findsOneWidget);
    expect(find.byType(WelcomeScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('Connect, then leaving Settings, keeps the tick and opens the shell',
      (tester) async {
    final settings = await launch(tester);
    await tickDontShow(tester);

    await tester.tap(find.text('Connect to a server'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(settings.suppressWelcome, isTrue);
    expect(find.byType(ShellScreen), findsOneWidget);
    expect(find.byType(WelcomeScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('Connect without the tick keeps the welcome screen for next time',
      (tester) async {
    final settings = await launch(tester);

    await tester.tap(find.text('Connect to a server'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(settings.suppressWelcome, isFalse);
    expect(find.byType(ShellScreen), findsOneWidget);
  });

  testWidgets('reopened welcome screen: closing it keeps the change',
      (tester) async {
    final settings = await launch(tester, {'suppress_welcome': true});
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed('/welcome');
    await tester.pumpAndSettle();

    await tickDontShow(tester); // starts ticked, so this unticks it
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(settings.suppressWelcome, isFalse);
    expect(find.byType(WelcomeScreen), findsNothing);
  });
  testWidgets('says tablet only, never phone', (tester) async {
    await launch(tester);

    expect(find.text('Tablet Reader'), findsOneWidget);
    expect(find.textContaining('Phone'), findsNothing);
    expect(find.textContaining('phone'), findsNothing);
  });

  testWidgets('the website button opens digib00age.cc', (tester) async {
    final opened = <Uri>[];
    final before = WelcomeScreen.openLink;
    WelcomeScreen.openLink = (uri) async {
      opened.add(uri);
      return true;
    };
    addTearDown(() => WelcomeScreen.openLink = before);
    await launch(tester);

    await tester.tap(find.text('digib00age.cc'));
    await tester.pump();

    expect(opened, [Uri.parse('https://digib00age.cc')]);
  });

  testWidgets('a failed link open says so', (tester) async {
    final before = WelcomeScreen.openLink;
    WelcomeScreen.openLink = (uri) async => false;
    addTearDown(() => WelcomeScreen.openLink = before);
    await launch(tester);

    await tester.tap(find.text('digib00age.cc'));
    await tester.pump();

    expect(find.text('Could not open digib00age.cc'), findsOneWidget);
  });

  testWidgets('fits a portrait tablet, a landscape tablet and a small one without overflow',
      (tester) async {
    addTearDown(tester.view.reset);
    final settings = await loadSettings();
    for (final size in const [Size(800, 1280), Size(1280, 800), Size(600, 960), Size(600, 700)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(Digib00ageApp(
          settings: settings,
          library: MemoryDeviceLibrary(),
          files: MemoryFileCatalogue()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'at $size');
      expect(find.text('Connect to a server'), findsOneWidget, reason: 'at $size');
      expect(find.text('digib00age.cc'), findsOneWidget, reason: 'at $size');
    }
  });
}
