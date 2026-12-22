// Reading a file's size, pages, fingerprint and cover for its card
// (v2.8 Item 2).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/read_attempts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';
import 'support/rar_builder.dart';

const _link = 'content://docs/comic';

Future<R> _inline<R>(R Function() work) async => work();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FakeDescriptors io;
  late FakeDeviceChannel android;
  late LocalCbzService localCbz;
  late MemoryFileCatalogue files;
  late FileDetailsReader reader;
  var thumbnailFails = false;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('digib00age_details_');
    addTearDown(() => dir.deleteSync(recursive: true));
    io = FakeDescriptors();
    android = FakeDeviceChannel(io)..files[_link] = cbzBytes();
    localCbz = LocalCbzService(descriptors: io, onAndroid: true);
    files = MemoryFileCatalogue();
    thumbnailFails = false;
    reader = FileDetailsReader(
      localCbz,
      files,
      coverDir: Directory(p.join(dir.path, 'covers')),
      thumbnail: (page) async {
        if (thumbnailFails) throw Exception('not a picture');
        return Uint8List.fromList([...page, 0]);
      },
      background: _inline,
      attempts: ReadAttempts(File(p.join(dir.path, 'attempts.json'))),
    );
  });

  String copyOnDisk(List<int> bytes, [String name = 'same.cbz']) {
    final path = p.join(dir.path, name);
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  int opens() => android.argumentsOf('openForReading').length;

  test("a link's size, pages, fingerprint and cover are read", () async {
    final details = (await reader.read(_link))!;

    expect(details.location, _link);
    expect(details.sizeBytes, cbzBytes().length);
    expect(details.pageCount, 3);
    expect(details.fingerprint, localCbz.fingerprint(copyOnDisk(cbzBytes())));
    // Made from the first page.
    expect(File(details.coverPath!).readAsBytesSync(),
        [...'page 1'.codeUnits, 0]);
    expect(files.known[_link]!.coverPath, details.coverPath);
  });

  group('a file whose read stopped the app (v2.17 Item 1)', () {
    late File list;
    FileDetailsReader fresh() => FileDetailsReader(localCbz, files,
        coverDir: Directory(p.join(dir.path, 'covers')),
        thumbnail: (page) async => Uint8List.fromList(page),
        background: _inline,
        attempts: ReadAttempts(list));

    // As if the app had been stopped part-way through reading it [times].
    Future<void> cutShort(String location, int times,
        {int? stamp, int? size}) async {
      for (var i = 0; i < times; i++) {
        await ReadAttempts(list).starting(location, stamp, size);
      }
    }

    setUp(() => list = File(p.join(dir.path, 'reading.json')));

    test('is read again once', () async {
      await cutShort(_link, 1, stamp: 5);

      expect(await fresh().read(_link, stamp: 5), isNotNull);
    });

    test('is left alone once it has stopped the app twice', () async {
      await cutShort(_link, 2, stamp: 5);
      final reader = fresh();

      expect(await reader.read(_link, stamp: 5), isNull);
      expect(reader.unreadableReason(_link), UnreadableReason.damaged);
      expect(opens(), 0, reason: 'not even opened');
    });

    test('is read again once it has changed', () async {
      await cutShort(_link, 2, stamp: 5);

      expect(await fresh().read(_link, stamp: 6), isNotNull);
      expect(await fresh().read(_link, stamp: 6, size: 1), isNotNull);
    });

    test('a read that finishes leaves nothing noted', () async {
      final path = copyOnDisk(cbzBytes());
      await cutShort(path, 1, stamp: 1);
      await fresh().read(path, stamp: 1);
      await fresh().read(_link);

      // Nor does one that fails.
      await fresh().read(copyOnDisk([1, 2, 3], 'junk.cbz'));

      expect(jsonDecode(list.readAsStringSync()), isEmpty);
    });

    test('a damaged list of reads is started again', () async {
      list.writeAsStringSync('{"content://docs/comic": {"tri');

      expect(await fresh().read(_link), isNotNull);
    });

    test('is noted before it is read', () async {
      final noted = Completer<Object?>();
      final reader = FileDetailsReader(localCbz, files,
          coverDir: Directory(p.join(dir.path, 'covers')),
          thumbnail: (page) async {
            noted.complete(jsonDecode(list.readAsStringSync()));
            return Uint8List.fromList(page);
          },
          background: _inline,
          attempts: ReadAttempts(list));

      await reader.read(_link, stamp: 3);

      expect(await noted.future, {
        _link: {'stamp': 3, 'size': null, 'tries': 1},
      });
    });
  });

  test('a path is read the same way', () async {
    final path = copyOnDisk(cbzBytes(pages: 2));

    final details = (await reader.read(path))!;

    expect(details.pageCount, 2);
    expect(details.sizeBytes, cbzBytes(pages: 2).length);
    expect(android.calls, isEmpty);
  });

  test('a path can be read off the main thread', () async {
    final path = copyOnDisk(cbzBytes());

    final facts = await localCbz.inspect(path);

    expect(facts.pageCount, 3);
    expect(facts.fingerprint, localCbz.fingerprint(path));
    expect(facts.cover, 'page 1'.codeUnits);
  });

  test('its descriptor is closed afterwards, also after a failure', () async {
    await reader.read(_link);
    expect(io.closed, hasLength(1));
    expect(io.open, isEmpty);

    android.files['content://docs/bad'] = [1, 2, 3];
    await reader.read('content://docs/bad');
    expect(io.open, isEmpty);
  });

  test('a comic being read is left alone', () async {
    await localCbz.open(_link);
    localCbz.readPage(_link, 0);

    await reader.read(_link);

    expect(localCbz.readPage(_link, 1), 'page 2'.codeUnits);
    localCbz.close(_link);
  });

  test("a file read before isn't opened again", () async {
    await reader.read(_link);
    final again = (await reader.read(_link))!;

    expect(again.pageCount, 3);
    expect(opens(), 1);
  });

  test('a new stamp reads it afresh', () async {
    await reader.read(_link, stamp: 1);
    android.files[_link] = cbzBytes(pages: 5);

    final details = (await reader.read(_link, stamp: 2))!;

    expect(details.pageCount, 5);
    expect(details.stamp, 2);
  });

  test('a changed size or date reads a file again', () async {
    await reader.read(_link, stamp: 1, size: 50);
    await reader.read(_link, stamp: 1, size: 50);
    expect(opens(), 1);

    await reader.read(_link, stamp: 1, size: 60);
    expect(opens(), 2);

    await reader.read(_link, stamp: 2, size: 60);
    expect(opens(), 3);
  });

  // The size a folder listing gave is what the next listing is compared with,
  // even if the file itself measures differently.
  test('the listed size is the one kept', () async {
    final details = (await reader.read(_link, stamp: 1, size: 50))!;

    expect(details.sizeBytes, 50);
    expect(files.known[_link]!.sizeBytes, 50);
  });

  test('two asks for one file at once read it once', () async {
    final both = await Future.wait([reader.read(_link), reader.read(_link)]);

    expect([for (final d in both) d!.pageCount], [3, 3]);
    expect(opens(), 1);
  });

  test('a missing cover file is made again', () async {
    final cover = (await reader.read(_link))!.coverPath!;
    File(cover).deleteSync();

    await reader.read(_link);

    expect(File(cover).existsSync(), isTrue);
  });

  test("a file that can't be opened or isn't a comic gives null", () async {
    android.files['content://docs/bad'] = [1, 2, 3];

    expect(await reader.read('content://docs/gone'), isNull);
    expect(await reader.read('content://docs/bad'), isNull);
    expect(await reader.read(p.join(dir.path, 'nowhere.cbz')), isNull);
    expect(files.known, isEmpty);
  });

  test("a cover that can't be decoded keeps the other details", () async {
    thumbnailFails = true;

    final details = (await reader.read(_link))!;

    expect(details.pageCount, 3);
    expect(details.coverPath, isNull);
    // Not tried again until the app restarts.
    await reader.read(_link);
    expect(opens(), 1);
  });

  group('why a file could not be read (v2.9 Item 5)', () {
    List<int> rar(List<List<int>> blocks) => rar4Archive(blocks);
    final locked = rar([
      rar4Main(),
      rar4File('a.jpg', size: 1, crc: 1, encrypted: true),
      rar4End(),
    ]);
    final solid = rar([
      rar4Main(solid: true),
      rar4File('a.jpg', size: 1, crc: 1),
      rar4End(),
    ]);

    test('a reason is kept for a file the app refuses, by its link', () async {
      android.files['content://docs/locked'] = locked;
      android.files['content://docs/solid'] = solid;

      expect(await reader.read('content://docs/locked'), isNull);
      expect(await reader.read('content://docs/solid'), isNull);

      expect(reader.unreadableReason('content://docs/locked'),
          UnreadableReason.passwordProtected);
      expect(reader.unreadableReason('content://docs/solid'),
          UnreadableReason.solidRar4);
      expect(reader.unreadableReason(_link), isNull);
    });

    test("a file that isn't an archive, or can't be opened, is simply "
        "'not supported'", () async {
      android.files['content://docs/text'] = 'not a comic at all'.codeUnits;

      await reader.read('content://docs/text');
      await reader.read('content://docs/gone');

      expect(reader.unreadableReason('content://docs/text'),
          UnreadableReason.notSupported);
      expect(reader.unreadableReason('content://docs/gone'),
          UnreadableReason.notSupported);
    });

    test('the reason goes once the file reads', () async {
      android.files['content://docs/fixed'] = locked;
      await reader.read('content://docs/fixed');
      expect(reader.unreadableReason('content://docs/fixed'), isNotNull);

      android.files['content://docs/fixed'] = cbzBytes();
      await reader.read('content://docs/fixed', stamp: 2);

      expect(reader.unreadableReason('content://docs/fixed'), isNull);
    });

    test('a file that reads has no reason', () async {
      await reader.read(_link);

      expect(reader.unreadableReason(_link), isNull);
    });
  });

  test("details that can't be saved are still given", () async {
    final failing = _FailingSave();
    reader = FileDetailsReader(localCbz, failing,
        coverDir: Directory(p.join(dir.path, 'covers')),
        thumbnail: (page) async => page,
        background: _inline);

    expect((await reader.read(_link))!.pageCount, 3);
  });
}

class _FailingSave extends MemoryFileCatalogue {
  @override
  Future<void> saveDetails(FileDetails details) async => throw Exception('full');
}
