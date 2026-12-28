// Adding, removing and listing folders on the tablet (v2.8 Item 3).
import 'dart:async';

import 'package:digib00age/services/device_folders.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/folder_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

String _tree(String id) =>
    'content://com.android.externalstorage.documents/tree/'
    '${Uri.encodeComponent(id)}';

final _comics = _tree('primary:Download/Comics');
final _zines = _tree('primary:Download/Comics/Zines');
final _scans = _tree('primary:Documents/Scans');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeDeviceChannel android;
  late MemoryFileCatalogue files;
  late FolderService folders;

  setUp(() {
    android = FakeDeviceChannel(FakeDescriptors());
    files = MemoryFileCatalogue();
    folders = FolderService(DeviceFolders(onAndroid: true), files);
  });

  void holds(String tree, List<String> names) => android.folders[tree] = [
        for (final name in names) foundEntry('$tree/$name', name),
      ];

  Future<AddResult> add(String tree, [List<String> names = const []]) {
    android.picksFolder = {'uri': tree, 'name': Uri.decodeComponent(tree)};
    android.folders.putIfAbsent(tree, () => []);
    if (names.isNotEmpty) holds(tree, names);
    return folders.add();
  }

  List<String> added() => [for (final f in files.added) f.tree];

  Future<List<String>> listed(String tree) async =>
      [for (final f in await files.folderFiles(tree)) f.name];

  Future<List<(String, int, bool)>> states() async => [
        for (final s in await folders.states())
          (s.folder.tree, s.fileCount, s.reachable),
      ];

  Future<MoveTarget?> destination(String tree) {
    android.picksFolder = {'uri': tree, 'name': Uri.decodeComponent(tree)};
    android.folders.putIfAbsent(tree, () => []);
    return folders.pickDestination();
  }

  test("a folder chosen for a move isn't added (v2.18 Item 8)", () async {
    expect(await destination(_comics),
        (tree: _comics, folder: _comics, label: 'Download/Comics', added: false));

    expect(added(), isEmpty);
  });

  test('an added folder is used as it is', () async {
    await add(_comics);

    expect(await destination(_comics),
        (tree: _comics, folder: _comics, label: 'Download/Comics', added: true));

    expect(added(), [_comics]);
    expect(android.argumentsOf('releaseFolder'), isEmpty);
  });

  test('a subfolder is written through its added folder', () async {
    await add(_comics);

    expect(await destination(_zines), (
      tree: _comics,
      folder: _zines,
      label: 'Download/Comics/Zines',
      added: true
    ));

    expect(added(), [_comics]);
    // Its own access is what the move writes through.
    expect(android.argumentsOf('releaseFolder'), isEmpty);
  });

  group('write access (v2.17 Item 4)', () {
    test('an added folder is picked to be read only', () async {
      await add(_comics);

      expect(android.argumentsOf('pickFolder'), [false]);
    });

    test('a folder chosen for a move is picked to be written to', () async {
      await destination(_comics);

      expect(android.argumentsOf('pickFolder'), [true]);
    });

    test('once moved into, an added folder is read only again', () async {
      await add(_comics);
      final target = (await destination(_comics))!;

      await folders.finishMove(target);

      expect(android.argumentsOf('dropFolderWrite'), [_comics]);
      expect(android.argumentsOf('releaseFolder'), isEmpty);
    });

    test('once moved into, a subfolder of an added one is let go', () async {
      await add(_comics);
      final target = (await destination(_zines))!;

      await folders.finishMove(target);

      expect(android.argumentsOf('releaseFolder'), [_zines]);
      expect(android.argumentsOf('dropFolderWrite'), isEmpty);
    });

    test('a move cut short is finished at the first scan (v2.17 Item 7)',
        () async {
      await add(_comics);
      android.interrupted = [_comics, _zines];

      await folders.scan();
      await folders.scan();

      expect(android.argumentsOf('dropFolderWrite'), [_comics]);
      expect(android.argumentsOf('releaseFolder'), [_zines]);
      expect(android.argumentsOf('interruptedMoves'), hasLength(2));
    });
  });

  test('a folder chosen for a move leaves those inside it added', () async {
    await add(_zines);

    expect((await destination(_comics))!.tree, _comics);

    expect(added(), [_zines]);
  });

  group('a folder holding a comic listed on its own (v2.18 Item 8)', () {
    // As a move leaves it: the comic listed, its folder not added.
    Future<void> lists(String tree) => files.addOpened(OpenedFile(
        location: '$tree/Moved.cbz',
        name: 'Moved.cbz',
        addedAt: DateTime.utc(2026)));

    Future<void> give(String tree) async {
      await destination(tree);
    }

    test('is read only once the move ends', () async {
      final target = (await destination(_comics))!;
      await lists(_comics);

      await folders.finishMove(target);

      expect(android.argumentsOf('dropFolderWrite'), [_comics]);
      expect(android.argumentsOf('releaseFolder'), isEmpty);
    });

    test('is let go if the move left nothing there', () async {
      final target = (await destination(_comics))!;

      await folders.finishMove(target);

      expect(android.argumentsOf('releaseFolder'), [_comics]);
    });

    test('keeps being read after it is added and removed again', () async {
      await lists(_comics);
      await add(_comics);

      await folders.remove(_comics);

      expect(android.argumentsOf('releaseFolder'), isEmpty);
      expect(android.argumentsOf('dropFolderWrite'), [_comics]);
    });

    test('keeps being read when picked inside an added folder', () async {
      await add(_comics);
      await lists(_zines);

      await add(_zines);

      expect(android.argumentsOf('releaseFolder'), isEmpty);
    });

    test('keeps being read after a move cut short', () async {
      await lists(_comics);
      android.interrupted = [_comics];

      await folders.scan();

      expect(android.argumentsOf('releaseFolder'), isEmpty);
      expect(android.argumentsOf('dropFolderWrite'), [_comics]);
    });

    test('is let go at the next scan once the comic is off the list', () async {
      android.held.addAll([_comics, _scans]);
      await lists(_scans);

      await folders.scan();

      expect(android.argumentsOf('releaseFolder'), [_comics]);
    });

    test("isn't taken for unused while a move into it is under way", () async {
      await give(_comics);

      await folders.scan();

      expect(android.argumentsOf('releaseFolder'), isEmpty);
    });

    test('an added folder is never let go by a scan', () async {
      await add(_comics);

      await folders.scan();

      expect(android.argumentsOf('releaseFolder'), isEmpty);
    });
  });

  test('choosing no folder gives no destination', () async {
    expect(await folders.pickDestination(), isNull);

    expect(added(), isEmpty);
  });

  test('relisting follows a scan under way', () async {
    await add(_comics);
    android.calls.clear();
    final hold = android.holdListing = Completer<void>();
    final scan = folders.scan();
    await pumpEventQueue();

    final relisted = folders.relist(_comics);
    await pumpEventQueue();
    expect(android.argumentsOf('listFolder'), hasLength(1));

    hold.complete();
    await Future.wait([scan, relisted]);
    expect(android.argumentsOf('listFolder'), hasLength(2));
  });

  test('adding a folder lists its files', () async {
    final result = await add(_comics, ['a.cbz', 'b.cbr']);

    expect(result, AddResult.added);
    expect(added(), [_comics]);
    expect(await listed(_comics), ['a.cbz', 'b.cbr']);
    expect(await states(), [(_comics, 2, true)]);
  });

  test("a folder inside an added one isn't added", () async {
    await add(_comics);

    expect(await add(_zines), AddResult.alreadyIncluded);

    expect(added(), [_comics]);
    expect(android.argumentsOf('releaseFolder'), [_zines]);
  });

  test("adding the same folder again isn't either", () async {
    await add(_comics);

    expect(await add(_comics), AddResult.alreadyIncluded);

    expect(added(), [_comics]);
    // Its access is the one in use.
    expect(android.argumentsOf('releaseFolder'), isEmpty);
  });

  test('adding a folder around added ones replaces them and releases their '
      'access', () async {
    final other = _tree('primary:Download/Comics/Old');
    await add(_zines, ['z.cbz']);
    await add(other, ['o.cbz']);
    await add(_scans, ['s.cbz']);

    expect(await add(_comics, ['a.cbz']), AddResult.added);

    expect(added(), [_scans, _comics]);
    expect(android.argumentsOf('releaseFolder'), [_zines, other]);
    expect(await listed(_zines), isEmpty);
  });

  test('a similar name is not inside', () async {
    final two = _tree('primary:Download/Comics 2');
    await add(_comics);

    expect(await add(two), AddResult.added);

    expect(added(), [_comics, two]);
    expect(folderContains(_comics, two), isFalse);
    expect(folderContains(two, _comics), isFalse);
  });

  test('which folders hold which', () {
    expect(folderContains(_comics, _zines), isTrue);
    expect(folderContains(_zines, _comics), isFalse);
    // A whole card holds its folders, and nothing on another volume.
    expect(folderContains(_tree('1A2B-3C4D:'), _tree('1A2B-3C4D:Comics')),
        isTrue);
    expect(folderContains(_tree('1A2B-3C4D:'), _comics), isFalse);
    // "home" is Android's other name for Documents.
    expect(folderContains(_tree('home:'), _scans), isTrue);
    expect(folderContains(_scans, _tree('home:Scans')), isTrue);
    // Other apps' links say nothing about what is inside what.
    expect(
        folderContains('content://drive/tree/a', 'content://drive/tree/a%2Fb'),
        isFalse);
  });

  test('cancelling adds nothing', () async {
    android.picksFolder = null;

    expect(await folders.add(), AddResult.cancelled);

    expect(added(), isEmpty);
    expect(android.argumentsOf('listFolder'), isEmpty);
  });

  test('a scan follows renames and removals', () async {
    await add(_comics, ['a.cbz', 'b.cbz']);
    holds(_comics, ['renamed.cbz']);

    await folders.scan();

    expect(await listed(_comics), ['renamed.cbz']);
  });

  test("a folder that can't be reached keeps its listing and is marked",
      () async {
    await add(_comics, ['a.cbz']);
    android.folders.remove(_comics);

    await folders.scan();

    expect(await listed(_comics), ['a.cbz']);
    expect(folders.isReachable(_comics), isFalse);
    expect(await states(), [(_comics, 1, false)]);
  });

  test('it is reachable again at the next scan', () async {
    await add(_comics, ['a.cbz']);
    android.folders.remove(_comics);
    await folders.scan();
    holds(_comics, ['a.cbz']);

    await folders.scan();

    expect(folders.isReachable(_comics), isTrue);
  });

  test("one failing folder doesn't stop the others", () async {
    await add(_comics, ['a.cbz']);
    await add(_scans, ['s.cbz']);
    android.folders.remove(_comics);
    holds(_scans, ['s.cbz', 't.cbz']);

    await folders.scan();

    expect(await states(), [(_comics, 1, false), (_scans, 2, true)]);
  });

  test('removing gives up access', () async {
    await add(_comics, ['a.cbz']);

    await folders.remove(_comics);

    expect(added(), isEmpty);
    expect(await listed(_comics), isEmpty);
    expect(android.argumentsOf('releaseFolder'), [_comics]);
  });

  test('two scans at once list each folder once', () async {
    await add(_comics);
    await add(_scans);
    android.calls.clear();
    android.holdListing = Completer<void>();

    final first = folders.scan();
    final second = folders.scan();
    android.holdListing!.complete();
    await Future.wait([first, second]);

    expect(android.argumentsOf('listFolder'), [_comics, _scans]);
    // A later one lists them again.
    await folders.scan();
    expect(android.argumentsOf('listFolder'), hasLength(4));
  });

  test('a folder removed while it is being listed stays removed', () async {
    await add(_comics, ['a.cbz']);
    android.holdListing = Completer<void>();

    final scan = folders.scan();
    await pumpEventQueue();
    await folders.remove(_comics);
    android.holdListing!.complete();
    await scan;

    expect(added(), isEmpty);
    expect(await listed(_comics), isEmpty);
  });

  test("a scan that can't read the folder list does nothing", () async {
    files.failsToListFolders = true;

    await folders.scan();

    expect(android.argumentsOf('listFolder'), isEmpty);
  });
}
