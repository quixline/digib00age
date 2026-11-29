// The list behind the Local files page (v2.8 Item 2).
import 'dart:convert';

import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _link = 'content://docs/comic';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsService settings;
  late DownloadService downloads;
  late SyncStore store;
  late MemoryDeviceLibrary library;
  late MemoryFileCatalogue files;
  late FakeDeviceChannel android;
  late LocalFilesService service;

  Future<void> start([Map<String, Object> prefs = const {}]) async {
    settings = await loadSettings(prefs);
    final io = FakeDescriptors();
    android = FakeDeviceChannel(io);
    final localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    downloads = DownloadService(FakeApi(), settings, localCbz);
    store = SyncStore(settings.prefs);
    library = MemoryDeviceLibrary();
    files = MemoryFileCatalogue();
    service = LocalFilesService(
      settings: settings,
      downloads: downloads,
      syncStore: store,
      library: library,
      files: files,
      localCbz: localCbz,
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

  test('marking an opened file changes its saved place and queues nothing',
      () async {
    await start();
    await open(_link, 'a.cbz', fingerprint: 'abc');
    final readAt = DateTime.utc(2026, 1, 1);
    await library.save(comic('abc', page: 5, status: 'reading', readAt: readAt));

    await service.markRead(await only(), read: true);

    final saved = library.comics['abc']!;
    expect((saved.currentPage, saved.status), (0, 'read'));
    // Marking isn't reading.
    expect(saved.lastReadAt, readAt);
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
