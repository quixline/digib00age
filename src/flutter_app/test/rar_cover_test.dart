// A CBR's cover (v2.9 Item 5): the first page is unpacked on its own, off the
// background thread that read the list, and shrunk like a CBZ's. A solid RAR5
// gets none: its first page can take most of the file to reach. The unpacker is
// replaced by one that takes the page from the same comic's zip twin.
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/rar_unpacker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fake_unpacker.dart';
import 'support/fakes.dart';
import 'support/twin_unpacker.dart';

Future<R> _inline<R>(R Function() work) async => work();

/// Every page it is asked for fails.
class _Failing extends FakeUnpacker {
  @override
  void start(UnpackJob job) {
    jobs.add(job);
    for (final item in job.items) {
      finish(job, item.index, error: UnpackError.unreadable);
    }
    end(job);
  }
}

/// Every page it gives is not the page that was asked for.
class _Garbling extends FakeUnpacker {
  @override
  void start(UnpackJob job) {
    jobs.add(job);
    for (final item in job.items) {
      finish(job, item.index, bytes: [1, 2, 3]);
    }
    end(job);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('rar_cover_test');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
  });

  LocalCbzService serviceFor(FakeUnpacker unpacker) => LocalCbzService(
        unpacker: unpacker,
        pagesFolder: Directory(p.join(root.path, 'rar_pages')),
      );

  // The first page of the sample's zip twin, which is its cover.
  Uint8List firstPageOf(String sample) {
    final twin = twinOf(sample);
    return LocalCbzService().readPage(twin, 0);
  }

  const plainOnes = [
    'plain_rar4.cbr',
    'plain_rar5.cbr',
    'nested_mixed_case_rar4.cbr',
    'nested_mixed_case_rar5.cbr',
    'unicode_order_rar5.cbr',
  ];

  group('what is read off the background thread', () {
    for (final name in plainOnes) {
      test('$name says which page is its cover and gives no picture', () async {
        final path = '$fixtures/$name';

        final facts = await serviceFor(FakeUnpacker())
            .inspect(path, background: _inline);

        final page = firstPageOf(name);
        expect(facts.cover, isNull);
        final item = facts.coverItem!;
        expect((item.index, item.size, item.crc32),
            (0, page.length, getCrc32(page)),
            reason: name);
      });
    }

    test('a solid RAR5 names no cover page: reaching it can take most of the '
        'file', () async {
      final facts = await serviceFor(FakeUnpacker())
          .inspect('$fixtures/solid_rar5.cbr', background: _inline);

      expect((facts.cover, facts.coverItem), (null, null));
      expect(facts.pageCount, 3);
    });

    test('a CBR with no pages has no cover to name', () async {
      final facts = await serviceFor(FakeUnpacker())
          .inspect('$fixtures/no_pages_rar5.cbr', background: _inline);

      expect((facts.cover, facts.coverItem, facts.pageCount),
          (null, null, 0));
    });

    test('a CBZ gives its picture at once and names no page', () async {
      final facts = await serviceFor(FakeUnpacker())
          .inspect('$fixtures/plain.cbz', background: _inline);

      expect(facts.cover, isNotEmpty);
      expect(facts.coverItem, isNull);
    });
  });

  group('unpacking the cover', () {
    for (final name in plainOnes) {
      test('$name gives the first page its zip twin does, in one job of one '
          'page', () async {
        final path = '$fixtures/$name';
        final unpacker = TwinUnpacker(path, twinOf(name));
        final service = serviceFor(unpacker);
        final item = (await service.inspect(path, background: _inline))
            .coverItem!;

        final bytes = await service.unpackCover(path, item);

        expect(bytes, firstPageOf(name), reason: name);
        final job = unpacker.jobs.single;
        expect((job.source, job.solid, job.items.length), (path, false, 1));
        expect(job.items.single.ordinal, item.ordinal);
      });
    }

    test('the scratch page is gone afterwards', () async {
      final path = '$fixtures/plain_rar5.cbr';
      final unpacker = TwinUnpacker(path, twinOf('plain_rar5.cbr'));
      final service = serviceFor(unpacker);
      final item =
          (await service.inspect(path, background: _inline)).coverItem!;

      await service.unpackCover(path, item);

      expect(Directory(unpacker.jobs.single.folder).existsSync(), isFalse);
    });

    for (final (why, unpacker) in [
      ('can not be unpacked', _Failing() as FakeUnpacker),
      ('comes out as the wrong page', _Garbling()),
    ]) {
      test('a cover that $why is null, not an error, and leaves nothing',
          () async {
        final path = '$fixtures/plain_rar5.cbr';
        final service = serviceFor(unpacker);
        final item =
            (await service.inspect(path, background: _inline)).coverItem!;

        expect(await service.unpackCover(path, item), isNull);

        expect(Directory(unpacker.jobs.single.folder).existsSync(), isFalse);
      });
    }

    test('a comic being read is left alone', () async {
      const name = 'nested_mixed_case_rar5.cbr';
      final path = '$fixtures/$name';
      final service = serviceFor(TwinUnpacker(path, twinOf(name)));
      final reference = LocalCbzService();
      service.listPages(path);
      expect(await service.readPageAsync(path, 0), reference.readPage(twinOf(name), 0));
      final item =
          (await service.inspect(path, background: _inline)).coverItem!;

      await service.unpackCover(path, item);

      expect(await service.readPageAsync(path, 1),
          reference.readPage(twinOf(name), 1));
      expect(service.pagesAreAsync(path), isTrue);
      service.clear();
    });
  });

  group('the card details', () {
    late MemoryFileCatalogue files;
    late Directory covers;
    var made = 0;

    FileDetailsReader readerFor(FakeUnpacker unpacker) => FileDetailsReader(
          serviceFor(unpacker),
          files,
          coverDir: covers,
          thumbnail: (page) async {
            made++;
            return Uint8List.fromList([...page, 0]);
          },
          background: _inline,
        );

    setUp(() {
      files = MemoryFileCatalogue();
      covers = Directory(p.join(root.path, 'covers'));
      made = 0;
    });

    test('a CBR gets a cover made from its first page', () async {
      const name = 'plain_rar5.cbr';
      final path = '$fixtures/$name';
      final reader = readerFor(TwinUnpacker(path, twinOf(name)));

      final details = (await reader.read(path))!;

      expect(details.pageCount, 3);
      expect(File(details.coverPath!).readAsBytesSync(),
          [...firstPageOf(name), 0]);
      expect(files.known[path]!.coverPath, details.coverPath);
    });

    test('the same cover is not made twice', () async {
      const name = 'plain_rar5.cbr';
      final path = '$fixtures/$name';
      final unpacker = TwinUnpacker(path, twinOf(name));
      final reader = readerFor(unpacker);

      await reader.read(path);
      await reader.read(path);

      expect(unpacker.passes, 1);
      expect(made, 1);
    });

    test('a solid RAR5 is read without a cover and nothing is unpacked',
        () async {
      const name = 'solid_rar5.cbr';
      final path = '$fixtures/$name';
      final unpacker = TwinUnpacker(path, twinOf(name));
      final reader = readerFor(unpacker);

      final details = (await reader.read(path))!;

      expect(details.coverPath, isNull);
      expect(details.pageCount, 3);
      expect(details.fingerprint, isNotNull);
      expect(unpacker.jobs, isEmpty);
      // Not tried again until the app restarts.
      await reader.read(path);
      expect(unpacker.jobs, isEmpty);
    });

    test('a cover that can not be unpacked leaves the file readable and is not '
        'tried again', () async {
      final path = '$fixtures/plain_rar5.cbr';
      final unpacker = _Failing();
      final reader = readerFor(unpacker);

      final details = (await reader.read(path))!;

      expect(details.coverPath, isNull);
      expect(details.pageCount, 3);
      expect(reader.unreadableReason(path), isNull);
      await reader.read(path);
      expect(unpacker.jobs, hasLength(1));
    });

    test('a CBZ is made as before, with no unpacking', () async {
      final unpacker = FakeUnpacker();
      final reader = readerFor(unpacker);

      final details = (await reader.read('$fixtures/plain.cbz'))!;

      expect(details.coverPath, isNotNull);
      expect(unpacker.jobs, isEmpty);
    });
  });
}
