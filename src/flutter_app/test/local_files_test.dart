// The list behind the Local files page (v2.8 Item 2).
import 'dart:convert';

import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/folder_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/services/matched_links.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _CountingStore extends SyncStore {
  _CountingStore(super.prefs);

  var finds = 0;
  var allReads = 0;

  @override
  PendingProgress? find(int issueId) {
    finds++;
    return super.find(issueId);
  }

  @override
  Map<int, PendingProgress> all() {
    allReads++;
    return super.all();
  }
}

const _link = 'content://docs/comic';

const _storage = 'content://com.android.externalstorage.documents';
const _tree = '$_storage/tree/primary%3ADownload%2FComics';

// A file's link as listed through the folder, and as picked on its own.
String _inFolder(String file) => '$_tree/document/'
    '${Uri.encodeComponent('primary:Download/Comics/$file')}';
String _picked(String file) => '$_storage/document/'
    '${Uri.encodeComponent('primary:Download/Comics/$file')}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsService settings;
  late DownloadService downloads;
  late _CountingStore store;
  late MemoryDeviceLibrary library;
  late MemoryFileCatalogue files;
  late FakeDeviceChannel android;
  late LocalFilesService service;
  late FolderService folders;

  Future<void> start([Map<String, Object> prefs = const {}]) async {
    settings = await loadSettings(prefs);
    final io = FakeDescriptors();
    android = FakeDeviceChannel(io);
    final localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    downloads = DownloadService(FakeApi(), settings, localCbz);
    store = _CountingStore(settings.prefs);
    library = MemoryDeviceLibrary();
    files = MemoryFileCatalogue();
    folders = FolderService(DeviceFolders(onAndroid: true), files);
    service = LocalFilesService(
      folders: folders,
      settings: settings,
      downloads: downloads,
      syncStore: store,
      library: library,
      files: files,
      localCbz: localCbz,
      matches: MemoryMatchStore(),
    );
  }

  Map<String, Object> downloaded(List<int> ids, {bool notOnServer = false}) => {
        'downloaded_issues': [
          for (final id in ids)
            jsonEncode({
              ...jsonDecode(manifestEntry(id)) as Map<String, dynamic>,
              if (notOnServer) 'notOnServer': true,
            }),
        ],
      };

  Future<void> open(String location, String name, {String? fingerprint}) async {
    await files.addOpened(OpenedFile(
        location: location, name: name, addedAt: DateTime.utc(2026)));
    if (fingerprint != null) {
      await files.saveDetails(FileDetails(
          location: location,
          fingerprint: fingerprint,
          pageCount: 10,
          sizeBytes: 2048,
          coverPath: '/covers/$fingerprint.png'));
    }
  }

  DeviceComic comic(String fingerprint,
          {int page = 0, String status = 'unread', DateTime? readAt}) =>
      DeviceComic(
          fingerprint: fingerprint,
          name: fingerprint,
          location: 'x',
          pageCount: 10,
          currentPage: page,
          status: status,
          lastReadAt: readAt);

  Future<LocalFile> only() async => (await service.list()).single;

  FoundFile found(String file, {int size = 100, int modified = 1}) {
    final cut = file.lastIndexOf('/');
    return FoundFile(
        location: _inFolder(file),
        name: file.substring(cut + 1),
        path: cut < 0 ? '' : file.substring(0, cut),
        size: size,
        modified: modified);
  }

  // The folder added, holding the files given by their path inside it.
  Future<void> folder(List<String> names,
      {String tree = _tree, String name = 'Comics'}) async {
    await files.addFolder(
        AddedFolder(tree: tree, name: name, addedAt: DateTime.utc(2026)));
    await files.replaceFolderFiles(tree, [for (final n in names) found(n)]);
  }

  // Details read from a listed file as it is now.
  Future<void> read(String file, String fingerprint,
          {int size = 100, int modified = 1}) =>
      files.saveDetails(FileDetails(
          location: _inFolder(file),
          sizeBytes: size,
          stamp: modified,
          fingerprint: fingerprint,
          pageCount: 10,
          coverPath: '/covers/$fingerprint.png'));

  group('matched files', () {
    void link(String fingerprint, int id) =>
        MatchedLinks(settings.prefs).put(MatchedIssue(
            issueId: id, fingerprint: fingerprint, series: 'Paper Moons'));

    test('a linked card shows the record\'s place and Not synced', () async {
      await start();
      await open(_link, 'moons.cbz', fingerprint: 'moons');
      await library.save(comic('moons', page: 1, status: 'reading'));
      link('moons', 8);
      store.recordProgress(8, currentPage: 5, status: 'reading');

      for (final card in [await only(), (await service.file(_link))!]) {
        expect((card.linkedIssueId, card.progressIssueId, card.issueId),
            (8, 8, null));
        expect((card.currentPage, card.readState, card.notSynced),
            (5, 'reading', true));
        expect(card.lastReadAt, store.find(8)!.updatedAt);
        expect(card.isDownload, isFalse);
      }
    });

    test('a linked file with no record shows the tablet\'s place', () async {
      await start();
      await open(_link, 'moons.cbz', fingerprint: 'moons');
      await library.save(comic('moons', page: 1, status: 'reading'));
      link('moons', 8);

      final card = await only();

      expect((card.currentPage, card.notSynced), (1, false));
    });

    test('two copies share progress', () async {
      await start();
      await folder(['Moons.cbz', 'Zines/Moons copy.cbz']);
      await read('Moons.cbz', 'moons');
      await read('Zines/Moons copy.cbz', 'moons');
      link('moons', 8);
      store.recordProgress(8, currentPage: 5, status: 'reading');

      expect((await service.list()).map((f) => f.currentPage), [5, 5]);
    });

    test('marking a linked file queues it', () async {
      await start();
      await open(_link, 'moons.cbz', fingerprint: 'moons');
      link('moons', 8);

      await service.markRead(await only(), read: true);

      final record = store.find(8)!;
      expect((record.currentPage, record.status, record.isDirty),
          (0, 'read', true));
      expect(library.comics, isEmpty);
    });

    test('copyOf gives a linked file', () async {
      await start();
      await folder(['Moons.cbz']);
      await read('Moons.cbz', 'moons');
      link('moons', 8);

      final copy = (await service.copyOf(8))!;

      expect((copy.fileName, copy.sizeBytes), ('Moons.cbz', 100));
      expect(await service.copyOf(9), isNull);
    });

    test('copyOf prefers the download', () async {
      await start(downloaded([7]));
      await open(_link, 'moons.cbz', fingerprint: 'moons');
      link('moons', 7);

      expect((await service.copyOf(7))!.isDownload, isTrue);
    });

    test('copyOf is null for an unreachable folder', () async {
      await start();
      await folder(['Moons.cbz']);
      await read('Moons.cbz', 'moons');
      link('moons', 8);
      // Listing it fails, so it counts as out of reach.
      await folders.scan();

      expect(await service.copyOf(8), isNull);
    });

    test('a thousand matched files are listed with the records read once',
        () async {
      await start();
      final names = [for (var i = 0; i < 1000; i++) 'f$i.cbz'];
      await folder(names);
      for (var i = 0; i < 1000; i++) {
        await read('f$i.cbz', 'f$i');
        link('f$i', 100 + i);
      }
      store.finds = store.allReads = 0;

      final listed = await service.list();

      expect(listed.where((f) => f.linkedIssueId != null), hasLength(1000));
      expect((store.allReads, store.finds), (1, 0));
    });
  });

  group('folders', () {
    test('folder files list with their folder as location', () async {
      await start();
      await folder(['Moons.cbz', 'Zines/Old/Salt.cbz']);

      final listed = await service.list();

      expect([
        for (final f in listed)
          (f.title, f.fileName, f.shortLocation, f.folder, f.path)
      ], [
        ('Moons', 'Moons.cbz', 'Download/Comics', _tree, ''),
        (
          'Salt',
          'Salt.cbz',
          'Download/Comics/Zines/Old',
          _tree,
          'Zines/Old'
        ),
      ]);
      expect(listed.first.fullLocation, 'Internal storage / Download / Comics');
      expect(listed.first.location, _inFolder('Moons.cbz'));
      expect(listed.first.status, LocalStatus.notChecked);
      expect(listed.first.supported, isTrue);
      expect(listed.first.isDownload, isFalse);
    });

    test("another app's folder is named by the folder", () async {
      await start();
      await files.addFolder(AddedFolder(
          tree: 'content://drive/tree/1',
          name: 'My comics',
          addedAt: DateTime.utc(2026)));
      await files.replaceFolderFiles('content://drive/tree/1', const [
        FoundFile(
            location: 'content://drive/tree/1/document/2',
            name: 'a.cbz',
            path: 'Zines',
            size: 1,
            modified: 1),
      ]);

      expect((await only()).shortLocation, 'My comics/Zines');
    });

    test('their size is known before they are read', () async {
      await start();
      await folder(['Moons.cbz']);

      final file = await only();

      expect(file.sizeBytes, 100);
      expect(file.stamp, 1);
      expect(file.pageCount, isNull);
      expect(file.coverPath, isNull);
    });

    test('their progress comes by fingerprint, also after a rename', () async {
      await start();
      await library.save(comic('abc', page: 5, status: 'reading'));
      await folder(['Moons.cbz']);
      await read('Moons.cbz', 'abc');

      var file = await only();
      expect((file.currentPage, file.readState, file.coverPath),
          (5, 'reading', '/covers/abc.png'));

      await folder(['New name.cbz']);
      await read('New name.cbz', 'abc');

      file = await only();
      expect((file.title, file.currentPage), ('New name', 5));
    });

    test("details of an earlier version of a file don't count", () async {
      await start();
      await folder(['Moons.cbz']);

      for (final (size, modified) in [(99, 1), (100, 2)]) {
        await read('Moons.cbz', 'abc', size: size, modified: modified);
        expect((await only()).coverPath, isNull);
        expect((await only()).fingerprint, isNull);
      }
    });

    test('files of an unreachable folder leave the list', () async {
      await start(downloaded([7]));
      await folder(['Moons.cbz']);
      expect(await service.list(), hasLength(2));

      await folders.scan(); // Android has no such folder.

      expect((await only()).issueId, 7);
      expect(await service.file(_inFolder('Moons.cbz')), isNull);
    });

    test('a file opened on its own and in a folder shows once, and returns '
        'when the folder goes', () async {
      await start();
      await open(_picked('Moons.cbz'), 'Moons.cbz');
      await open(_picked('Other.cbz'), 'Other.cbz');
      await folder(['Moons.cbz']);

      expect([for (final f in await service.list()) (f.title, f.folder)],
          [('Moons', _tree), ('Other', null)]);

      await folders.remove(_tree);

      expect([for (final f in await service.list()) f.location],
          [_picked('Moons.cbz'), _picked('Other.cbz')]);
    });

    test('a CBR the app has read is a file like any other (v2.9 Item 4)',
        () async {
      await start();
      await folder(['Ledger.CBR']);
      await read('Ledger.CBR', 'abc');
      await library.save(comic('abc', page: 5, status: 'reading'));

      final file = await only();

      expect(file.supported, isTrue);
      expect(file.status, isNotNull);
      expect((file.currentPage, file.readState), (5, 'reading'));
      expect(file.pageCount, 10);
      expect(file.coverPath, '/covers/abc.png');
      expect(file.canBeMarked, isTrue);
      for (final filter in LocalFilter.values) {
        expect(filterFiles([file], filter).length,
            lessThanOrEqualTo(1),
            reason: filter.label);
      }
    });

    test('a CBR changed since it was read is dimmed until it is read again',
        () async {
      await start();
      await folder(['Ledger.CBR']);
      await read('Ledger.CBR', 'abc', modified: 7);

      expect((await only()).supported, isFalse);
    });

    test('a CBR not read yet, or that can not be, has no status or progress '
        'and only All keeps it', () async {
      await start({'local_progress:${_inFolder('Ledger.CBR')}': '4/10'});
      await folder(['Ledger.CBR']);
      await library.save(comic('abc', page: 5, status: 'reading'));

      final file = await only();

      expect(file.title, 'Ledger');
      expect(file.supported, isFalse);
      expect(file.status, isNull);
      expect((file.currentPage, file.readState), (0, 'unread'));
      expect(file.pageCount, isNull);
      expect(file.coverPath, isNull);
      expect(file.canBeMarked, isFalse);
      expect(file.sizeBytes, 100);
      for (final filter in LocalFilter.values) {
        expect(filterFiles([file], filter),
            hasLength(filter == LocalFilter.all ? 1 : 0),
            reason: filter.label);
      }
    });

    test('a CBR being checked says so until a reason is noted (v2.9 Item 5)',
        () async {
      await start();
      await folder(['Ledger.cbr']);

      var file = await only();
      expect((file.supported, file.unreadable, file.isChecking),
          (false, null, true));

      service.noteUnreadable(
          _inFolder('Ledger.cbr'), UnreadableReason.passwordProtected);

      for (file in [await only(), (await service.file(_inFolder('Ledger.cbr')))!]) {
        expect((file.supported, file.unreadable, file.isChecking),
            (false, UnreadableReason.passwordProtected, false));
      }
    });

    test('a noted reason is gone once the CBR reads, or is taken back', () async {
      await start();
      await folder(['Ledger.cbr']);
      service.noteUnreadable(_inFolder('Ledger.cbr'), UnreadableReason.damaged);
      await read('Ledger.cbr', 'abc');

      final readable = await only();
      expect((readable.supported, readable.unreadable), (true, null));

      service.noteUnreadable(_inFolder('Ledger.cbr'), null);
      expect((await only()).unreadable, isNull);
    });

    test('a CBR opened on its own is checked and noted the same way',
        () async {
      await start();
      await open(_picked('Old.cbr'), 'Old.cbr');

      expect((await only()).isChecking, isTrue);

      service.noteUnreadable(_picked('Old.cbr'), UnreadableReason.multiPart);

      final file = (await service.file(_picked('Old.cbr')))!;
      expect((file.isChecking, file.unreadable),
          (false, UnreadableReason.multiPart));
    });

    test('a CBZ is never checked', () async {
      await start();
      await folder(['Moons.cbz']);

      final file = await only();

      expect((file.supported, file.isChecking, file.unreadable),
          (true, false, null));
    });

    test('one folder card can be rebuilt on its own', () async {
      await start();
      await folder(['Moons.cbz', 'Salt.cbz']);
      await read('Moons.cbz', 'abc');
      await library.save(comic('abc', page: 5, status: 'reading'));
      files.allDetailsReads = 0;
      library.allReads = 0;

      final file = (await service.file(_inFolder('Moons.cbz')))!;

      expect((file.title, file.currentPage, file.folder), ('Moons', 5, _tree));
      expect((files.allDetailsReads, library.allReads), (0, 0));
    });

    test("downloads list even if the folders can't be read", () async {
      await start(downloaded([7]));
      files.failsToListFolders = true;

      expect((await only()).issueId, 7);
    });

    test('a thousand files are listed with two storage reads', () async {
      await start();
      final names = [for (var i = 0; i < 1000; i++) 'comic $i.cbz'];
      await folder(names);
      for (var i = 0; i < names.length; i++) {
        await read(names[i], 'print $i');
        await library.save(comic('print $i'));
      }
      files.detailsReads = 0;

      expect(await service.list(), hasLength(1000));

      expect((files.allDetailsReads, files.detailsReads), (1, 0));
      expect((library.allReads, library.finds), (1, 0));
    });
  });

  group('folder view', () {
    Future<FolderLevel> level({String? folder, String path = ''}) async =>
        folderLevel(await service.list(), await folders.states(),
            folder: folder, path: path);

    List<(String, int, int)> tiles(FolderLevel level) => [
          for (final t in level.folders) (t.name, t.folderCount, t.fileCount),
        ];

    List<String> titles(FolderLevel level) =>
        [for (final f in level.files) f.title];

    const names = [
      'Top.cbz',
      'zines/Z.cbz',
      'Night Harbour/N.cbz',
      'Night Harbour/Old/O1.cbz',
      'Night Harbour/Old/O2.cbz',
    ];

    test('the top level shows folders, Downloaded in app and files opened on '
        'their own', () async {
      await start(downloaded([7, 8]));
      await open(_link, 'Loose.cbz');
      await folder(names);
      await files.addFolder(AddedFolder(
          tree: '$_storage/tree/1A2B-3C4D%3AComics',
          name: 'Comics',
          addedAt: DateTime.utc(2026, 2)));
      await files.addFolder(AddedFolder(
          tree: '$_storage/tree/primary%3AGone',
          name: 'Gone',
          addedAt: DateTime.utc(2026, 3)));
      android.folders['$_storage/tree/1A2B-3C4D%3AComics'] = [];
      android.folders[_tree] = [
        for (final n in names)
          foundEntry(_inFolder(n), found(n).name, path: found(n).path),
      ];
      await folders.scan();

      final top = await level();

      expect(tiles(top), [
        ('Downloaded in app', 0, 2),
        ('Download/Comics', 2, 1),
        ('SD card/Comics', 0, 0),
      ]);
      expect([for (final t in top.folders) t.folder],
          ['app', _tree, '$_storage/tree/1A2B-3C4D%3AComics']);
      expect(titles(top), ['Loose']);
    });

    test('with no downloads there is no tile for them', () async {
      await start();
      await folder(['a.cbz']);

      expect(tiles(await level()), [('Download/Comics', 0, 1)]);
    });

    test('inside a folder, its subfolders then its files', () async {
      await start(downloaded([7]));
      await folder(names);

      final inside = await level(folder: _tree);

      expect(tiles(inside), [('Night Harbour', 1, 1), ('zines', 0, 1)]);
      expect([for (final t in inside.folders) (t.folder, t.path)],
          [(_tree, 'Night Harbour'), (_tree, 'zines')]);
      expect(titles(inside), ['Top']);

      final deeper = await level(folder: _tree, path: 'Night Harbour');
      expect(tiles(deeper), [('Old', 0, 2)]);
      expect(deeper.folders.single.path, 'Night Harbour/Old');
      expect(titles(deeper), ['N']);

      final app = await level(folder: 'app');
      expect(app.folders, isEmpty);
      expect(titles(app), ['The Foundry #1']);
    });
  });

  test('downloads and opened files appear together, one card each', () async {
    await start(downloaded([7]));
    await open(_link, 'Salt and Static.cbz', fingerprint: 'abc');

    final listed = await service.list();

    expect([for (final f in listed) f.title],
        ['Salt and Static', 'The Foundry #1']);
    final download = listed.last;
    expect(download.isDownload, isTrue);
    expect(download.issueId, 7);
    expect(download.fileName, 'The Foundry 1.cbz');
    expect(download.shortLocation, 'In app');
    expect(download.pageCount, 3);
    final file = listed.first;
    expect(file.isDownload, isFalse);
    expect(file.fileName, 'Salt and Static.cbz');
    expect(file.shortLocation, 'On this device');
    expect(file.pageCount, 10);
    expect(file.sizeBytes, 2048);
    expect(file.coverPath, '/covers/abc.png');
  });

  test('a download without a number is titled by its series', () async {
    await start({
      'downloaded_issues': [manifestEntry(7, number: null)],
    });

    expect((await only()).title, 'The Foundry');
    expect((await only()).fileName, 'The Foundry.cbz');
  });

  // The name the file would be given on the device, so without the characters
  // a file name can't hold.
  test("a download's file name is its series and number", () async {
    for (final (series, number, name) in [
      ("Assassin's Creed: Homecoming", '2', "Assassin's Creed - Homecoming 2.cbz"),
      ('AC/DC', '1/2', 'AC-DC 1-2.cbz'),
      ('What? "Now" <Then> | *', null, "What- -Now- -Then- - -.cbz"),
    ]) {
      await start({
        'downloaded_issues': [
          manifestEntry(7, series: series, number: number)
        ],
      });

      expect((await only()).fileName, name, reason: series);
    }
  });

  test('a download is Server + Device, Device Only once the server lacks it',
      () async {
    await start(downloaded([7]));
    expect((await only()).status, LocalStatus.serverAndDevice);

    await start(downloaded([7], notOnServer: true));
    expect((await only()).status, LocalStatus.deviceOnly);
  });

  test('an opened file is Not checked yet', () async {
    await start();
    await open(_link, 'a.cbz');

    expect((await only()).status, LocalStatus.notChecked);
  });

  test('an unsent download shows as not synced, an opened file never does',
      () async {
    await start(downloaded([7, 8]));
    store.recordProgress(7, currentPage: 1, status: 'reading');
    store.saveFromServer(8, currentPage: 1, status: 'reading');
    await open(_link, 'z.cbz', fingerprint: 'abc');
    await library.save(comic('abc', page: 2, status: 'reading'));

    final unsent = {
      for (final f in await service.list()) f.issueId ?? f.fileName: f.notSynced
    };

    expect(unsent, {7: true, 8: false, 'z.cbz': false});
  });

  test('progress comes from the saved record', () async {
    await start(downloaded([7]));
    store.recordProgress(7, currentPage: 2, status: 'reading');
    await open(_link, 'z.cbz', fingerprint: 'abc');
    await library.save(comic('abc', page: 5, status: 'reading'));

    final listed = {
      for (final f in await service.list()) f.issueId ?? f.fileName: f
    };

    expect(listed[7]!.currentPage, 2);
    expect(listed[7]!.readState, 'reading');
    expect(listed[7]!.progressPercent, 67);
    expect(listed['z.cbz']!.currentPage, 5);
    expect(listed['z.cbz']!.progressPercent, 50);
  });

  test('an older place saved by path is used until there is a record', () async {
    await start({
      ...downloaded([7]),
      'local_progress:/nowhere/7.cbz': '2/3',
      'local_progress:$_link': '4/10',
    });
    await open(_link, 'z.cbz');

    final listed = {
      for (final f in await service.list()) f.issueId ?? f.fileName: f
    };

    expect((listed[7]!.currentPage, listed[7]!.readState),
        (2, 'read'));
    expect((listed['z.cbz']!.currentPage, listed['z.cbz']!.readState),
        (4, 'reading'));
  });

  test('recently read first, then by title', () async {
    await start({
      'downloaded_issues': [
        manifestEntry(1, series: 'beta'),
        manifestEntry(2, series: 'Gamma'),
      ],
    });
    // Opened and taken from the server, never read.
    store.saveFromServer(2, currentPage: 0, status: 'unread');
    await open('content://x/a', 'Alpha.cbz');
    await open('content://x/old', 'Old.cbz', fingerprint: 'old');
    await library.save(comic('old',
        page: 2, status: 'reading', readAt: DateTime.utc(2026, 1, 1)));
    await open('content://x/new', 'New.cbz', fingerprint: 'new');
    await library.save(comic('new',
        page: 2, status: 'reading', readAt: DateTime.utc(2026, 6, 1)));

    expect([for (final f in await service.list()) f.title],
        ['New', 'Old', 'Alpha', 'beta #1', 'Gamma #1']);
  });

  test('a file without details still lists, by name', () async {
    await start();
    await open(_link, 'Unread one.cbz');

    final file = await only();

    expect(file.title, 'Unread one');
    expect(file.pageCount, isNull);
    expect(file.coverPath, isNull);
    expect(file.readState, 'unread');
    expect(file.progressPercent, 0);
  });

  test("a saved place that can't be read leaves the card unread", () async {
    await start();
    await open(_link, 'a.cbz', fingerprint: 'abc');
    library.failsToFind = true;

    expect((await only()).readState, 'unread');
  });

  test("a download's details count only for the copy they were read from",
      () async {
    await start(downloaded([7]));
    final stamp = DateTime.utc(2026).millisecondsSinceEpoch;
    await files.saveDetails(FileDetails(
        location: '/nowhere/7.cbz', stamp: stamp - 1, coverPath: '/old.png'));
    expect((await only()).coverPath, isNull);
    expect((await only()).stamp, stamp);

    await files.saveDetails(FileDetails(
        location: '/nowhere/7.cbz', stamp: stamp, coverPath: '/new.png'));
    expect((await only()).coverPath, '/new.png');
  });

  test('one card can be rebuilt on its own', () async {
    await start(downloaded([7]));
    await open(_link, 'a.cbz', fingerprint: 'abc');

    expect((await service.file(_link))!.title, 'a');
    expect((await service.file('/nowhere/7.cbz'))!.issueId, 7);
    expect(await service.file('content://x/unlisted'), isNull);
  });

  test("downloads list even if the opened files can't be read", () async {
    await start(downloaded([7]));
    files.failsToList = true;

    expect((await only()).issueId, 7);
  });

  test('each filter keeps only its status; All keeps everything', () async {
    await start({
      'downloaded_issues': [
        manifestEntry(1),
        jsonEncode({
          ...jsonDecode(manifestEntry(2)) as Map<String, dynamic>,
          'notOnServer': true,
        }),
      ],
    });
    await open(_link, 'a.cbz');
    final all = await service.list();

    expect(filterFiles(all, LocalFilter.all), hasLength(3));
    for (final (filter, status) in [
      (LocalFilter.serverAndDevice, LocalStatus.serverAndDevice),
      (LocalFilter.deviceOnly, LocalStatus.deviceOnly),
      (LocalFilter.notChecked, LocalStatus.notChecked),
    ]) {
      expect([for (final f in filterFiles(all, filter)) f.status], [status]);
    }
  });

  test('search matches title or file name, ignoring case', () async {
    await start(downloaded([7]));
    await open(_link, 'Paper Moons 02.cbz');
    final all = await service.list();

    expect([for (final f in searchFiles(all, 'foundry')) f.issueId], [7]);
    expect([for (final f in searchFiles(all, ' FOUNDRY 1.CBZ ')) f.issueId], [7]);
    expect([for (final f in searchFiles(all, 'moons')) f.title],
        ['Paper Moons 02']);
    expect(searchFiles(all, ''), hasLength(2));
    expect(searchFiles(all, 'nothing'), isEmpty);
  });

  test('marking a download queues it from page 0', () async {
    // A place the server has had for a while. Saved with times in the past: a
    // change in the same clock tick as a save would read as already sent.
    final before = DateTime.utc(2026).toIso8601String();
    await start({
      ...downloaded([7]),
      'pending_progress': [
        jsonEncode({
          'issueId': 7,
          'currentPage': 2,
          'status': 'reading',
          'updatedAt': before,
          'syncedAt': before,
        }),
      ],
    });

    await service.markRead(await only(), read: true);

    final queued = store.dirtyItems().single;
    expect((queued.issueId, queued.currentPage, queued.status), (7, 0, 'read'));
    expect((await only()).readState, 'read');

    await service.markRead(await only(), read: false);
    expect(store.dirtyItems().single.status, 'unread');
  });

  test('marking an opened file saves its place with the time and queues '
      'nothing',
      () async {
    await start();
    await open(_link, 'a.cbz', fingerprint: 'abc');
    final readAt = DateTime.utc(2026, 1, 1);
    await library.save(comic('abc', page: 5, status: 'reading', readAt: readAt));

    await service.markRead(await only(), read: true);

    final saved = library.comics['abc']!;
    expect((saved.currentPage, saved.status), (0, 'read'));
    // So that the mark is carried to the server if the file is matched later.
    expect(saved.lastReadAt!.isAfter(readAt), isTrue);
    expect(store.dirtyItems(), isEmpty);
  });

  test('marking a file never read before saves a place for it', () async {
    await start();
    await open(_link, 'a.cbz', fingerprint: 'abc');

    await service.markRead(await only(), read: true);

    final saved = library.comics['abc']!;
    expect((saved.status, saved.pageCount, saved.name, saved.location),
        ('read', 10, 'a.cbz', _link));
  });

  test('removing a file releases its link and keeps its place', () async {
    await start();
    await open(_link, 'a.cbz', fingerprint: 'abc');
    await library.save(comic('abc', page: 5, status: 'reading'));

    await service.removeFromList(await only());

    expect(await service.list(), isEmpty);
    expect(android.argumentsOf('releaseAccess'), [_link]);
    expect(library.comics['abc']!.currentPage, 5);
  });

  test('deleting a download takes it off the list', () async {
    await start(downloaded([7]));

    await service.deleteDownload(await only());

    expect(await service.list(), isEmpty);
    expect(downloads.list(), isEmpty);
  });
}
