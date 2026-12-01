// Making, breaking and confirming the links between matched files and server
// issues, and what happens to a reading place on the way (v2.8 Item 5).
import 'dart:async';
import 'dart:convert';

import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/match_store.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _tree = 'content://x/tree/comics';

ServerDetails _server(int id, {String series = 'Paper Moons', String? number}) =>
    ServerDetails(issueId: id, series: series, number: number ?? '$id');

DeviceComic _comic(String print,
        {int page = 0, String status = 'unread', DateTime? readAt}) =>
    DeviceComic(
      fingerprint: print,
      name: '$print.cbz',
      location: '/x/$print.cbz',
      pageCount: 10,
      currentPage: page,
      status: status,
      lastReadAt: readAt,
    );

void main() {
  late SettingsService settings;
  late FakeApi api;
  late DownloadService downloads;
  late SyncStore store;
  late MemoryDeviceLibrary library;
  late MemoryFileCatalogue files;
  late MemoryMatchStore matches;
  late MatchedCopies copies;

  Future<void> start([Map<String, Object> prefs = const {}]) async {
    settings = await loadSettings(prefs);
    api = FakeApi();
    downloads = DownloadService(api, settings, LocalCbzService());
    store = SyncStore(settings.prefs);
    library = MemoryDeviceLibrary();
    files = MemoryFileCatalogue();
    matches = MemoryMatchStore();
    copies = MatchedCopies(
      api: api,
      settings: settings,
      syncStore: store,
      downloads: downloads,
      library: library,
      files: files,
      matches: matches,
    );
  }

  setUp(start);

  Map<String, Object> downloaded(int id, {Map<String, Object> also = const {}}) =>
      {
        'downloaded_issues': [
          jsonEncode({
            ...jsonDecode(manifestEntry(id)) as Map<String, dynamic>,
            ...also,
          }),
        ],
      };

  // The saved answer and details a match check leaves behind.
  void answered(String print, int? id) {
    matches.files[print] = FileAnswer(id);
    if (id != null) matches.issues[id] = _server(id);
  }

  void serve(Map<String, int> has, {bool complete = true}) =>
      api.onMatch = (prints, ids) async {
        final found = {
          for (final p in prints)
            if (has[p] != null) p: has[p]!,
        };
        return MatchReply(
          files: found,
          issues: [for (final id in found.values) _server(id)],
          complete: complete,
        );
      };

  // v2.8 Item 6: a download moved into a folder.
  group('a download moved out of the app', () {
    const location = 'content://x/tree/comics/Paper Moons 7.cbz';

    // The download of issue 7, which the server has described.
    Future<void> held(
        {Map<String, Object> also = const {},
        Map<String, Object> prefs = const {},
        bool answeredByServer = true}) async {
      await start({...downloaded(7, also: also), ...prefs});
      if (answeredByServer) {
        matches.issues[7] =
            _server(7, series: 'The Foundry', number: '1');
      }
    }

    Future<void> adopt() => copies.adopt(downloads.findByIssueId(7)!,
        fingerprint: 'moons',
        location: location,
        name: 'The Foundry 1.cbz');

    SyncService syncing() =>
        SyncService(api, store, settings, downloads, copies: copies);

    // The server takes what it is sent.
    void takes() => api.onSync = (payload) async => {
          'results': [
            for (final item in payload['items'] as List)
              {'issue_id': item['issue_id'], 'outcome': 'applied'},
          ],
        };

    test('is linked and keeps its record', () async {
      await held();
      store.recordProgress(7, currentPage: 2, status: 'reading');

      await adopt();

      expect(downloads.findByIssueId(7), isNull);
      expect(copies.links.find(7)!.fingerprint, 'moons');
      expect(store.find(7)!.currentPage, 2);
      expect(matches.files['moons']!.issueId, 7);
    });

    test("sends what was waiting only once the server confirms the file",
        () async {
      await held();
      store.recordProgress(7, currentPage: 2, status: 'reading');
      takes();
      serve({}, complete: false);
      await adopt();
      final sync = syncing();

      await sync.syncNow();
      expect(api.syncPayloads, isEmpty);

      serve({'moons': 7});
      await sync.syncNow();
      expect(api.syncPayloads, hasLength(1));
    });

    test('keeps its link when the links are checked again', () async {
      await held();
      await adopt();

      await copies.reconcile();

      expect(copies.links.find(7)!.fingerprint, 'moons');
    });

    test('carries what follows it to the link', () async {
      await held(also: {
        'volume': 2,
        'nextIssueId': 8,
        'nextNumber': '2',
        'nextChecked': true,
      });

      await adopt();

      final link = copies.links.find(7)!;
      expect(
          (link.volume, link.nextIssueId, link.nextNumber, link.nextChecked),
          (2, 8, '2', true));
    });

    test('that the server no longer has leaves its place on the file',
        () async {
      await held(also: {'notOnServer': true});
      store.recordProgress(7, currentPage: 2, status: 'reading');
      final readAt = store.find(7)!.updatedAt;

      await adopt();

      expect(downloads.findByIssueId(7), isNull);
      expect(copies.links.all(), isEmpty);
      expect(store.all(), isEmpty);
      final comic = library.comics['moons']!;
      expect(
          (comic.currentPage, comic.status, comic.lastReadAt, comic.location,
              comic.name, comic.pageCount),
          (2, 'reading', readAt, location, 'The Foundry 1.cbz', 3));
    });

    test('whose id is now another comic never sends its place', () async {
      await held(also: {'otherComic': true});
      store.recordProgress(7, currentPage: 2, status: 'reading');
      takes();

      await adopt();
      await syncing().syncNow();

      expect(api.syncPayloads, isEmpty);
      expect(library.comics['moons']!.currentPage, 2);
    });

    test('that was never answered about is linked by a later match, which '
        'queues the place', () async {
      await held(answeredByServer: false);
      store.recordProgress(7, currentPage: 2, status: 'reading');
      final readAt = store.find(7)!.updatedAt;

      await adopt();
      expect(copies.links.all(), isEmpty);
      expect(store.all(), isEmpty);

      expect(await copies.link('moons', _server(7)), isTrue);
      final record = store.find(7)!;
      expect((record.currentPage, record.updatedAt, record.isDirty),
          (2, readAt, true));
    });

    // A download just made hasn't been asked about by any match check.
    test('that was never answered about is asked about, and linked', () async {
      await held(answeredByServer: false);
      store.recordProgress(7, currentPage: 2, status: 'reading');
      serve({'moons': 7});

      await adopt();

      expect(copies.links.find(7)!.fingerprint, 'moons');
      expect(store.find(7)!.currentPage, 2);
      expect(matches.files['moons']!.issueId, 7);
      expect(matches.issues[7], isNotNull);
      expect(api.matchCalls.single.issueIds, [7]);
    });

    test('that the server then says is something else is not linked', () async {
      await held(answeredByServer: false);
      store.recordProgress(7, currentPage: 2, status: 'reading');
      serve({});

      await adopt();

      expect(copies.links.all(), isEmpty);
      expect(library.comics['moons']!.currentPage, 2);
      expect(matches.files['moons']!.issueId, isNull);
    });

    test('is left unanswered by a server still reading its comics', () async {
      await held(answeredByServer: false);
      serve({}, complete: false);

      await adopt();

      expect(copies.links.all(), isEmpty);
      expect(matches.files, isEmpty);
    });

    test("isn't kept waiting for a server that doesn't answer", () async {
      await held(answeredByServer: false);
      store.recordProgress(7, currentPage: 2, status: 'reading');
      api.onMatch = (_, _) => Completer<MatchReply>().future;

      await copies.adopt(downloads.findByIssueId(7)!,
          fingerprint: 'moons',
          location: location,
          name: 'The Foundry 1.cbz',
          wait: const Duration(milliseconds: 10));

      expect(downloads.findByIssueId(7), isNull);
      expect(library.comics['moons']!.currentPage, 2);
    });

    test('is not asked about when the server has already answered', () async {
      await held();

      await adopt();

      expect(api.matchCalls, isEmpty);
    });

    test('is not linked if the file is known to be something else', () async {
      await held();
      matches.files['moons'] = const FileAnswer(null);
      store.recordProgress(7, currentPage: 2, status: 'reading');

      await adopt();

      expect(copies.links.all(), isEmpty);
      expect(library.comics['moons']!.currentPage, 2);
      expect(matches.files['moons']!.issueId, isNull);
    });

    test('leaves another file of the issue its link', () async {
      await held();
      copies.links.put(const MatchedIssue(
          issueId: 7, fingerprint: 'other', series: 'The Foundry'));
      store.recordProgress(7, currentPage: 2, status: 'reading');

      await adopt();

      expect(copies.links.find(7)!.fingerprint, 'other');
      expect(store.find(7)!.currentPage, 2);
      expect(library.comics['moons']!.currentPage, 2);
    });

    test('keeps a newer place already saved for the file', () async {
      await held(also: {'notOnServer': true});
      store.recordProgress(7,
          currentPage: 1, status: 'reading', readAt: DateTime.utc(2026, 1, 1));
      await library.save(_comic('moons',
          page: 6, status: 'reading', readAt: DateTime.utc(2026, 6, 1)));

      await adopt();

      expect(library.comics['moons']!.currentPage, 6);
    });

    test('carries a place saved the old way, by path', () async {
      const key = 'local_progress:/nowhere/7.cbz';
      await held(also: {'notOnServer': true}, prefs: {key: '2/3'});

      await adopt();

      expect(library.comics['moons']!.currentPage, 2);
      expect(settings.prefs.getString(key), isNull);
    });

    test('queues a place saved the old way when it links', () async {
      await held(prefs: {'local_progress:/nowhere/7.cbz': '1/3'});

      await adopt();

      final record = store.find(7)!;
      expect(
          (record.currentPage, record.status, record.updatedAt, record.isDirty),
          (1, 'reading', DateTime.utc(1970), true));
    });

    test("stays a download if the place can't be saved", () async {
      await held(also: {'notOnServer': true});
      store.recordProgress(7, currentPage: 2, status: 'reading');
      library.failsToSave = true;

      await expectLater(adopt(), throwsException);

      expect(downloads.findByIssueId(7), isNotNull);
      expect(store.find(7)!.currentPage, 2);
    });

    test("stays a download if the answer can't be saved", () async {
      await held();
      matches.failsToSave = true;

      await expectLater(adopt(), throwsException);

      expect(downloads.findByIssueId(7), isNotNull);
      expect(copies.links.all(), isEmpty);
    });

    test('is refused if it has been deleted meanwhile', () async {
      await held();
      final download = downloads.findByIssueId(7)!;
      downloads.forget(7);

      await expectLater(
          copies.adopt(download,
              fingerprint: 'moons', location: location, name: 'a.cbz'),
          throwsStateError);

      expect(copies.links.all(), isEmpty);
    });
  });

  test('linking queues a place read on the tablet with its time', () async {
    final readAt = DateTime.utc(2026, 11, 1);
    await library
        .save(_comic('moons', page: 4, status: 'reading', readAt: readAt));

    expect(await copies.link('moons', _server(7, number: '2')), isTrue);

    final record = store.find(7)!;
    expect((record.currentPage, record.status, record.updatedAt),
        (4, 'reading', readAt));
    expect(record.isDirty, isTrue);
    final link = copies.links.find(7)!;
    expect((link.fingerprint, link.series, link.number),
        ('moons', 'Paper Moons', '2'));
  });

  test('an untimed place is queued as 1970', () async {
    await library.save(_comic('moons', page: 4, status: 'reading'));

    await copies.link('moons', _server(7));

    expect(store.find(7)!.updatedAt, DateTime.utc(1970));
    expect(store.find(7)!.isDirty, isTrue);
  });

  test('a marked-unread file is queued', () async {
    await library.save(_comic('moons', readAt: DateTime.utc(2026, 11, 1)));

    expect(await copies.link('moons', _server(7)), isTrue);

    expect(store.find(7)!.status, 'unread');
    expect(store.find(7)!.isDirty, isTrue);
  });

  test('a never-read file queues nothing', () async {
    await library.save(_comic('moons'));

    expect(await copies.link('moons', _server(7)), isFalse);
    expect(await copies.link('stars', _server(8)), isFalse);

    expect(store.all(), isEmpty);
    expect(copies.links.all().keys, unorderedEquals([7, 8]));
  });

  test('a newer record is not replaced', () async {
    store.recordProgress(7, currentPage: 8, status: 'reading');
    await library.save(_comic('moons',
        page: 4, status: 'reading', readAt: DateTime.utc(2026, 1, 1)));

    expect(await copies.link('moons', _server(7)), isFalse);

    expect(store.find(7)!.currentPage, 8);
  });

  test('linking the same pair again only brings its labels up to date',
      () async {
    await copies.link('moons', _server(7));
    await library.save(_comic('moons', page: 4, status: 'reading'));

    expect(await copies.link('moons', _server(7, series: 'Moons')), isFalse);

    expect(copies.links.find(7)!.series, 'Moons');
    expect(store.find(7), isNull);
  });

  test('a download of another comic prevents a link', () async {
    await start(downloaded(7, also: {'otherComic': true}));
    await library.save(_comic('moons', page: 4, status: 'reading'));

    expect(await copies.link('moons', _server(7)), isFalse);

    expect(copies.links.all(), isEmpty);
    expect(store.all(), isEmpty);
  });

  test('a library that can\'t be read makes no link', () async {
    library.failsToFind = true;

    expect(await copies.link('moons', _server(7)), isFalse);

    expect(copies.links.all(), isEmpty);
  });

  test('a new fingerprint for an issue frees the old one with its place',
      () async {
    await library.save(_comic('old'));
    await copies.link('old', _server(7));
    store.recordProgress(7, currentPage: 5, status: 'reading');

    await copies.link('new', _server(7));

    expect(copies.links.find(7)!.fingerprint, 'new');
    expect(library.comics['old']!.currentPage, 5);
    expect(store.find(7), isNull);
  });

  test('unlinking keeps the place on the tablet and removes the record',
      () async {
    await library.save(_comic('moons'));
    await copies.link('moons', _server(7));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    final readAt = store.find(7)!.updatedAt;

    await copies.unlink(7);

    final comic = library.comics['moons']!;
    expect((comic.currentPage, comic.status, comic.lastReadAt),
        (5, 'reading', readAt));
    expect(store.find(7), isNull);
    expect(copies.links.all(), isEmpty);
  });

  test('a place only taken from the server doesn\'t look just read', () async {
    await library.save(_comic('moons'));
    await copies.link('moons', _server(7));
    store.saveFromServer(7, currentPage: 0, status: 'unread');

    await copies.unlink(7);

    expect(library.comics['moons']!.lastReadAt, isNull);
  });

  test('an unsent mark keeps its time', () async {
    await library.save(_comic('moons'));
    await copies.link('moons', _server(7));
    store.recordProgress(7, currentPage: 0, status: 'unread');
    final markedAt = store.find(7)!.updatedAt;

    await copies.unlink(7);

    expect(library.comics['moons']!.lastReadAt, markedAt);
  });

  test('unlinking makes a comic record for a file never opened', () async {
    await files.saveDetails(const FileDetails(
        location: '/x/moons.cbz', pageCount: 10, fingerprint: 'moons'));
    await copies.link('moons', _server(7));
    store.saveFromServer(7, currentPage: 3, status: 'reading');

    await copies.unlink(7);

    final comic = library.comics['moons']!;
    expect((comic.currentPage, comic.status, comic.pageCount),
        (3, 'reading', 10));
  });

  test('unlinking beside a download keeps its record', () async {
    await start(downloaded(7));
    await library.save(_comic('moons'));
    await copies.link('moons', _server(7));
    store.recordProgress(7, currentPage: 2, status: 'reading');

    await copies.unlink(7);

    expect(store.find(7)!.currentPage, 2);
    expect(library.comics['moons']!.currentPage, 2);
    expect(copies.links.all(), isEmpty);
  });

  test('a failed save keeps the link and record', () async {
    await library.save(_comic('moons'));
    await copies.link('moons', _server(7));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    library.failsToSave = true;

    await copies.unlink(7);

    expect(copies.links.find(7), isNotNull);
    expect(store.find(7)!.currentPage, 5);
  });

  test('reconcile links saved answers', () async {
    await library.save(_comic('moons', page: 4, status: 'reading'));
    answered('moons', 7);
    answered('stars', 8);
    answered('mine', null);

    expect(await copies.reconcile(), isTrue);

    expect(copies.links.all().keys, unorderedEquals([7, 8]));
    expect(store.find(7)!.currentPage, 4);
    expect(await copies.reconcile(), isFalse);
  });

  test('reconcile drops forgotten answers and keeps places', () async {
    await library.save(_comic('moons'));
    answered('moons', 7);
    await copies.reconcile();
    store.recordProgress(7, currentPage: 5, status: 'reading');
    await matches.forgetAnswers();

    expect(await copies.reconcile(), isTrue);

    expect(copies.links.all(), isEmpty);
    expect(store.all(), isEmpty);
    expect(library.comics['moons']!.currentPage, 5);
  });

  test('reconcile moves a fingerprint to its new issue', () async {
    await library.save(_comic('moons'));
    answered('moons', 7);
    await copies.reconcile();
    store.recordProgress(7, currentPage: 5, status: 'reading');
    answered('moons', 9);

    await copies.reconcile();

    expect(copies.links.all().keys, [9]);
    expect(store.find(7), isNull);
    expect(store.find(9)!.currentPage, 5);
  });

  test('reconcile drops the link beside a download that no longer matches',
      () async {
    await start(downloaded(7));
    answered('moons', 7);
    await copies.reconcile();
    store.recordProgress(7, currentPage: 5, status: 'reading');
    downloads.update(downloads.findByIssueId(7)!.withOtherComic());

    await copies.reconcile();

    expect(copies.links.all(), isEmpty);
    // The record is the download's.
    expect(store.find(7)!.currentPage, 5);
  });

  test('unreadable answers change nothing', () async {
    await copies.link('moons', _server(7));
    matches.failsToRead = true;

    expect(await copies.reconcile(), isFalse);

    expect(copies.links.find(7), isNotNull);
  });

  test('confirm accepts the same id', () async {
    await copies.link('moons', _server(7));
    serve({'moons': 7});

    expect(await copies.confirm([7, 99]), {7});

    expect(api.matchCalls.single.fingerprints, ['moons']);
  });

  test('confirm drops a moved or lost match', () async {
    await library.save(_comic('moons'));
    await library.save(_comic('gone'));
    await copies.link('moons', _server(7));
    await copies.link('gone', _server(8));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    store.recordProgress(8, currentPage: 6, status: 'reading');
    serve({'moons': 9});

    expect(await copies.confirm([7, 8]), isEmpty);

    expect(copies.links.all().keys, [9]);
    expect(store.find(7), isNull);
    expect(store.find(8), isNull);
    expect(store.find(9)!.currentPage, 5);
    expect(library.comics['gone']!.currentPage, 6);
    expect(matches.files['moons']!.issueId, 9);
    expect(matches.files['gone']!.issueId, isNull);
  });

  test('confirm leaves an incomplete server\'s non-match unconfirmed',
      () async {
    await copies.link('moons', _server(7));
    store.recordProgress(7, currentPage: 5, status: 'reading');
    serve({}, complete: false);

    expect(await copies.confirm([7]), isEmpty);

    expect(copies.links.find(7), isNotNull);
    expect(store.find(7)!.currentPage, 5);
    expect(matches.files, isEmpty);
  });

  test('confirm without an answer changes nothing', () async {
    await copies.link('moons', _server(7));

    expect(await copies.confirm([7]), isEmpty);

    expect(copies.links.find(7), isNotNull);
  });

  test('confirm ignores a late reply from an old address', () async {
    await copies.link('moons', _server(7));
    final reply = Completer<MatchReply>();
    api.onMatch = (_, _) => reply.future;

    final asked = copies.confirm([7]);
    await Future<void>.delayed(Duration.zero);
    api.baseUrl = 'http://other.invalid';
    reply.complete(const MatchReply());

    expect(await asked, isEmpty);
    expect(copies.links.find(7), isNotNull);
  });

  test('locations lists folder files before opened ones', () async {
    await files.addFolder(AddedFolder(
        tree: _tree, name: 'Comics', addedAt: DateTime.utc(2026)));
    await files.replaceFolderFiles(_tree, const [
      FoundFile(
          location: '$_tree/a', name: 'a.cbz', path: '', size: 1, modified: 1),
      FoundFile(
          location: '$_tree/b', name: 'b.cbr', path: '', size: 1, modified: 1),
    ]);
    await files.addOpened(OpenedFile(
        location: '/x/c.cbz', name: 'c.cbz', addedAt: DateTime.utc(2026)));
    await files.addOpened(OpenedFile(
        location: '/x/d.cbz', name: 'd.cbz', addedAt: DateTime.utc(2026)));
    for (final (location, print) in [
      ('$_tree/a', 'moons'),
      ('$_tree/b', 'moons'),
      ('/x/c.cbz', 'moons'),
      ('/x/d.cbz', 'stars'),
    ]) {
      await files.saveDetails(
          FileDetails(location: location, fingerprint: print));
    }
    await copies.link('moons', _server(7));
    await copies.link('unlisted', _server(8));

    // A CBR that has been read is a copy like any other (v2.9 Item 4).
    expect(await copies.locations('moons'), [
      (location: '$_tree/a', name: 'a.cbz'),
      (location: '$_tree/b', name: 'b.cbr'),
      (location: '/x/c.cbz', name: 'c.cbz'),
    ]);
    expect((await copies.onDevice()).map((l) => l.issueId), [7]);
  });
}
