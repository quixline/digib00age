// Reading a CBR page by page through LocalCbzService (v2.9 Item 4), with the
// unpacker replaced by one that takes each page from the same comic's zip twin
// (the samples hold the same pages as the zip samples). It finds a page by its
// place in the archive, as the real one does, so a wrong place shows up as a
// wrong page.
import 'dart:convert';
import 'dart:io';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/rar_unpacker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_unpacker.dart';
import 'support/twin_unpacker.dart';

const _dir = fixtures;

typedef _Twin = TwinUnpacker;

void main() {
  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('rar_reading_test');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
  });

  final expected =
      jsonDecode(File('$_dir/expected_rar.json').readAsStringSync())
          as Map<String, dynamic>;
  final readable = (expected['fingerprints'] as Map).keys.cast<String>().where(
      (n) => !n.startsWith('no_pages') && n != 'zip_named_cbr.cbr');
  final unreadable = (expected['unreadable'] as Map).cast<String, String>();

  LocalCbzService serviceFor(FakeUnpacker unpacker) => LocalCbzService(
        unpacker: unpacker,
        pagesFolder: Directory('${root.path}/rar_pages'),
      );

  for (final name in readable) {
    test('$name lists and reads the pages its zip twin does', () async {
      final path = '$_dir/$name';
      final twin = twinOf(name);
      final service = serviceFor(_Twin(path, twin));
      final reference = LocalCbzService();

      final pages = service.listPages(path);
      expect(service.pagesAreAsync(path), isTrue);
      expect([for (final n in pages) twinName(n)], reference.listPages(twin));
      expect(pages, isNotEmpty);
      for (var i = 0; i < pages.length; i++) {
        expect(await service.readPageAsync(path, i), reference.readPage(twin, i),
            reason: '${pages[i]} of $name');
      }
      service.clear();
    });
  }

  for (final MapEntry(key: name, value: reason) in unreadable.entries) {
    test('$name can not be opened: $reason', () {
      final service = serviceFor(FakeUnpacker());
      expect(
          () => service.listPages('$_dir/$name'),
          throwsA(isA<ArchiveUnreadable>()
              .having((e) => e.reason.name, 'reason', reason)));
    });
  }

  test('a zip is still read at once', () {
    final service = serviceFor(FakeUnpacker());

    expect(service.pagesAreAsync('$_dir/plain.cbz'), isFalse);
    expect(service.listPages('$_dir/plain.cbz'), hasLength(3));
    expect(service.pagesAreAsync('$_dir/plain.cbz'), isFalse);
    expect(service.readPage('$_dir/plain.cbz', 0), isNotEmpty);
  });

  test('an ordinary RAR asks for the page and the next four, once', () async {
    final path = '$_dir/nested_mixed_case_rar5.cbr';
    final unpacker = _Twin(path, twinOf('nested_mixed_case_rar5.cbr'));
    final service = serviceFor(unpacker);
    service.listPages(path);

    await service.readPageAsync(path, 0);
    await service.readPageAsync(path, 1);

    expect(unpacker.passes, 1);
    final job = unpacker.jobs.single;
    expect(job.solid, isFalse);
    expect(job.source, path);
    // The comic has four pages, all of them within reach of the first.
    expect(job.items.map((i) => i.index), [0, 1, 2, 3]);
  });

  test('a solid RAR5 is one pass over every page', () async {
    final path = '$_dir/solid_rar5.cbr';
    final unpacker = _Twin(path, twinOf('solid_rar5.cbr'));
    final service = serviceFor(unpacker);
    final count = service.listPages(path).length;

    await service.readPageAsync(path, count - 1);
    await service.readPageAsync(path, 0);

    expect(unpacker.passes, 1);
    expect(unpacker.jobs.single.solid, isTrue);
    expect(unpacker.jobs.single.items, hasLength(count));
  });

  test('closing the comic cancels, and deletes its pages', () async {
    final path = '$_dir/plain_rar4.cbr';
    final unpacker = _Twin(path, twinOf('plain_rar4.cbr'));
    final service = serviceFor(unpacker);
    service.listPages(path);
    await service.readPageAsync(path, 0);
    final folder = Directory(unpacker.jobs.single.folder);
    expect(folder.existsSync(), isTrue);

    service.clear();

    expect(folder.existsSync(), isFalse);
    await expectLater(
        service.readPageAsync(path, 1), completes); // reloads, asks afresh
    expect(unpacker.passes, 2);
    service.clear();
  });

  test('opening another comic drops the first one\'s pages', () async {
    final a = '$_dir/plain_rar4.cbr';
    final b = '$_dir/plain_rar5.cbr';
    final unpacker = _Twin(a, twinOf('plain_rar4.cbr'));
    final service = serviceFor(unpacker);
    service.listPages(a);
    await service.readPageAsync(a, 0);
    final first = Directory(unpacker.jobs.single.folder);

    service.listPages(b);

    expect(first.existsSync(), isFalse);
    service.clear();
  });

  test('cleaning up deletes what an earlier run left', () async {
    final left = File('${root.path}/rar_pages/old/3')
      ..createSync(recursive: true);

    await serviceFor(FakeUnpacker()).cleanUp();

    expect(left.existsSync(), isFalse);
    expect(Directory('${root.path}/rar_pages').existsSync(), isFalse);
  });

  test('a full tablet is reported, once', () async {
    final path = '$_dir/plain_rar5.cbr';
    final unpacker = FakeUnpacker();
    final service = serviceFor(unpacker);
    service.listPages(path);
    final problems = <UnpackError>[];
    service.problems.listen(problems.add);

    final page = service.readPageAsync(path, 0);
    final other = service.readPageAsync(path, 1);
    await pumpEventQueue();
    final job = unpacker.jobs.single;
    final failures = Future.wait([
      expectLater(page, throwsA(isA<Object>())),
      expectLater(other, throwsA(isA<Object>())),
    ]);
    unpacker.finish(job, 0, error: UnpackError.noSpace);
    unpacker.end(job, error: UnpackError.noSpace);
    await failures;
    await pumpEventQueue();

    expect(problems, [UnpackError.noSpace]);
    service.clear();
  });
}
