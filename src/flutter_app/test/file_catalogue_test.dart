// Files opened one at a time, and what is kept about files (v2.8 Item 2).
import 'dart:io';

import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fakes.dart';

void main() {
  late Directory dir;
  late SqliteDeviceLibrary files;

  setUpAll(sqfliteFfiInit);

  String path() => p.join(dir.path, 'device.db');
  SqliteDeviceLibrary open() =>
      SqliteDeviceLibrary(factory: databaseFactoryFfi, path: path());

  setUp(() {
    dir = Directory.systemTemp.createTempSync('digib00age_files_');
    files = open();
  });

  tearDown(() async {
    await files.close();
    dir.deleteSync(recursive: true);
  });

  OpenedFile opened(int n, {String? provider}) => OpenedFile(
        location: 'content://x/$n',
        name: 'comic $n.cbz',
        provider: provider,
        addedAt: DateTime.utc(2026, 11, 29).add(Duration(minutes: n)),
      );

  Future<List<String>> listed() async =>
      [for (final f in await files.opened()) f.location];

  test('a version 1 database keeps its comics and gains the new tables',
      () async {
    final old = await databaseFactoryFfi.openDatabase(
      path(),
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute('''
          CREATE TABLE comics (
            fingerprint TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            location TEXT NOT NULL,
            page_count INTEGER NOT NULL,
            current_page INTEGER NOT NULL,
            status TEXT NOT NULL,
            last_read_at TEXT
          )'''),
      ),
    );
    await old.insert('comics', {
      'fingerprint': 'abc',
      'name': 'A',
      'location': '/books/a.cbz',
      'page_count': 10,
      'current_page': 4,
      'status': 'reading',
    });
    await old.close();

    expect((await files.find('abc'))!.currentPage, 4);
    expect(await files.opened(), isEmpty);
    await files.saveDetails(const FileDetails(location: 'x'));
  });

  test('a file is listed once, newest first', () async {
    await files.addOpened(opened(1, provider: 'Drive'));
    await files.addOpened(opened(2));
    final dropped = await files.addOpened(opened(1, provider: 'Drive'));

    expect(dropped, isEmpty);
    expect(await listed(), ['content://x/2', 'content://x/1']);
    final first = (await files.opened()).last;
    expect(first.name, 'comic 1.cbz');
    expect(first.provider, 'Drive');
    expect(first.addedAt, opened(1).addedAt);
  });

  test('a file takes the place of the entry it replaces, which is handed back',
      () async {
    await files.addOpened(opened(1));
    final dropped =
        await files.addOpened(opened(2), replaces: 'content://x/1');

    expect([for (final f in dropped) f.location], ['content://x/1']);
    expect(await listed(), ['content://x/2']);
  });

  test('replacing itself or an unlisted entry hands nothing back', () async {
    await files.addOpened(opened(1));

    expect(await files.addOpened(opened(1), replaces: 'content://x/1'),
        isEmpty);
    expect(await files.addOpened(opened(2), replaces: '/nowhere'), isEmpty);
    expect(await listed(), hasLength(2));
  });

  test('the 101st file pushes out the oldest, which is handed back', () async {
    for (var n = 1; n <= 100; n++) {
      expect(await files.addOpened(opened(n)), isEmpty);
    }
    final dropped = await files.addOpened(opened(101));

    expect([for (final f in dropped) f.location], ['content://x/1']);
    expect(await files.opened(), hasLength(100));
    expect((await listed()).first, 'content://x/101');
  });

  test('removing a file takes it off the list', () async {
    await files.addOpened(opened(1));
    await files.removeOpened('content://x/1');

    expect(await files.opened(), isEmpty);
  });

  test('details are saved and replaced by location', () async {
    expect(await files.details('x'), isNull);
    await files.saveDetails(const FileDetails(
        location: 'x',
        sizeBytes: 10,
        stamp: 5,
        pageCount: 3,
        fingerprint: 'abc',
        coverPath: '/covers/abc.png'));
    await files.saveDetails(const FileDetails(location: 'x', pageCount: 4));
    await files.close();
    files = open();

    final found = (await files.details('x'))!;
    expect(found.pageCount, 4);
    expect(found.fingerprint, isNull);

    await files.saveDetails(const FileDetails(
        location: 'y',
        sizeBytes: 10,
        stamp: 5,
        pageCount: 3,
        fingerprint: 'abc',
        coverPath: '/covers/abc.png'));
    final y = (await files.details('y'))!;
    expect(
        (y.sizeBytes, y.stamp, y.pageCount, y.fingerprint, y.coverPath),
        (10, 5, 3, 'abc', '/covers/abc.png'));
  });

  group('moving Recent', () {
    const link = 'content://x/recent';
    Map<String, Object> prefs() => {
          'recent_local_files': [
            '{"location":"$link","name":"Picked.cbz"}',
            '/data/cache/Old One.cbz',
          ],
          'local_progress:/data/cache/Old One.cbz': '4/10',
        };

    test('recent entries move once, keeping order and names', () async {
      final settings = await loadSettings(prefs());

      await moveRecentFiles(settings, files);

      expect([
        for (final f in await files.opened()) (f.location, f.name)
      ], [
        (link, 'Picked.cbz'),
        ('/data/cache/Old One.cbz', 'Old One.cbz'),
      ]);
      expect(settings.recentFiles, isEmpty);

      await moveRecentFiles(settings, files);
      expect(await files.opened(), hasLength(2));
    });

    test('a failed move leaves the recent entries in place', () async {
      final settings = await loadSettings(prefs());
      final failing = MemoryFileCatalogue()..failsToAdd = true;

      await expectLater(
          moveRecentFiles(settings, failing), throwsA(isA<Exception>()));

      expect(settings.recentFiles, hasLength(2));
    });

    test('saved places keyed by path are untouched by the move', () async {
      final settings = await loadSettings(prefs());

      await moveRecentFiles(settings, files);

      expect(settings.getLocalProgress('/data/cache/Old One.cbz'),
          (currentPage: 4, totalPages: 10));
    });
  });
}
