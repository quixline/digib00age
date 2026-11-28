// The saved places for comics that exist only on this device (v2.7 Item 4).
import 'dart:io';

import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fakes.dart';

void main() {
  late Directory dir;
  late SqliteDeviceLibrary library;
  late SettingsService settings;

  setUpAll(sqfliteFfiInit);

  SqliteDeviceLibrary open() => SqliteDeviceLibrary(
      factory: databaseFactoryFfi, path: p.join(dir.path, 'device.db'));

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('digib00age_db_');
    library = open();
    settings = await loadSettings({'local_progress:/books/a.cbz': '4/10'});
  });

  tearDown(() async {
    await library.close();
    dir.deleteSync(recursive: true);
  });

  const comic = DeviceComic(
    fingerprint: 'abc',
    name: 'A',
    location: '/books/a.cbz',
    pageCount: 10,
    currentPage: 3,
    status: 'reading',
  );

  Future<DeviceComic> openComic({
    String fingerprint = 'abc',
    String name = 'a',
    String location = '/books/a.cbz',
    int pageCount = 10,
  }) =>
      openDeviceComic(library, settings,
          fingerprint: fingerprint,
          name: name,
          location: location,
          pageCount: pageCount);

  group('storage', () {
    test('nothing is known of a new comic', () async {
      expect(await library.find('abc'), isNull);
    });

    test('a record comes back after reopening the database', () async {
      final read = DateTime.utc(2026, 11, 28, 12);
      await library.save(comic.turnedTo(5, read));
      await library.close();
      library = open();

      final found = (await library.find('abc'))!;

      expect(found.name, 'A');
      expect(found.location, '/books/a.cbz');
      expect(found.pageCount, 10);
      expect(found.currentPage, 5);
      expect(found.status, 'reading');
      expect(found.lastReadAt, read);
    });

    test('one record per fingerprint', () async {
      await library.save(comic);
      await library.save(comic.copyWith(name: 'Renamed', currentPage: 6));

      expect((await library.find('abc'))!.name, 'Renamed');
      expect((await library.find('abc'))!.currentPage, 6);
      expect(await library.find('other'), isNull);
    });
  });

  group('turning pages', () {
    final when = DateTime.utc(2026);

    test('the last page is read', () {
      expect(comic.turnedTo(9, when).status, 'read');
    });

    test('turning back after the end makes it reading', () {
      final back = comic.turnedTo(9, when).turnedTo(8, when);

      expect(back.status, 'reading');
      expect(back.currentPage, 8);
    });
  });

  group('opening', () {
    test('an unknown comic starts at the first page', () async {
      final opened = await openComic(location: '/books/new.cbz');

      expect(opened.currentPage, 0);
      expect(opened.status, 'unread');
      expect(opened.lastReadAt, isNull);
      expect((await library.find('abc'))!.location, '/books/new.cbz');
    });

    test('a known comic keeps its place and takes its new name and location',
        () async {
      await library.save(comic);

      final opened = await openComic(name: 'b', location: '/moved/b.cbz');

      expect(opened.currentPage, 3);
      expect(opened.status, 'reading');
      final saved = (await library.find('abc'))!;
      expect(saved.name, 'b');
      expect(saved.location, '/moved/b.cbz');
    });

    test('a place saved the old way is carried over once', () async {
      final opened = await openComic();

      expect(opened.currentPage, 4);
      expect(opened.status, 'reading');
      expect(settings.getLocalProgress('/books/a.cbz'), isNull);
      expect((await library.find('abc'))!.currentPage, 4);
    });

    for (final (what, saved, status) in [
      ('first', '0/10', 'unread'),
      ('last', '9/10', 'read'),
    ]) {
      test('an old place on the $what page is $status', () async {
        settings.prefs.setString('local_progress:/books/a.cbz', saved);

        expect((await openComic()).status, status);
      });
    }

    test('a different page count leaves the old entry', () async {
      final opened = await openComic(pageCount: 12);

      expect(opened.currentPage, 0);
      expect(settings.getLocalProgress('/books/a.cbz'), isNotNull);
    });

    test('a known comic ignores an old entry at its location', () async {
      await library.save(comic);

      expect((await openComic()).currentPage, 3);
      expect(settings.getLocalProgress('/books/a.cbz'), isNotNull);
    });

    test('an old entry past the end opens on the last page', () async {
      settings.prefs.setString('local_progress:/books/a.cbz', '15/10');

      expect((await openComic()).currentPage, 9);
    });

    test('a one-page comic is read on opening', () async {
      final opened = await openComic(pageCount: 1);

      expect(opened.status, 'read');
      expect((await library.find('abc'))!.status, 'read');
    });

    group('picked where it sits, once copied to a cache path', () {
      const link = 'content://docs/a';
      Future<DeviceComic> openLink({int pageCount = 10}) => openDeviceComic(
          library, settings,
          fingerprint: 'abc',
          name: 'a',
          location: link,
          oldLocation: '/books/a.cbz',
          pageCount: pageCount);

      test("takes the place saved under the copy's path", () async {
        final opened = await openLink();

        expect(opened.currentPage, 4);
        expect(opened.location, link);
        expect(settings.getLocalProgress('/books/a.cbz'), isNull);
      });

      test('prefers a place saved under its own location', () async {
        settings.prefs.setString('local_progress:$link', '6/10');

        expect((await openLink()).currentPage, 6);
        expect(settings.getLocalProgress(link), isNull);
        expect(settings.getLocalProgress('/books/a.cbz'), isNotNull);
      });

      test('takes nothing for a different page count', () async {
        expect((await openLink(pageCount: 12)).currentPage, 0);
        expect(settings.getLocalProgress('/books/a.cbz'), isNotNull);
      });

      test('keeps a known place', () async {
        await library.save(comic);

        expect((await openLink()).currentPage, 3);
        expect(settings.getLocalProgress('/books/a.cbz'), isNotNull);
      });
    });

    test('the old entry is kept if the place could not be saved', () async {
      final broken = MemoryDeviceLibrary()..failsToSave = true;

      await expectLater(
          openDeviceComic(broken, settings,
              fingerprint: 'abc',
              name: 'a',
              location: '/books/a.cbz',
              pageCount: 10),
          throwsA(anything));

      expect(settings.getLocalProgress('/books/a.cbz'), isNotNull);
    });
  });
}
