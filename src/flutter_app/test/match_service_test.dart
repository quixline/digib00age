// Asking the server about the files on this device, and what is shown for its
// answers (v2.8 Item 4).
import 'dart:async';
import 'dart:convert';

import 'package:digib00age/models/local_file.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/folder_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/services/match_service.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _tree = 'content://x/tree/comics';
String _link(String name) => '$_tree/$name';

ServerDetails _server(
  int id, {
  String series = 'The Foundry',
  String? number = '1',
  int? pageCount = 3,
  bool favorite = false,
  String readStatus = 'unread',
  int currentPage = 0,
  DateTime? lastReadAt,
}) =>
    ServerDetails(
      issueId: id,
      series: series,
      number: number,
      pageCount: pageCount,
      favorite: favorite,
      readStatus: readStatus,
      currentPage: currentPage,
      lastReadAt: lastReadAt,
    );

class _CountingStore extends SyncStore {
  _CountingStore(super.prefs);

  var finds = 0;

  @override
  PendingProgress? find(int issueId) {
    finds++;
    return super.find(issueId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsService settings;
  late FakeApi api;
  late DownloadService downloads;
  late _CountingStore store;
  late MemoryDeviceLibrary library;
  late MemoryFileCatalogue files;
  late MemoryMatchStore matches;
  late LocalFilesService local;
  late MatchService matcher;
  late MatchedCopies copies;

  Future<void> start([Map<String, Object> prefs = const {}]) async {
    settings = await loadSettings(prefs);
    api = FakeApi();
    final io = FakeDescriptors();
    FakeDeviceChannel(io);
    final localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    downloads = DownloadService(api, settings, localCbz);
    store = _CountingStore(settings.prefs);
    library = MemoryDeviceLibrary();
    files = MemoryFileCatalogue();
    matches = MemoryMatchStore();
    local = LocalFilesService(
      settings: settings,
      downloads: downloads,
      syncStore: store,
      library: library,
      files: files,
      folders: FolderService(DeviceFolders(onAndroid: true), files),
      localCbz: localCbz,
      matches: matches,
    );
    copies = MatchedCopies(
      api: api,
      settings: settings,
      syncStore: store,
      downloads: downloads,
      library: library,
      files: files,
      matches: matches,
    );
    matcher = MatchService(
      copies: copies,
      api: api,
      settings: settings,
      downloads: downloads,
      syncStore: store,
      local: local,
      matches: matches,
    );
  }

  Map<String, Object> downloaded(List<int> ids,
          {Map<String, Object> also = const {}}) =>
      {
        'downloaded_issues': [
          for (final id in ids)
            jsonEncode({
              ...jsonDecode(manifestEntry(id)) as Map<String, dynamic>,
              ...also,
            }),
        ],
      };

  // Files in the added folder, each read, with its name as its fingerprint.
  Future<void> folder(Iterable<String> prints) async {
    await files.addFolder(AddedFolder(
        tree: _tree, name: 'Comics', addedAt: DateTime.utc(2026)));
    await files.replaceFolderFiles(_tree, [
      for (final name in prints)
        FoundFile(
            location: _link(name),
            name: '$name.cbz',
            path: '',
            size: 10,
            modified: 1),
    ]);
    for (final name in prints) {
      await files.saveDetails(FileDetails(
          location: _link(name),
          sizeBytes: 10,
          stamp: 1,
          pageCount: 3,
          fingerprint: name));
    }
  }

  // A server holding [issues], the fingerprints in [has] among them.
  void serve({
    Map<String, int> has = const {},
    List<ServerDetails> issues = const [],
    bool complete = true,
  }) =>
      api.onMatch = (prints, ids) async {
        final found = {
          for (final p in prints)
            if (has[p] != null) p: has[p]!,
        };
        final wanted = {...ids, ...found.values};
        return MatchReply(
          files: found,
          issues: [
            for (final i in issues)
              if (wanted.contains(i.issueId)) i,
          ],
          complete: complete,
        );
      };

  Future<Map<String, LocalFile>> cards() async =>
      {for (final f in await local.list()) f.fileName: f};

  Future<LocalFile> only() async => (await local.list()).single;

  test('a matched file is Server + Device with the server\'s title', () async {
    await start();
    await folder(['moons']);
    await library.save(const DeviceComic(
        fingerprint: 'moons',
        name: 'moons.cbz',
        location: 'x',
        pageCount: 3,
        currentPage: 1,
        status: 'reading'));
    serve(has: {'moons': 7}, issues: [
      _server(7,
          series: 'Paper Moons',
          number: '2',
          favorite: true,
          readStatus: 'read')
    ]);

    expect(await matcher.checkAll(), isTrue);

    final card = await only();
    expect(card.status, LocalStatus.serverAndDevice);
    expect((card.title, card.fileName), ('Paper Moons #2', 'moons.cbz'));
    expect((card.favorite, card.server!.issueId), (true, 7));
    // Not a download, and the place read on the tablet is what shows.
    expect((card.issueId, card.isDownload), (null, false));
    expect((card.currentPage, card.readState), (1, 'reading'));
    expect(settings.matchCheckedAt, isNotNull);
    final rebuilt = (await local.file(_link('moons')))!;
    expect((rebuilt.title, rebuilt.status, rebuilt.favorite),
        ('Paper Moons #2', LocalStatus.serverAndDevice, true));
  });

  test('a single issue\'s title has no number, and an opened file matches too',
      () async {
    await start();
    await files.addOpened(OpenedFile(
        location: 'content://x/1', name: 'a.cbz', addedAt: DateTime.utc(2026)));
    await files.saveDetails(
        const FileDetails(location: 'content://x/1', fingerprint: 'a'));
    serve(has: {'a': 7}, issues: [_server(7, series: 'One Shot', number: null)]);

    await matcher.checkAll();

    expect((await only()).title, 'One Shot');
    expect((await local.file('content://x/1'))!.title, 'One Shot');
  });

  test('Device Only once the server is complete', () async {
    await start();
    await folder(['zine']);
    serve();

    await matcher.checkAll();

    final card = await only();
    expect(card.status, LocalStatus.deviceOnly);
    expect((card.title, card.server), ('zine', null));
  });

  test('still Not checked yet while it isn\'t, and an earlier none is cleared',
      () async {
    await start();
    await folder(['zine', 'moons']);
    serve();
    await matcher.checkAll();
    serve(
        has: {'moons': 7},
        issues: [_server(7)],
        complete: false);

    expect(await matcher.checkAll(), isTrue);

    final listed = await cards();
    expect(listed['zine.cbz']!.status, LocalStatus.notChecked);
    expect(listed['moons.cbz']!.status, LocalStatus.serverAndDevice);
    expect(matches.files.keys, ['moons']);
  });

  test('a server without the endpoint leaves files Not checked yet', () async {
    await start();
    await folder(['zine']);

    expect(await matcher.checkAll(), isFalse);

    expect((await only()).status, LocalStatus.notChecked);
    expect(matches.files, isEmpty);
    expect(settings.matchCheckedAt, isNull);
  });

  test('with no server set, nothing is asked (v2.17 Item 6)', () async {
    await start(downloaded([7]));
    await folder(['a', 'b']);
    serve();
    api.baseUrl = '';

    expect(await matcher.checkAll(), isFalse);

    expect(api.matchCalls, isEmpty);
  });

  test('1,200 files go in three calls', () async {
    await start(downloaded([7]));
    await folder([for (var i = 0; i < 1200; i++) 'f$i']);
    serve();

    await matcher.checkAll();

    expect([
      for (final c in api.matchCalls)
        c.fingerprints.length + c.issueIds.length
    ], [500, 500, 201]);
    expect(api.matchCalls.expand((c) => c.fingerprints).toSet(), hasLength(1200));
    expect(api.matchCalls.expand((c) => c.issueIds), [7]);
    expect(matches.files, hasLength(1200));
  });

  test('a failed second call keeps the first\'s answers', () async {
    await start();
    await folder([for (var i = 0; i < 1200; i++) 'f$i']);
    api.onMatch = (prints, ids) async {
      if (api.matchCalls.length > 1) throw ApiException(500, '');
      return const MatchReply();
    };

    expect(await matcher.checkAll(), isTrue);

    expect(api.matchCalls, hasLength(2));
    expect(matches.files, hasLength(500));
  });

  test('answers show with no server', () async {
    await start();
    await folder(['moons']);
    serve(has: {'moons': 7}, issues: [_server(7)]);
    await matcher.checkAll();
    final at = settings.matchCheckedAt;
    api.onMatch = (_, _) async => throw Exception('offline');

    expect(await matcher.checkAll(), isFalse);

    expect((await only()).status, LocalStatus.serverAndDevice);
    expect(settings.matchCheckedAt, at);
  });

  test('changing the address forgets them', () async {
    await start();
    await folder(['moons']);
    serve(has: {'moons': 7}, issues: [_server(7)]);
    expect(await matcher.forgetIfServerChanged(), isFalse);
    await matcher.checkAll();
    expect(await matcher.forgetIfServerChanged(), isFalse);
    expect(matches.files, isNotEmpty);

    settings.serverUrl = 'http://elsewhere:9800';

    expect(await matcher.forgetIfServerChanged(), isTrue);
    expect(matches.files, isEmpty);
    expect(matches.issues, isEmpty);
    expect(settings.matchCheckedAt, isNull);
    expect((await only()).status, LocalStatus.notChecked);
  });

  test('nothing is kept from a reply that outlives the address', () async {
    await start(downloaded([7]));
    await folder(['moons']);
    final reply = Completer<MatchReply>();
    api.onMatch = (_, _) => reply.future;
    final check = matcher.checkAll();
    await pumpEventQueue();

    api.baseUrl = 'http://elsewhere:9800';
    settings.serverUrl = api.baseUrl;
    reply.complete(MatchReply(files: {
      'moons': 7
    }, issues: [
      _server(7, readStatus: 'reading', currentPage: 2)
    ]));

    expect(await check, isFalse);
    expect(matches.files, isEmpty);
    expect(matches.issues, isEmpty);
    expect(store.find(7), isNull);
    expect(settings.matchCheckedAt, isNull);
  });

  test('a late reply from the old address is dropped', () async {
    await start();
    await folder(['moons']);
    final reply = Completer<MatchReply>();
    api.onMatch = (_, _) => reply.future;
    final first = matcher.checkAll();
    await pumpEventQueue();

    // The address changes, and a check is asked for, while the old one waits.
    api.baseUrl = 'http://elsewhere:9800';
    settings.serverUrl = api.baseUrl;
    final asked = <String>[];
    api.onMatch = (prints, _) async {
      asked.add(api.baseUrl);
      return const MatchReply();
    };
    final second = matcher.checkAll();
    reply.complete(MatchReply(files: {'moons': 7}, issues: [_server(7)]));
    await Future.wait([first, second]);

    expect(asked, ['http://elsewhere:9800']);
    expect(matches.files['moons']!.issueId, isNull);
    expect(matches.issues, isEmpty);
  });

  test('calls made during a check share it, and one more pass follows',
      () async {
    await start();
    await folder(['a']);
    final reply = Completer<MatchReply>();
    api.onMatch = (_, _) => reply.future;
    final first = matcher.checkAll();
    await pumpEventQueue();
    final others = [matcher.checkAll(), matcher.checkAll()];
    await pumpEventQueue();
    expect(api.matchCalls, hasLength(1));

    api.onMatch = (_, _) async => const MatchReply();
    reply.complete(const MatchReply(complete: false));

    expect(await Future.wait([first, ...others]), [true, true, true]);
    expect(api.matchCalls, hasLength(2));
  });

  test('only what is new is asked about by checkNew', () async {
    await start(downloaded([7]));
    await folder(['old']);
    serve(issues: [_server(7)]);
    await matcher.checkAll();
    await folder(['old', 'new']);
    api.matchCalls.clear();

    await matcher.checkNew();

    expect(api.matchCalls.single.fingerprints, ['new']);
    expect(api.matchCalls.single.issueIds, isEmpty);
    api.matchCalls.clear();
    expect(await matcher.checkNew(), isFalse);
    expect(api.matchCalls, isEmpty);
  });

  test('checking again with nothing new returns false', () async {
    await start(downloaded([7]));
    await folder(['moons', 'zine']);
    serve(has: {
      'moons': 8
    }, issues: [
      _server(7,
          readStatus: 'reading',
          currentPage: 1,
          lastReadAt: DateTime.utc(2026, 11, 1)),
      _server(8, series: 'Paper Moons'),
    ]);
    expect(await matcher.checkAll(), isTrue);

    expect(await matcher.checkAll(), isFalse);
    expect(await matcher.checkNew(), isFalse);
  });

  group('matched files', () {
    final readThen = DateTime.utc(2026, 11, 1, 9);

    DeviceComic comic({int page = 0, String status = 'unread', DateTime? at}) =>
        DeviceComic(
            fingerprint: 'moons',
            name: 'moons.cbz',
            location: _link('moons'),
            pageCount: 3,
            currentPage: page,
            status: status,
            lastReadAt: at);

    // The server has the file as issue 8, read as far as [page].
    void readOnServer({int page = 2, DateTime? at}) => serve(has: {
          'moons': 8
        }, issues: [
          _server(8,
              series: 'Paper Moons',
              readStatus: page == 0 ? 'unread' : 'reading',
              currentPage: page,
              lastReadAt: at ?? readThen)
        ]);

    test('a first match queues the tablet\'s place', () async {
      await start();
      await folder(['moons']);
      await library.save(comic(page: 1, status: 'reading', at: readThen));
      readOnServer();

      expect(await matcher.checkAll(), isTrue);

      final record = store.find(8)!;
      expect((record.currentPage, record.updatedAt, record.isDirty),
          (1, readThen, true));
      final card = await only();
      expect((card.linkedIssueId, card.currentPage, card.notSynced),
          (8, 1, true));
    });

    test('a never-read matched file takes the server\'s place', () async {
      await start();
      await folder(['moons']);
      await library.save(comic());
      readOnServer();

      await matcher.checkAll();

      final card = await only();
      expect((card.currentPage, card.readState, card.lastReadAt),
          (2, 'reading', readThen));
      expect(store.dirtyItems(), isEmpty);
    });

    test('a later place from the server is taken at the next check', () async {
      await start();
      await folder(['moons']);
      readOnServer(page: 1);
      await matcher.checkAll();
      readOnServer(page: 2, at: DateTime.utc(2026, 11, 2));

      expect(await matcher.checkAll(), isTrue);

      expect(store.find(8)!.currentPage, 2);
    });

    test('unsent progress is kept', () async {
      await start();
      await folder(['moons']);
      readOnServer(page: 0);
      await matcher.checkAll();
      store.recordProgress(8, currentPage: 1, status: 'reading');
      readOnServer();

      await matcher.checkAll();

      expect(store.find(8)!.currentPage, 1);
      expect(store.dirtyItems(), hasLength(1));
    });

    test('progress read during the check is kept', () async {
      await start();
      await folder(['moons']);
      readOnServer(page: 0);
      await matcher.checkAll();
      final reply = Completer<MatchReply>();
      api.onMatch = (_, _) => reply.future;
      final check = matcher.checkAll();
      await pumpEventQueue();

      // Read and sent while the answer was on its way.
      store.saveFromServer(8, currentPage: 1, status: 'reading');
      reply.complete(MatchReply(files: {
        'moons': 8
      }, issues: [
        _server(8, readStatus: 'reading', currentPage: 2)
      ]));
      await check;

      expect(store.find(8)!.currentPage, 1);
    });

    test('a match the server takes back leaves the place on the tablet',
        () async {
      await start();
      await folder(['moons']);
      readOnServer();
      await matcher.checkAll();
      serve();

      await matcher.checkAll();

      expect(store.all(), isEmpty);
      expect(copies.links.all(), isEmpty);
      final card = await only();
      expect((card.linkedIssueId, card.currentPage, card.status),
          (null, 2, LocalStatus.deviceOnly));
    });

    test('checking many linked files reads the records once a batch',
        () async {
      await start();
      await folder([for (var i = 0; i < 50; i++) 'f$i']);
      serve(has: {
        for (var i = 0; i < 50; i++) 'f$i': 100 + i
      }, issues: [
        for (var i = 0; i < 50; i++)
          _server(100 + i,
              readStatus: 'reading', currentPage: 1, lastReadAt: readThen)
      ]);
      await matcher.checkAll();
      store.finds = 0;

      await matcher.checkAll();

      // One record at a time would unpack them all for each file.
      expect(store.finds, 0);
      expect(store.all(), hasLength(50));
    });

    test('changing the address breaks links and keeps places', () async {
      await start();
      await folder(['moons']);
      expect(await matcher.forgetIfServerChanged(), isFalse);
      readOnServer();
      await matcher.checkAll();

      settings.serverUrl = 'http://elsewhere:9800';
      await matcher.forgetIfServerChanged();

      expect(copies.links.all(), isEmpty);
      expect(store.all(), isEmpty);
      expect(library.comics['moons']!.currentPage, 2);
    });
  });

  group('downloads', () {
    final readAt = DateTime.utc(2026, 11, 1, 9);

    ServerDetails readThere({String series = 'The Foundry', int? pages = 3}) =>
        _server(7,
            series: series,
            pageCount: pages,
            favorite: true,
            readStatus: 'reading',
            currentPage: 2,
            lastReadAt: readAt);

    test('a download takes the server\'s place, dated by when it was read',
        () async {
      await start(downloaded([7]));
      serve(issues: [readThere()]);

      await matcher.checkAll();

      final card = await only();
      expect((card.currentPage, card.readState, card.lastReadAt),
          (2, 'reading', readAt));
      expect((card.favorite, card.notSynced), (true, false));
      expect(card.title, 'The Foundry #1');
      expect(store.dirtyItems(), isEmpty);
      expect((await local.file(card.location))!.favorite, isTrue);
    });

    test('one never read anywhere gets no place', () async {
      await start(downloaded([7]));
      serve(issues: [_server(7)]);

      await matcher.checkAll();

      expect(store.find(7), isNull);
    });

    test('a place the server can\'t date is not shown as just read', () async {
      await start(downloaded([7]));
      serve(issues: [_server(7, readStatus: 'read')]);

      await matcher.checkAll();

      expect(store.find(7)!.status, 'read');
      expect(store.find(7)!.updatedAt, DateTime.utc(2026));
    });

    test('unsent progress is kept', () async {
      await start(downloaded([7]));
      store.recordProgress(7, currentPage: 1, status: 'reading');
      serve(issues: [readThere()]);

      await matcher.checkAll();

      expect(store.find(7)!.currentPage, 1);
      expect(store.dirtyItems(), hasLength(1));
    });

    test('progress read during the check is kept', () async {
      await start(downloaded([7]));
      final reply = Completer<MatchReply>();
      api.onMatch = (_, _) => reply.future;
      final check = matcher.checkAll();
      await pumpEventQueue();

      // Read and sent while the answer was on its way.
      store.saveFromServer(7, currentPage: 1, status: 'reading');
      reply.complete(MatchReply(issues: [readThere()]));
      await check;

      expect(store.find(7)!.currentPage, 1);
    });

    test('another comic\'s details and place are ignored', () async {
      await start(downloaded([7]));
      // The id is now a comic with another name and page count, which a folder
      // file matches.
      await folder(['other']);
      serve(
          has: {'other': 7},
          issues: [readThere(series: 'Other', pages: 40)]);

      await matcher.checkAll();

      final listed = await cards();
      final download = listed['The Foundry 1.cbz']!;
      expect((download.server, download.favorite), (null, false));
      expect(store.find(7), isNull);
      expect(listed['other.cbz']!.favorite, isTrue);
      expect((await local.file(download.location))!.server, isNull);
    });

    for (final flag in ['notOnServer', 'otherComic']) {
      test('a download marked $flag is Device Only and isn\'t asked about',
          () async {
        await start(downloaded([7], also: {flag: true}));
        matches.issues[7] = readThere();
        serve();

        await matcher.checkAll();

        final card = await only();
        expect((card.status, card.server), (LocalStatus.deviceOnly, null));
        expect(api.matchCalls, isEmpty);
      });
    }
  });

  test('a store that can\'t be written changes nothing and says so', () async {
    await start();
    await folder(['moons']);
    serve();
    matches.failsToSave = true;

    expect(await matcher.checkAll(), isFalse);
    expect(settings.matchCheckedAt, isNull);
  });

  test('answers that can\'t be read leave files Not checked yet', () async {
    await start(downloaded([7]));
    await folder(['moons']);
    matches.failsToRead = true;

    final listed = await cards();

    expect(listed['moons.cbz']!.status, LocalStatus.notChecked);
    expect(listed['The Foundry 1.cbz']!.status, LocalStatus.serverAndDevice);
  });

  test('a thousand files are listed with each store read once', () async {
    await start();
    await folder([for (var i = 0; i < 1000; i++) 'f$i']);
    files.detailsReads = files.allDetailsReads = 0;

    await local.list();

    expect((files.allDetailsReads, files.detailsReads), (1, 0));
    expect((library.allReads, library.finds), (1, 0));
    expect((matches.allReads, matches.singleReads), (2, 0));
  });
}
