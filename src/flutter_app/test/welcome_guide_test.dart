// The comic that comes with the app (v2.10 Item 1): bundled, written out to the
// app's own storage, listed once, and opened again from Settings.
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:digib00age/screens/settings_screen.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/welcome_guide.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late SqliteDeviceLibrary files;
  late WelcomeGuide guide;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('digib00age_guide_');
    files = SqliteDeviceLibrary(
        factory: databaseFactoryFfi, path: p.join(dir.path, 'device.db'));
    guide = WelcomeGuide(folder: () async => Directory(p.join(dir.path, 'g')));
  });

  tearDown(() async {
    await files.close();
    dir.deleteSync(recursive: true);
  });

  test('the bundled file is a five-page comic', () async {
    final bytes = (await rootBundle.load(WelcomeGuide.asset))
        .buffer
        .asUint8List();
    final entries = ZipDecoder().decodeBytes(bytes).files;
    final pages = [for (final f in entries) if (f.name.endsWith('.webp')) f.name];
    expect(pages, hasLength(5));
    expect(entries.map((f) => f.name), contains('ComicInfo.xml'));
  });

  test('it is written out under the name that titles its card', () async {
    final path = await guide.ensureFile();

    expect(p.basename(path), 'Welcome to digib00age.cbz');
    final bundled = (await rootBundle.load(WelcomeGuide.asset)).lengthInBytes;
    expect(File(path).lengthSync(), bundled);
  });

  test('the app reads it as a five-page comic with a cover', () async {
    final path = await guide.ensureFile();
    final cbz = LocalCbzService();

    final facts = await cbz.inspect(path);
    expect(facts.pageCount, 5);
    expect(facts.cover, isNotNull);
    expect((await cbz.readPageAsync(path, 4)).length, greaterThan(1000));
  });

  test('a missing or damaged copy is written again', () async {
    final path = await guide.ensureFile();

    File(path).writeAsBytesSync([1, 2, 3]);
    await guide.ensureFile();
    final bundled = (await rootBundle.load(WelcomeGuide.asset)).lengthInBytes;
    expect(File(path).lengthSync(), bundled);

    File(path).deleteSync();
    await guide.ensureFile();
    expect(File(path).existsSync(), isTrue);
    // No half-written part is left behind.
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('it is listed once, and stays off the list once removed', () async {
    final settings = await loadSettings();
    final cbz = LocalCbzService();

    await guide.listOnce(files, settings, cbz);
    var listed = await files.opened();
    expect(listed, hasLength(1));
    expect(listed.single.name, 'Welcome to digib00age.cbz');
    expect(File(listed.single.location).existsSync(), isTrue);
    expect(settings.welcomeGuideListed, isTrue);

    // Again at the next start: nothing is added.
    await guide.listOnce(files, settings, cbz);
    expect(await files.opened(), hasLength(1));

    // Removed from the list: it does not come back.
    await files.removeOpened(listed.single.location);
    await guide.listOnce(files, settings, cbz);
    listed = await files.opened();
    expect(listed, isEmpty);
  });

  test('restored without its file, it is written again (v2.17 Item 10)',
      () async {
    final settings = await loadSettings();
    final cbz = LocalCbzService();
    await guide.listOnce(files, settings, cbz);
    final listed = (await files.opened()).single;
    File(listed.location).deleteSync();

    await guide.listOnce(files, settings, cbz);

    expect(File(listed.location).existsSync(), isTrue);
    expect(await files.opened(), hasLength(1));
  });

  // v2.18 Item 11.
  test('an updated app replaces the guide already on the tablet, and what was '
      'read from the old one is forgotten', () async {
    final settings = await loadSettings();
    final cbz = LocalCbzService();
    await guide.listOnce(files, settings, cbz);
    final listed = (await files.opened()).single;
    File(listed.location).writeAsBytesSync([1, 2, 3]);
    await files.saveDetails(
        FileDetails(location: listed.location, pageCount: 9));

    await guide.listOnce(files, settings, cbz);

    final bundled = (await rootBundle.load(WelcomeGuide.asset)).lengthInBytes;
    expect(File(listed.location).lengthSync(), bundled);
    expect(await files.details(listed.location), isNull);
    expect((await files.opened()).single.addedAt, listed.addedAt);
  });

  test('a guide that has not changed keeps what was read from it', () async {
    final settings = await loadSettings();
    final cbz = LocalCbzService();
    await guide.listOnce(files, settings, cbz);
    final listed = (await files.opened()).single;
    await files.saveDetails(
        FileDetails(location: listed.location, pageCount: 5));

    await guide.listOnce(files, settings, cbz);

    expect((await files.details(listed.location))!.pageCount, 5);
  });

  test('a failure leaves it to be tried at the next start', () async {
    final settings = await loadSettings();
    final broken = WelcomeGuide(folder: () async => throw 'no storage');

    await broken.listOnce(files, settings, LocalCbzService());

    expect(await files.opened(), isEmpty);
    expect(settings.welcomeGuideListed, isFalse);
  });

  testWidgets('Settings → About has a Welcome guide row that opens it',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings();
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        settings: settings,
        api: FakeApi(),
        onOpenGuide: () async {
          opened++;
          return true;
        },
      ),
    ));
    await tester.scrollUntilVisible(find.text('Welcome guide'), 200,
        scrollable: find.byType(Scrollable).first);

    await tester.tap(find.text('Welcome guide'));
    await tester.pump();

    expect(opened, 1);
  });

  testWidgets('Settings says so when the guide cannot be opened',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = await loadSettings();
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        settings: settings,
        api: FakeApi(),
        onOpenGuide: () async => false,
      ),
    ));
    await tester.scrollUntilVisible(find.text('Welcome guide'), 200,
        scrollable: find.byType(Scrollable).first);

    await tester.tap(find.text('Welcome guide'));
    await tester.pump();

    expect(find.text("The welcome guide couldn't be opened"), findsOneWidget);
  });
}
