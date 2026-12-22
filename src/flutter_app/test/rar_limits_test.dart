// A CBR's pages have the same limit as a CBZ's, and a solid one a budget for
// all its pages together, since they are all unpacked at once (v2.17 Item 3).
// The sizes come from the RAR's own headers, so a bad one is refused before
// anything is written. The list and fingerprint are left alone.
import 'dart:io';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/rar_pages.dart';
import 'package:digib00age/services/rar_unpacker.dart';
import 'package:digib00age/services/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fake_unpacker.dart';
import 'support/rar_builder.dart';

const _gb = 1024 * 1024 * 1024;

void main() {
  late Directory root;
  late FakeUnpacker unpacker;
  late LocalCbzService service;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rar_limits_test');
    addTearDown(() {
      service.clear();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    unpacker = FakeUnpacker();
    service = LocalCbzService(
        unpacker: unpacker, pagesFolder: Directory(p.join(root.path, 'pages')));
  });

  // A CBR whose pages are [sizes] bytes, by its headers.
  String cbr(List<int> sizes, {bool solid = false, String name = 'comic'}) {
    final path = p.join(root.path, '$name.cbr');
    File(path).writeAsBytesSync(rar5Archive([
      rar5Main(solid: solid),
      for (var i = 0; i < sizes.length; i++)
        rar5File('${i + 1}.jpg', size: sizes[i], crc: i + 1),
      rar5End(),
    ]));
    return path;
  }

  test('the limits are 128 MB a page and 4 GB a solid comic', () {
    expect(maxPageBytes, 128 * 1024 * 1024);
    expect(solidBudgetBytes, 4 * _gb);
  });

  test('a solid comic whose pages come to more than 4 GB is not opened', () {
    // An 88-byte file of this shape was accepted before (review, finding 3).
    final path = cbr(List.filled(41, 100 * 1024 * 1024), solid: true);

    expect(
        () => service.listPages(path),
        throwsA(isA<ArchiveUnreadable>()
            .having((e) => e.reason, 'reason', UnreadableReason.tooLarge)));
    expect(unpacker.jobs, isEmpty);
  });

  test('a solid comic just inside the budget is opened', () {
    final path = cbr(List.filled(32, 128 * 1024 * 1024), solid: true);

    expect(service.listPages(path), hasLength(32));
  });

  test('a solid comic never collects a page too big to unpack', () async {
    // Two 20 GB pages, which don't count towards the budget as they are never
    // written.
    final path = cbr([10, 20 * _gb, 30, 20 * _gb], solid: true);
    service.listPages(path);

    final big = service.readPageAsync(path, 1);
    await expectLater(
        big,
        throwsA(isA<PageUnavailable>()
            .having((e) => e.reason, 'reason', UnpackError.tooLarge)));
    final small = service.readPageAsync(path, 0);
    await pumpEventQueue();

    expect(unpacker.jobs.single.items.map((i) => i.index), [0, 2]);
    small.ignore();
  });

  test('an ordinary comic never asks for a page too big to unpack', () async {
    final path = cbr([10, 20, maxPageBytes + 1, 40, 50]);
    service.listPages(path);

    final first = service.readPageAsync(path, 0);
    await pumpEventQueue();
    expect(unpacker.jobs.single.items.map((i) => i.index), [0, 1, 3, 4]);
    first.ignore();

    await expectLater(
        service.readPageAsync(path, 2),
        throwsA(isA<PageUnavailable>()
            .having((e) => e.reason, 'reason', UnpackError.tooLarge)));
    expect(unpacker.jobs, hasLength(1));
  });

  test('a page at the limit is asked for', () async {
    final path = cbr([maxPageBytes]);
    service.listPages(path);

    final page = service.readPageAsync(path, 0);
    await pumpEventQueue();

    expect(unpacker.jobs.single.items.single.size, maxPageBytes);
    page.ignore();
  });

  test('a first page too big to unpack gives no cover, but the rest is told',
      () async {
    final path = cbr([maxPageBytes + 1, 10]);
    final ordinary = cbr([10, 10], name: 'ordinary');

    final facts =
        await service.inspect(path, background: <R>(w) async => w());
    final fingerprint = service.fingerprint(path);

    expect(facts.coverItem, isNull);
    expect(facts.pageCount, 2);
    expect(facts.fingerprint, fingerprint);
    expect((await service.inspect(ordinary, background: <R>(w) async => w()))
        .coverItem, isNotNull);
  });

  test("the fingerprint of a comic too large to open is still told", () {
    final path = cbr(List.filled(41, 100 * 1024 * 1024), solid: true);

    expect(service.fingerprint(path), hasLength(64));
    expect(service.countPages(path), 41);
  });
}
