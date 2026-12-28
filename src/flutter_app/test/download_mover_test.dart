// Moving a download into a folder on the tablet (v2.8 Item 6).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/download_mover.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/folder_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/local_files.dart';
import 'package:digib00age/services/matched_copies.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:digib00age/services/sync_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

const _tree = 'content://com.android.externalstorage.documents/tree/'
    'primary%3ADownload%2FComics';
const _moved = '$_tree/The Foundry 1.cbz';

Future<R> _inline<R>(R Function() work) async => work();

// Like cbzBytes(), but other pages of the same sizes.
List<int> _otherPages() {
  final archive = Archive();
  for (var i = 1; i <= 3; i++) {
    final data = utf8.encode('PAGE $i');
    archive.addFile(ArchiveFile('p$i.jpg', data.length, data));
  }
  return ZipEncoder().encode(archive)!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  late SettingsService settings;
  late FakeDeviceChannel android;
  late LocalCbzService localCbz;
  late FakeApi api;
  late DownloadService downloads;
  late SyncStore store;
  late MemoryFileCatalogue files;
  late MemoryDeviceLibrary library;
  late MemoryMatchStore matches;
  late FolderService folders;
  late DownloadMover mover;
  late String downloaded;
  late List<int> bytes;
  var started = 0;

  setUp(() async {
    docs = await useTempDocumentsDir();
    settings = await loadSettings();
    final io = FakeDescriptors();
    android = FakeDeviceChannel(io)
      ..picksFolder = {'uri': _tree, 'name': 'Comics'}
      ..folders[_tree] = [];
    localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    api = FakeApi();
    bytes = api.downloadBytes;
    downloads = DownloadService(api, settings, localCbz);
    downloaded =
        (await downloads.download(7, series: 'The Foundry', number: '1'))
            .localFilePath;
    store = SyncStore(settings.prefs);
    files = MemoryFileCatalogue();
    library = MemoryDeviceLibrary();
    matches = MemoryMatchStore();
    folders = FolderService(DeviceFolders(onAndroid: true), files);
    final details = FileDetailsReader(
      localCbz,
      files,
      coverDir: Directory(p.join(docs.path, 'covers')),
      thumbnail: (page) async => Uint8List.fromList(page),
      background: _inline,
    );
    mover = DownloadMover(
      downloads: downloads,
      folders: folders,
      files: files,
      details: details,
      copies: MatchedCopies(
        api: api,
        settings: settings,
        syncStore: store,
        downloads: downloads,
        library: library,
        files: files,
        matches: matches,
      ),
    );
    started = 0;
  });

  Future<MoveResult> move() => mover.move(7, onCopying: () => started++);

  // Nothing was moved, and nothing made is left in the folder.
  Future<void> expectUnchanged() async {
    expect(downloads.findByIssueId(7), isNotNull);
    expect(File(downloaded).readAsBytesSync(), bytes);
    expect(android.made, isEmpty);
    expect(android.files, isEmpty);
    expect(files.listings[_tree] ?? const [], isEmpty);
    expect(await files.opened(), isEmpty);
  }

  Future<List<String>> single() async =>
      [for (final f in await files.opened()) f.name];

  test("a download moves into the folder and the app's copy goes", () async {
    final result = await move();

    expect(result, (outcome: MoveOutcome.moved, folder: 'Download/Comics'));
    expect(started, 1);
    expect(android.files, {_moved: bytes});
    expect(downloads.list(), isEmpty);
    expect(File(downloaded).existsSync(), isFalse);
    expect(await single(), ['The Foundry 1.cbz']);
    expect(files.known[_moved]!.fingerprint, isNotNull);
    expect(files.known[_moved]!.pageCount, 3);
  });

  group('the folder list (v2.18 Item 8)', () {
    test("a move doesn't add the folder to it", () async {
      await move();

      expect(files.added, isEmpty);
      expect([for (final f in await files.opened()) f.location], [_moved]);
    });

    test('a move into an added folder lists the comic in that folder',
        () async {
      await folders.add();

      await move();

      expect([for (final f in await files.folderFiles(_tree)) f.name],
          ['The Foundry 1.cbz']);
      expect(await single(), isEmpty);
    });

    test('a comic dropped off a full list has its access given up', () async {
      for (var i = 0; i < openedFileLimit; i++) {
        await files.addOpened(OpenedFile(
            location: 'content://picked/$i',
            name: '$i.cbz',
            addedAt: DateTime.utc(2020, 1, 1, 0, i)));
      }

      await move();

      expect(await single(), hasLength(openedFileLimit));
      expect(android.argumentsOf('releaseAccess'), ['content://picked/0']);
    });
  });

  group('the folder is read only again afterwards (v2.17 Item 4)', () {
    test('once moved into', () async {
      await move();

      expect(android.argumentsOf('pickFolder'), [true]);
      expect(android.argumentsOf('dropFolderWrite'), [_tree]);
      // Reading is kept: it is how the comic is opened.
      expect(android.argumentsOf('releaseFolder'), isEmpty);
    });

    test('and let go altogether when the move fails', () async {
      android.failsToCopy = true;

      expect((await move()).outcome, MoveOutcome.failed);

      expect(android.argumentsOf('releaseFolder'), [_tree]);
    });

    test('but not while a comic moved there earlier is listed', () async {
      await files.addOpened(OpenedFile(
          location: '$_tree/Earlier.cbz',
          name: 'Earlier.cbz',
          addedAt: DateTime.utc(2026)));
      android.failsToCopy = true;

      await move();

      expect(android.argumentsOf('releaseFolder'), isEmpty);
      expect(android.argumentsOf('dropFolderWrite'), [_tree]);
    });

    test('but not when no folder was chosen', () async {
      android.picksFolder = null;

      await move();

      expect(android.argumentsOf('dropFolderWrite'), isEmpty);
    });
  });

  test('choosing no folder changes nothing', () async {
    android.picksFolder = null;

    expect((await move()).outcome, MoveOutcome.cancelled);

    expect(started, 0);
    expect(android.argumentsOf('copyIntoFolder'), isEmpty);
    await expectUnchanged();
  });

  test('a copy cut short is refused and removed', () async {
    android.copiesAs = bytes.sublist(0, bytes.length - 5);

    expect((await move()).outcome, MoveOutcome.failed);

    await expectUnchanged();
  });

  test('a copy with other pages of the same size is refused', () async {
    final other = _otherPages();
    expect(other.length, bytes.length);
    android.copiesAs = other;

    expect((await move()).outcome, MoveOutcome.failed);

    await expectUnchanged();
  });

  test("a copy that can't be written leaves the download", () async {
    android.failsToCopy = true;

    expect((await move()).outcome, MoveOutcome.failed);

    await expectUnchanged();
  });

  test("a copy that can't be named is removed", () async {
    android.failsToRename = true;

    expect((await move()).outcome, MoveOutcome.failed);

    await expectUnchanged();
  });

  test("a copy the folder's listing doesn't show is removed", () async {
    android.onCopied = () => android.folders.remove(_tree);

    expect((await move()).outcome, MoveOutcome.failed);

    await expectUnchanged();
  });

  test("a place that can't be saved removes the copy", () async {
    store.recordProgress(7, currentPage: 2, status: 'reading');
    library.failsToSave = true;

    expect((await move()).outcome, MoveOutcome.failed);

    await expectUnchanged();
    expect(store.find(7)!.currentPage, 2);
  });

  test('a download deleted while copying removes the copy', () async {
    android.onCopied = () => downloads.delete(7);

    expect((await move()).outcome, MoveOutcome.failed);

    expect(android.made, isEmpty);
    expect(android.files, isEmpty);
    expect(files.listings[_tree] ?? const [], isEmpty);
  });

  test('a taken name gets a number, and the file there is left alone',
      () async {
    android
      ..names[_tree] = ['the foundry 1.CBZ', 'The Foundry 1 (2).cbz']
      ..files[_moved] = [9];

    expect((await move()).outcome, MoveOutcome.moved);

    expect(android.files, {
      _moved: [9],
      '$_tree/The Foundry 1 (3).cbz': bytes,
    });
  });

  test('a second move asked for while one is under way does nothing', () async {
    final hold = Completer<void>();
    android.onCopied = () => hold.future;
    final first = move();
    await pumpEventQueue();

    expect((await move()).outcome, MoveOutcome.cancelled);

    hold.complete();
    expect((await first).outcome, MoveOutcome.moved);
    expect(android.argumentsOf('pickFolder'), hasLength(1));
  });

  test('the moved comic shows once, with its place and its issue', () async {
    matches.issues[7] =
        const ServerDetails(issueId: 7, series: 'The Foundry', number: '1');
    store.recordProgress(7, currentPage: 2, status: 'reading');

    await move();

    final local = LocalFilesService(
      settings: settings,
      downloads: downloads,
      syncStore: store,
      library: library,
      files: files,
      folders: folders,
      localCbz: localCbz,
      matches: matches,
    );
    final card = (await local.list()).single;
    expect(
        (card.location, card.title, card.linkedIssueId, card.currentPage),
        (_moved, 'The Foundry #1', 7, 2));
    expect(card.status!.label, 'Server + Device');
    expect(card.notSynced, isTrue);
    expect((await local.copyOf(7))!.location, _moved);
  });

  group('a CBR download (v2.9 Item 5)', () {
    const movedCbr = '$_tree/The Foundry 2.cbr';

    late List<int> rar;

    setUp(() async {
      rar = File('test/fixtures/fingerprint/plain_rar5.cbr').readAsBytesSync();
      api.downloadBytes = rar;
      api.downloadExtension = '.cbr';
      await downloads.download(8, series: 'The Foundry', number: '2');
    });

    test('moves as a CBR, and shows as a file the app can read', () async {
      final result = await mover.move(8, onCopying: () => started++);

      expect(result.outcome, MoveOutcome.moved);
      expect(android.files, {movedCbr: rar});
      expect(downloads.findByIssueId(8), isNull);
      expect(await single(), ['The Foundry 2.cbr']);
      expect(files.known[movedCbr]!.pageCount, 3);
      expect(files.known[movedCbr]!.fingerprint, isNotNull);
    });

    test('a taken name gets a number and keeps .cbr', () async {
      android
        ..names[_tree] = ['the foundry 2.CBR', 'The Foundry 2 (2).cbr']
        ..files[movedCbr] = [9];

      expect((await mover.move(8, onCopying: () {})).outcome,
          MoveOutcome.moved);

      expect(android.files, {
        movedCbr: [9],
        '$_tree/The Foundry 2 (3).cbr': rar,
      });
    });

    test("a CBZ of the same name doesn't take a CBR's name", () async {
      android.names[_tree] = ['The Foundry 2.cbz'];

      await mover.move(8, onCopying: () {});

      expect(android.files.keys, [movedCbr]);
    });
  });
}
