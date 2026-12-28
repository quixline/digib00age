// A device comic read where it sits: what the reader and the list of opened
// files do with it (v2.7 Item 5, v2.8 Item 2).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:digib00age/screens/reader_screen.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:digib00age/widgets/pick_device_comic.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

const _link = 'content://docs/comic';
const _cachePath = '/data/cache/My Comic.cbz';
const _cantOpen = "This file can't be opened. It may have been moved, renamed "
    'or deleted. Choose it again to carry on where you left off.';

void main() {
  late Uint8List comic;
  late SettingsService settings;
  late FakeDescriptors io;
  late FakeDeviceChannel android;
  late LocalCbzService service;
  late MemoryDeviceLibrary library;
  late GlobalKey<NavigatorState> navigator;
  late MemoryFileCatalogue files;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picture = await createTestImage(width: 60, height: 90);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    final png = data!.buffer.asUint8List();
    final archive = Archive();
    for (var i = 1; i <= 3; i++) {
      archive.addFile(ArchiveFile('p$i.png', png.length, png));
    }
    comic = Uint8List.fromList(ZipEncoder().encode(archive)!);
  });

  setUp(() async {
    settings = await loadSettings({
      'reading_mode': 'page',
      'local_progress:$_cachePath': '2/3',
    });
    io = FakeDescriptors();
    android = FakeDeviceChannel(io)..files[_link] = comic;
    service = LocalCbzService(descriptors: io, onAndroid: true);
    library = MemoryDeviceLibrary();
    navigator = GlobalKey<NavigatorState>();
    files = MemoryFileCatalogue();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// [screen] on top of a screen that says "home".
  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('home')),
    ));
    navigator.currentState!.push(MaterialPageRoute(builder: (_) => screen));
    await settle(tester);
  }

  /// Takes the screen away and runs out the toolbar's hide timers.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  }

  Widget reader(String location, {String? name, String? oldPath}) =>
      LocalReaderScreen(
        filePath: location,
        name: name,
        oldPath: oldPath,
        settings: settings,
        localCbz: service,
        library: library,
        files: files,
      );

  group('remembering a picked file', () {
    DeviceFile file({bool lasting = true}) => DeviceFile(
        location: _link,
        name: 'My Comic.cbz',
        lasting: lasting,
        oldPath: _cachePath,
        provider: 'Drive');

    Future<void> list(String location) => files.addOpened(OpenedFile(
        location: location, name: location, addedAt: DateTime.utc(2026)));

    List<String> listed() => [for (final f in files.listed) f.location];

    test("lists it in place of its old copy's entry", () async {
      await list(_cachePath);

      final args = await rememberDeviceFile(files, service, file());

      expect(args.filePath, _link);
      expect(args.name, 'My Comic.cbz');
      expect(args.oldPath, _cachePath);
      expect(args.issueId, isNull);
      expect(listed(), [_link]);
      expect(files.listed.single.name, 'My Comic.cbz');
      expect(files.listed.single.provider, 'Drive');
    });

    test('gives up access to a link that drops off the list', () async {
      for (var i = 0; i < openedFileLimit; i++) {
        await list('content://docs/$i');
      }

      await rememberDeviceFile(files, service, file());
      await pumpEventQueue();

      expect(android.argumentsOf('releaseAccess'), ['content://docs/0']);
    });

    test("doesn't list a file that can't be opened again", () async {
      await list('/cache/other.cbz');

      final args =
          await rememberDeviceFile(files, service, file(lasting: false));

      expect(args.filePath, _link);
      expect(listed(), ['/cache/other.cbz']);
    });

    test("still opens a file that can't be listed", () async {
      files.failsToAdd = true;

      final args = await rememberDeviceFile(files, service, file());

      expect(args.filePath, _link);
    });
  });

  group('the reader', () {
    testWidgets('opens a link, titles it by name and closes it on leaving',
        (tester) async {
      await show(tester,
          reader(_link, name: 'My Comic.cbz', oldPath: _cachePath));

      expect(find.text('My Comic'), findsOneWidget);
      // The place saved when this file was copied.
      expect(find.text('3 / 3'), findsOneWidget);
      expect(library.comics.values.single.location, _link);
      expect(library.comics.values.single.name, 'My Comic');
      expect(io.open, hasLength(1));

      navigator.currentState!.pop();
      await settle(tester);

      expect(io.open, isEmpty);
      await leave(tester);
    });

    testWidgets('left while still opening, closes the file when it arrives',
        (tester) async {
      android.hold = Completer();
      await show(tester, reader(_link, name: 'My Comic.cbz'));

      navigator.currentState!.pop();
      await settle(tester);
      android.hold!.complete();
      await settle(tester);

      expect(io.closed, hasLength(1));
      expect(io.open, isEmpty);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });

    testWidgets("says a missing file can't be opened, with a way back",
        (tester) async {
      await show(tester, reader('/nowhere/gone.cbz'));

      expect(find.text(_cantOpen), findsOneWidget);
      expect(find.text('Remove from list'), findsNothing);

      await tester.tap(find.text('Back'));
      await settle(tester);

      expect(find.text('home'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('can take a link that no longer opens off the list',
        (tester) async {
      await files.addOpened(OpenedFile(
          location: _link, name: 'My Comic.cbz', addedAt: DateTime.utc(2026)));
      android.files.clear();
      await show(tester, reader(_link, name: 'My Comic.cbz'));
      expect(find.text(_cantOpen), findsOneWidget);

      await tester.tap(find.text('Remove from list'));
      await settle(tester);

      expect(files.listed, isEmpty);
      expect(android.argumentsOf('releaseAccess'), [_link]);
      expect(find.text('home'), findsOneWidget);
      await leave(tester);
    });

    testWidgets("keeps its own error for a file that isn't a comic",
        (tester) async {
      android.files[_link] = utf8.encode('Rar! not a zip archive' * 100);

      await show(tester, reader(_link, name: 'My Comic.cbr'));

      expect(find.textContaining('Not a zip file'), findsOneWidget);
      expect(find.text(_cantOpen), findsNothing);
      await leave(tester);
      expect(io.open, isEmpty);
    });

    testWidgets('shows a download that fails to open as before',
        (tester) async {
      final api = FakeApi();
      final store = SyncStore(settings.prefs);
      final downloads = DownloadService(api, settings, service);
      final dir = Directory.systemTemp.createTempSync('digib00age_place_');
      addTearDown(() => dir.deleteSync(recursive: true));

      await show(
          tester,
          LocalReaderScreen(
            filePath: p.join(dir.path, '7.cbz'),
            settings: settings,
            localCbz: service,
            issueId: 7,
            syncStore: store,
            downloads: downloads,
            syncService: SyncService(api, store, settings, downloads),
          ));

      expect(find.textContaining('PathNotFoundException'), findsOneWidget);
      expect(find.text(_cantOpen), findsNothing);
      await leave(tester);
    });
  });
}
