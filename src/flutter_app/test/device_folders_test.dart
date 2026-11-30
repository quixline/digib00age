// Folders added on the tablet, as Android hands them over (v2.8 Item 3).
import 'package:digib00age/services/device_folders.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _tree = 'content://docs/tree/comics';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeDeviceChannel android;
  late DeviceFolders folders;

  setUp(() {
    android = FakeDeviceChannel(FakeDescriptors());
    folders = DeviceFolders(onAndroid: true);
  });

  test('a picked folder is described', () async {
    android.picksFolder = {'uri': _tree, 'name': 'Comics'};

    final picked = (await folders.pick())!;

    expect((picked.tree, picked.name), (_tree, 'Comics'));
    expect(folders.supported, isTrue);
  });

  test('cancelling picks nothing', () async {
    expect(await folders.pick(), isNull);
    expect(android.argumentsOf('pickFolder'), hasLength(1));
  });

  test('a listing comes back as files', () async {
    android.folders[_tree] = [
      foundEntry('$_tree/a', 'A.cbz', size: 2048, modified: 5),
      foundEntry('$_tree/b', 'B.cbr', path: 'Zines/Old', size: 1),
    ];

    final found = await folders.list(_tree);

    expect([for (final f in found) (f.location, f.name, f.path)], [
      ('$_tree/a', 'A.cbz', ''),
      ('$_tree/b', 'B.cbr', 'Zines/Old'),
    ]);
    expect((found.first.size, found.first.modified), (2048, 5));
    expect(android.argumentsOf('listFolder'), [_tree]);
  });

  test("a folder that can't be listed throws", () async {
    await expectLater(folders.list(_tree), throwsA(isA<PlatformException>()));
  });

  test('giving up access ignores failure', () async {
    android.failsToRelease = true;

    await folders.release(_tree);

    expect(android.argumentsOf('releaseFolder'), [_tree]);
  });

  const sub = '$_tree/Zines';
  const source = '/app/downloads/7.cbz';

  Future<String> copy() {
    android.files[source] = [1, 2, 3];
    return folders.copyInto(source, tree: _tree, folder: sub);
  }

  test('copying names the source and folder', () async {
    final made = await copy();

    expect(android.argumentsOf('copyIntoFolder'), [
      {'source': source, 'tree': _tree, 'folder': sub}
    ]);
    expect(android.files[made], [1, 2, 3]);
  });

  test('a failed copy throws', () async {
    android.failsToCopy = true;

    await expectLater(copy(), throwsA(isA<PlatformException>()));
  });

  test('names are listed', () async {
    android.names[sub] = ['A.cbz', 'notes.txt'];

    expect(await folders.namesIn(tree: _tree, folder: sub),
        ['A.cbz', 'notes.txt']);
  });

  test('renaming gives the new link', () async {
    final renamed = await folders.rename(await copy(), 'Zine 1.cbz');

    expect(renamed, '$_tree/Zine 1.cbz');
    expect(android.files[renamed], [1, 2, 3]);
  });

  test('a made file is deleted, and failure is ignored', () async {
    final made = await copy();

    await folders.deleteMade(made);
    expect(android.files.containsKey(made), isFalse);

    // Gone already.
    await folders.deleteMade(made);
    expect(android.argumentsOf('deleteMade'), [made, made]);
  });

  test('nothing is written off Android', () async {
    folders = DeviceFolders(onAndroid: false);

    await expectLater(
        folders.copyInto(source, tree: _tree, folder: sub), throwsStateError);
    expect(await folders.namesIn(tree: _tree, folder: sub), isEmpty);
    await expectLater(folders.rename('a', 'b'), throwsStateError);
    await folders.deleteMade('a');

    expect(android.calls, isEmpty);
  });

  test('nothing is asked off Android', () async {
    folders = DeviceFolders(onAndroid: false);

    expect(folders.supported, isFalse);
    expect(await folders.pick(), isNull);
    expect(await folders.list(_tree), isEmpty);
    await folders.release(_tree);

    expect(android.calls, isEmpty);
  });
}
