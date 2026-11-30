// Files opened one at a time, and what is kept about files (v2.8 Item 2).
import 'dart:io';

import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/match_store.dart';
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

  const comicsTable = '''
    CREATE TABLE comics (
      fingerprint TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      location TEXT NOT NULL,
      page_count INTEGER NOT NULL,
      current_page INTEGER NOT NULL,
      status TEXT NOT NULL,
      last_read_at TEXT
    )''';

  const comicRow = {
    'fingerprint': 'abc',
    'name': 'A',
    'location': '/books/a.cbz',
    'page_count': 10,
    'current_page': 4,
    'status': 'reading',
  };

  const tree = 'content://x/tree/comics';
  const other = 'content://x/tree/other';

  FoundFile found(String name, {String path = '', String folder = tree}) =>
      FoundFile(
          location: '$folder/$name',
          name: name,
          path: path,
          size: 10,
          modified: 20);

  AddedFolder folder(String tree, int n) => AddedFolder(
      tree: tree,
      name: 'Folder $n',
      addedAt: DateTime.utc(2026, 11, 29).add(Duration(minutes: n)));

  Future<List<String>> names(String tree) async =>
      [for (final f in await files.folderFiles(tree)) f.name]..sort();

  ServerDetails details(int id, {String? series}) => ServerDetails.fromJson(
      {'issue_id': id, 'series': series ?? 'Series $id'});

  test('a version 3 database keeps its lists and gains the answer tables',
      () async {
    final made = await databaseFactoryFfi.openDatabase(
      path(),
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          await db.execute(comicsTable);
          await db.execute('''
            CREATE TABLE opened_files (
              location TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              provider TEXT,
              added_at INTEGER NOT NULL
            )''');
          await db.execute('''
            CREATE TABLE file_details (
              location TEXT PRIMARY KEY,
              size INTEGER,
              stamp INTEGER,
              page_count INTEGER,
              fingerprint TEXT,
              cover_path TEXT
            )''');
          await db.execute('''
            CREATE TABLE folders (
              tree TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              added_at INTEGER NOT NULL
            )''');
          await db.execute('''
            CREATE TABLE folder_files (
              location TEXT PRIMARY KEY,
              tree TEXT NOT NULL,
              name TEXT NOT NULL,
              path TEXT NOT NULL,
              size INTEGER NOT NULL,
              modified INTEGER NOT NULL
            )''');
        },
      ),
    );
    await made.insert('comics', comicRow);
    await made.insert('folders', {'tree': tree, 'name': 'Kept', 'added_at': 1});
    await made.close();

    expect((await files.find('abc'))!.currentPage, 4);
    expect([for (final f in await files.folders()) f.name], ['Kept']);
    expect(await files.fileAnswers(), isEmpty);
    expect(await files.serverIssues(), isEmpty);
    await files.saveAnswers(
        files: {'abc': const FileAnswer(7)}, issues: [details(7)]);
    expect((await files.serverIssue(7))!.series, 'Series 7');
  });

  test('an answer of none differs from no answer', () async {
    await files.saveAnswers(
        files: {'none': const FileAnswer(null), 'seven': const FileAnswer(7)});

    expect(await files.fileAnswer('unasked'), isNull);
    expect((await files.fileAnswer('none'))!.issueId, isNull);
    expect((await files.fileAnswer('seven'))!.issueId, 7);
    final all = await files.fileAnswers();
    expect({for (final e in all.entries) e.key: e.value.issueId},
        {'none': null, 'seven': 7});
  });

  test('a later reply replaces answers and details', () async {
    await files.saveAnswers(
        files: {'abc': const FileAnswer(7)}, issues: [details(7)]);

    await files.saveAnswers(
        files: {'abc': const FileAnswer(8)},
        issues: [details(7, series: 'Renamed'), details(8)]);

    expect((await files.fileAnswer('abc'))!.issueId, 8);
    expect((await files.serverIssue(7))!.series, 'Renamed');
    expect((await files.serverIssues()).keys.toSet(), {7, 8});
    expect(await files.serverIssue(9), isNull);
  });

  test('unanswered fingerprints are cleared', () async {
    await files.saveAnswers(
        files: {'a': const FileAnswer(null), 'b': const FileAnswer(7)});

    await files.saveAnswers(unanswered: ['a', 'never asked']);

    expect(await files.fileAnswer('a'), isNull);
    expect((await files.fileAnswer('b'))!.issueId, 7);
  });

  test('forgetting clears both tables and nothing else', () async {
    await files.addFolder(folder(tree, 1));
    await files.addOpened(opened(1));
    await files.saveDetails(const FileDetails(location: 'x'));
    await files.saveAnswers(
        files: {'a': const FileAnswer(7)}, issues: [details(7)]);

    await files.forgetAnswers();

    expect(await files.fileAnswers(), isEmpty);
    expect(await files.serverIssues(), isEmpty);
    expect(await files.folders(), hasLength(1));
    expect(await files.opened(), hasLength(1));
    expect(await files.details('x'), isNotNull);
  });

  test('where the answers came from, and when, are kept', () async {
    final settings = await loadSettings({});
    expect((settings.matchServer, settings.matchCheckedAt), (null, null));

    settings.matchServer = 'http://a:9800';
    settings.matchCheckedAt = DateTime.utc(2026, 11, 28, 18, 40);
    expect(settings.matchServer, 'http://a:9800');
    expect(settings.matchCheckedAt, DateTime.utc(2026, 11, 28, 18, 40));

    settings.matchServer = null;
    settings.matchCheckedAt = null;
    expect((settings.matchServer, settings.matchCheckedAt), (null, null));
  });

  test('a version 1 database gains every table', () async {
    final old = await databaseFactoryFfi.openDatabase(
      path(),
      options: OpenDatabaseOptions(
          version: 1, onCreate: (db, _) => db.execute(comicsTable)),
    );
    await old.insert('comics', comicRow);
    await old.close();

    expect((await files.find('abc'))!.currentPage, 4);
    expect(await files.opened(), isEmpty);
    await files.saveDetails(const FileDetails(location: 'x'));
    expect(await files.folders(), isEmpty);
    await files.addFolder(folder(tree, 1));
    await files.replaceFolderFiles(tree, [found('a.cbz')]);
    expect(await names(tree), ['a.cbz']);
    await files.saveAnswers(files: {'abc': const FileAnswer(7)});
    expect((await files.fileAnswer('abc'))!.issueId, 7);
  });

  test('a version 2 database keeps its lists and gains the folder tables',
      () async {
    final old = await databaseFactoryFfi.openDatabase(
      path(),
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) async {
          await db.execute(comicsTable);
          await db.execute('''
            CREATE TABLE opened_files (
              location TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              provider TEXT,
              added_at INTEGER NOT NULL
            )''');
          await db.execute('''
            CREATE TABLE file_details (
              location TEXT PRIMARY KEY,
              size INTEGER,
              stamp INTEGER,
              page_count INTEGER,
              fingerprint TEXT,
              cover_path TEXT
            )''');
        },
      ),
    );
    await old.insert('comics', comicRow);
    await old.insert('opened_files',
        {'location': 'content://x/1', 'name': 'one.cbz', 'added_at': 1});
    await old.insert(
        'file_details', {'location': 'content://x/1', 'page_count': 8});
    await old.close();

    expect((await files.find('abc'))!.currentPage, 4);
    expect(await listed(), ['content://x/1']);
    expect((await files.details('content://x/1'))!.pageCount, 8);
    expect(await files.folders(), isEmpty);
    await files.addFolder(folder(tree, 1));
    await files.replaceFolderFiles(tree, [found('a.cbz')]);
    expect(await names(tree), ['a.cbz']);
    await files.saveAnswers(files: {'abc': const FileAnswer(7)});
    expect((await files.fileAnswer('abc'))!.issueId, 7);
  });

  test('folders are listed oldest first, each once', () async {
    await files.addFolder(folder(other, 2));
    await files.addFolder(folder(tree, 1));
    await files.addFolder(folder(other, 3));

    final added = await files.folders();

    expect([for (final f in added) f.tree], [tree, other]);
    expect(added.first.name, 'Folder 1');
    expect(added.first.addedAt, folder(tree, 1).addedAt);
  });

  test('a new listing replaces the old', () async {
    await files.addFolder(folder(tree, 1));
    await files.replaceFolderFiles(
        tree, [found('a.cbz'), found('b.cbz', path: 'Zines/Old')]);
    final b = (await files.folderFiles(tree))
        .singleWhere((f) => f.name == 'b.cbz');
    expect((b.location, b.path, b.size, b.modified),
        ('$tree/b.cbz', 'Zines/Old', 10, 20));

    await files.replaceFolderFiles(tree, [found('c.cbz')]);

    expect(await names(tree), ['c.cbz']);
  });

  test('one file in a folder is found by its location', () async {
    await files.addFolder(folder(tree, 1));
    await files.replaceFolderFiles(tree, [found('a.cbz'), found('b.cbz')]);

    final b = (await files.folderFile('$tree/b.cbz'))!;

    expect((b.tree, b.file.name), (tree, 'b.cbz'));
    expect(await files.folderFile('$tree/gone.cbz'), isNull);
  });

  test("a listing for a folder that isn't added isn't kept", () async {
    await files.replaceFolderFiles(tree, [found('a.cbz')]);

    expect(await files.folderFiles(tree), isEmpty);
  });

  test('removing a folder takes its listing and details, not saved places',
      () async {
    await files.addFolder(folder(tree, 1));
    await files.addFolder(folder(other, 2));
    await files.replaceFolderFiles(tree, [found('a.cbz')]);
    await files.replaceFolderFiles(other, [found('z.cbz', folder: other)]);
    await files.saveDetails(const FileDetails(location: '$tree/a.cbz'));
    await files.saveDetails(const FileDetails(location: '$other/z.cbz'));
    await files.save(const DeviceComic(
        fingerprint: 'abc',
        name: 'a.cbz',
        location: '$tree/a.cbz',
        pageCount: 10,
        currentPage: 3,
        status: 'reading'));

    await files.removeFolder(tree);

    expect([for (final f in await files.folders()) f.tree], [other]);
    expect(await files.folderFiles(tree), isEmpty);
    expect(await files.details('$tree/a.cbz'), isNull);
    expect(await names(other), ['z.cbz']);
    expect(await files.details('$other/z.cbz'), isNotNull);
    expect((await files.find('abc'))!.currentPage, 3);
  });

  test('all details and all comics come back in one go', () async {
    await files.saveDetails(
        const FileDetails(location: 'a', fingerprint: 'one', stamp: 3));
    await files.saveDetails(const FileDetails(location: 'b', pageCount: 7));
    for (final print in ['one', 'two']) {
      await files.save(DeviceComic(
          fingerprint: print,
          name: print,
          location: 'x',
          pageCount: 10,
          currentPage: 0,
          status: 'unread'));
    }

    final details = await files.allDetails();
    final comics = await files.all();

    expect(details.keys.toSet(), {'a', 'b'});
    expect((details['a']!.fingerprint, details['a']!.stamp), ('one', 3));
    expect(details['b']!.pageCount, 7);
    expect(comics.keys.toSet(), {'one', 'two'});
    expect(comics['two']!.name, 'two');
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
