// Comics read where they sit: picking them, and opening and closing them
// (v2.7 Item 5).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:digib00age/services/local_cbz_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

const _link = 'content://docs/comic';
const _cachePath = '/data/cache/comic.cbz';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeDescriptors io;
  late FakeDeviceChannel android;
  late LocalCbzService service;

  setUp(() {
    io = FakeDescriptors();
    android = FakeDeviceChannel(io)..files[_link] = cbzBytes();
    service = LocalCbzService(descriptors: io, onAndroid: true);
  });

  test('only content links are links', () {
    expect(isContentLink(_link), isTrue);
    expect(isContentLink('/storage/emulated/0/a.cbz'), isFalse);
  });

  group('letting go', () {
    test('a link gives up its access', () async {
      await service.release(_link);

      expect(android.argumentsOf('releaseAccess'), [_link]);
      expect(android.argumentsOf('deleteCopy'), isEmpty);
    });

    // Android only deletes it if it is one of the app's own copies.
    test('a path is offered up for deleting', () async {
      await service.release(_cachePath);

      expect(android.argumentsOf('deleteCopy'), [_cachePath]);
      expect(android.argumentsOf('releaseAccess'), isEmpty);
    });
  });

  group('picking', () {
    setUp(() {
      android.picks = {
        'uri': _link,
        'name': 'comic.cbz',
        'lasting': true,
        'oldPath': _cachePath,
      };
    });

    test('a file that can be read in place is left where it is', () async {
      final file = (await service.pickFile())!;

      expect(file.location, _link);
      expect(file.name, 'comic.cbz');
      expect(file.lasting, isTrue);
      expect(file.oldPath, _cachePath);
      expect(android.argumentsOf('copyToApp'), isEmpty);
      expect(android.argumentsOf('releaseAccess'), isEmpty);
      // Only looked at: nothing is left open.
      expect(io.open, isEmpty);
    });

    test('says which app is providing it', () async {
      android.picks!['provider'] = 'Drive';

      expect((await service.pickFile())!.provider, 'Drive');
    });

    test('without lasting access it is still read in place', () async {
      android.picks!['lasting'] = false;

      final file = (await service.pickFile())!;

      expect(file.location, _link);
      expect(file.lasting, isFalse);
    });

    for (final (what, spoil) in <(String, void Function())>[
      ("can't be read at a chosen position", () => io.seekable = false),
      ("can't be opened as a file", () => android.files.clear()),
    ]) {
      test('one that $what is copied, as before', () async {
        spoil();

        final file = (await service.pickFile())!;

        expect(file.location, '/cache/comic.cbz');
        expect(file.name, 'comic.cbz');
        expect(file.lasting, isTrue);
        expect(file.oldPath, _cachePath);
        expect(android.argumentsOf('copyToApp'), [_link]);
        expect(android.argumentsOf('releaseAccess'), [_link]);
        expect(io.open, isEmpty);
      });
    }

    test("one that can't be copied either is passed on, not to be listed",
        () async {
      android.files.clear();
      android.copiesTo = null;

      final file = (await service.pickFile())!;

      expect(file.location, _link);
      expect(file.lasting, isFalse);
      expect(android.argumentsOf('releaseAccess'), [_link]);
    });

    test('cancelling picks nothing', () async {
      android.picks = null;

      expect(await service.pickFile(), isNull);
    });

    test('nothing is asked for off Android', () async {
      service = LocalCbzService(descriptors: io, onAndroid: false);

      expect(await service.pickFile(), isNull);
      expect(android.calls, isEmpty);
    });
  });

  group('"Open With"', () {
    setUp(() {
      android.shares = {
        'uri': _link,
        'name': 'comic.cbz',
        'lasting': false,
        'oldPath': _cachePath,
      };
    });

    test('reads the link in place, not to be listed', () async {
      final file = (await service.resolveSharedUri(_link))!;

      expect(file.location, _link);
      expect(file.name, 'comic.cbz');
      expect(file.lasting, isFalse);
      expect(file.oldPath, _cachePath);
      expect(android.argumentsOf('resolveSharedUri'), [_link]);
      expect(android.argumentsOf('copyToApp'), isEmpty);
      expect(io.open, isEmpty);
    });

    test('lists a link Android gives lasting access to', () async {
      android.shares!['lasting'] = true;

      expect((await service.resolveSharedUri(_link))!.lasting, isTrue);
    });

    test("copies one that can't be read in place, which can be listed",
        () async {
      io.seekable = false;

      final file = (await service.resolveSharedUri(_link))!;

      expect(file.location, '/cache/comic.cbz');
      expect(file.lasting, isTrue);
      // There was no lasting access to give up.
      expect(android.argumentsOf('releaseAccess'), isEmpty);
    });

    test('uses a file link as a path', () async {
      final file = (await service.resolveSharedUri(
          'file:///storage/emulated/0/Download/My%20Comic%20%231.cbz'))!;

      expect(file.location, '/storage/emulated/0/Download/My Comic #1.cbz');
      expect(file.name, 'My Comic #1.cbz');
      expect(file.lasting, isTrue);
      expect(file.oldPath, isNull);
      expect(android.calls, isEmpty);
    });

    test('does nothing off Android', () async {
      service = LocalCbzService(descriptors: io, onAndroid: false);

      expect(await service.resolveSharedUri(_link), isNull);
      expect(android.calls, isEmpty);
    });
  });

  group('an open link', () {
    test('is read like a file, with the same fingerprint', () async {
      final dir = Directory.systemTemp.createTempSync('digib00age_link_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'same.cbz');
      File(path).writeAsBytesSync(cbzBytes());
      await service.open(_link);

      expect(service.listPages(_link), ['p1.jpg', 'p2.jpg', 'p3.jpg']);
      expect(utf8.decode(service.readPage(_link, 2)), 'page 3');
      expect(service.fingerprint(_link), service.fingerprint(path));
    });

    test('stays open until each opening is closed', () async {
      await service.open(_link);
      await service.open(_link);
      expect(io.open, hasLength(1));

      service.close(_link);
      await pumpEventQueue();
      expect(utf8.decode(service.readPage(_link, 0)), 'page 1');

      service.close(_link);
      await pumpEventQueue();
      expect(io.open, isEmpty);
      expect(() => service.readPage(_link, 0),
          throwsA(isA<FileSystemException>()));
    });

    test('stays open until a page being read from it is done (v2.17 Item 1)',
        () async {
      final big = Uint8List(LocalCbzService.inlinePageBytes + 1);
      final archive = Archive()..addFile(ArchiveFile('p1.jpg', big.length, big));
      android.files[_link] = ZipEncoder().encode(archive)!;
      final release = Completer<void>();
      final reader = LocalCbzService(
          descriptors: io,
          onAndroid: true,
          pageReader: <R>(R Function() work) async {
            await release.future;
            return work();
          });
      await reader.open(_link);
      final reading = reader.readPageAsync(_link, 0);

      reader.close(_link);
      await pumpEventQueue();
      expect(io.open, hasLength(1), reason: 'closed under the read');

      release.complete();
      expect(await reading, hasLength(big.length));
      await pumpEventQueue();
      expect(io.open, isEmpty);
    });

    test('closed while still opening, is closed when it arrives', () async {
      android.hold = Completer();
      final opening = service.open(_link);

      service.close(_link);
      android.hold!.complete();
      await opening;
      await pumpEventQueue();

      expect(io.closed, hasLength(1));
      expect(io.open, isEmpty);
    });

    test('is left alone when the page cache is dropped', () async {
      await service.open(_link);
      service.readPage(_link, 0);

      service.clear();

      expect(utf8.decode(service.readPage(_link, 0)), 'page 1');
      expect(io.closed, isEmpty);
    });

    test('is read afresh after closing and opening again', () async {
      await service.open(_link);
      expect(service.listPages(_link), hasLength(3));
      service.close(_link);
      android.files[_link] = cbzBytes(pages: 1);

      await service.open(_link);

      expect(service.listPages(_link), ['p1.jpg']);
    });

    test('closing one leaves another open', () async {
      const other = 'content://docs/other';
      android.files[other] = cbzBytes(pages: 1);
      await service.open(_link);
      await service.open(other);

      service.close(other);
      await pumpEventQueue();

      expect(utf8.decode(service.readPage(_link, 0)), 'page 1');
    });
  });

  group('a link that fails to open', () {
    for (final (what, spoil, error) in <(String, void Function(), Matcher)>[
      ('gone', () => android.files.clear(), isA<Exception>()),
      (
        "that can't be read in place",
        () => io.seekable = false,
        isA<FileSystemException>()
      ),
    ]) {
      test('$what throws, and can be tried again', () async {
        spoil();

        await expectLater(service.open(_link), throwsA(error));
        expect(io.open, isEmpty);

        android.files[_link] = cbzBytes();
        io.seekable = true;
        await service.open(_link);
        expect(service.listPages(_link), hasLength(3));
      });
    }
  });

  test('a path needs no opening', () async {
    await service.open('/books/a.cbz');
    service.close('/books/a.cbz');

    expect(android.calls, isEmpty);
  });
}
