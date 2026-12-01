// The pages of a CBR, unpacked in the background and read back (v2.9 Item 4).
import 'dart:async';
import 'dart:io';

import 'package:digib00age/services/rar_pages.dart';
import 'package:digib00age/services/rar_unpacker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_unpacker.dart';

void main() {
  late FakeUnpacker unpacker;
  late Directory folder;
  late List<UnpackError> problems;

  setUp(() {
    unpacker = FakeUnpacker();
    folder = Directory.systemTemp.createTempSync('rar_pages_test');
    problems = [];
    addTearDown(() {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    });
  });

  RarPages open(int count, {bool solid = false, List<UnpackItem>? pages}) =>
      RarPages(
        unpacker: unpacker,
        source: 'content://comic',
        folder: Directory('${folder.path}/comic'),
        pages: pages ?? pagesOf(count),
        solid: solid,
        onProblem: problems.add,
      );

  List<int> wanted(UnpackJob job) => [for (final i in job.items) i.index];

  test('the first ask starts one job for that page and the next four', () async {
    final pages = open(12);

    final first = pages.page(3);
    expect(unpacker.jobs, hasLength(1));
    final job = unpacker.jobs.single;
    expect(wanted(job), [3, 4, 5, 6, 7]);
    expect(job.source, 'content://comic');
    expect(job.solid, isFalse);
    // Each item says where the page is stored, and what it must come to.
    expect(job.items.first.ordinal, (3 * 7) % 12);
    expect(job.items.first.size, pageBytes(3).length);

    unpacker.finish(job, 3);
    expect(await first, pageBytes(3));
  });

  test('the last pages ask only for what is there', () async {
    final pages = open(5);

    unawaited(pages.page(3).catchError((_) => pageBytes(0)));

    expect(wanted(unpacker.jobs.single), [3, 4]);
  });

  test('a page already unpacked is read again without a job', () async {
    final pages = open(6);
    final first = pages.page(0);
    unpacker.finish(unpacker.jobs.single, 0);
    await first;

    expect(await pages.page(0), pageBytes(0));
    expect(unpacker.jobs, hasLength(1));
  });

  test('a page the running job is already getting is waited for', () async {
    final pages = open(12);
    final first = pages.page(3);
    final job = unpacker.jobs.single;

    final neighbour = pages.page(5);

    expect(unpacker.jobs, hasLength(1));
    unpacker.finish(job, 5);
    expect(await neighbour, pageBytes(5));
    unpacker.finish(job, 3);
    expect(await first, pageBytes(3));
  });

  test('a page outside the running job gets the next job, after it ends',
      () async {
    final pages = open(30);
    final near = pages.page(2);
    final job = unpacker.jobs.single;

    final far = pages.page(20);
    expect(unpacker.jobs, hasLength(1));

    unpacker.finish(job, 2);
    await near;
    unpacker.end(job);
    await pumpEventQueue();

    expect(unpacker.jobs, hasLength(2));
    expect(wanted(unpacker.jobs.last), [20, 21, 22, 23, 24]);
    unpacker.finish(unpacker.jobs.last, 20);
    expect(await far, pageBytes(20));
  });

  test('a page that comes to the wrong size fails alone', () async {
    final pages = open(6);
    final bad = pages.page(1);
    final good = pages.page(2);
    final job = unpacker.jobs.single;

    unpacker.finish(job, 1, bytes: [1, 2, 3]);
    unpacker.finish(job, 2);

    await expectLater(
        bad,
        throwsA(isA<PageUnavailable>()
            .having((e) => e.reason, 'reason', UnpackError.mismatch)));
    expect(await good, pageBytes(2));
    // It is not tried again.
    await expectLater(pages.page(1), throwsA(isA<PageUnavailable>()));
    expect(unpacker.jobs, hasLength(1));
  });

  test('a page with the right size and the wrong contents fails', () async {
    final pages = open(3);
    final bad = pages.page(0);

    // "page 0" and "page X" have the same length.
    unpacker.finish(unpacker.jobs.single, 0, bytes: 'page X'.codeUnits);

    await expectLater(
        bad,
        throwsA(isA<PageUnavailable>()
            .having((e) => e.reason, 'reason', UnpackError.mismatch)));
  });

  test('a page the unpacker could not read fails with its reason', () async {
    final pages = open(4);
    final bad = pages.page(0);

    unpacker.finish(unpacker.jobs.single, 0, error: UnpackError.unreadable);

    await expectLater(
        bad,
        throwsA(isA<PageUnavailable>()
            .having((e) => e.reason, 'reason', UnpackError.unreadable)));
    expect(problems, isEmpty);
  });

  test('a job that fails fails the pages it had left and reports the problem',
      () async {
    final pages = open(8);
    final a = pages.page(0);
    final b = pages.page(1);
    final job = unpacker.jobs.single;

    final failure = expectLater(
        b,
        throwsA(isA<PageUnavailable>()
            .having((e) => e.reason, 'reason', UnpackError.noSpace)));
    unpacker.finish(job, 0);
    unpacker.end(job, error: UnpackError.noSpace);

    expect(await a, pageBytes(0));
    await failure;
    expect(problems, [UnpackError.noSpace]);
  });

  test('a problem is reported once, however many pages it takes', () async {
    final pages = open(8);
    final ignored = [pages.page(0), pages.page(1), pages.page(2)]
        .map((f) => f.catchError((_) => pageBytes(0)))
        .toList();

    unpacker.end(unpacker.jobs.single, error: UnpackError.noSpace);
    await Future.wait(ignored);

    expect(problems, [UnpackError.noSpace]);
  });

  group('solid', () {
    test('one job unpacks every page, whatever is asked for', () async {
      final pages = open(10, solid: true);

      final last = pages.page(9);
      final first = pages.page(0);

      expect(unpacker.jobs, hasLength(1));
      final job = unpacker.jobs.single;
      expect(job.solid, isTrue);
      expect(wanted(job), [for (var i = 0; i < 10; i++) i]);

      unpacker.finish(job, 0);
      expect(await first, pageBytes(0));
      unpacker.finish(job, 9);
      expect(await last, pageBytes(9));
      expect(unpacker.jobs, hasLength(1));
    });

    test('a page waits until the job gets to it', () async {
      final pages = open(4, solid: true);
      var done = false;
      final later = pages.page(3).then((_) => done = true);

      unpacker.finish(unpacker.jobs.single, 0);
      await pumpEventQueue();
      expect(done, isFalse);

      unpacker.finish(unpacker.jobs.single, 3);
      await later;
      expect(done, isTrue);
    });

    test('a page the finished job never made fails', () async {
      final pages = open(3, solid: true);
      final missing = pages.page(2);

      unpacker.finish(unpacker.jobs.single, 0);
      unpacker.end(unpacker.jobs.single);

      await expectLater(missing, throwsA(isA<PageUnavailable>()));
    });
  });

  group('closing', () {
    test('cancels the running job, deletes the pages and fails waiters',
        () async {
      final pages = open(6);
      final waiting = pages.page(0);
      final other = pages.page(1);
      unpacker.finish(unpacker.jobs.single, 1);
      await other;
      expect(Directory('${folder.path}/comic').existsSync(), isTrue);

      pages.close();

      expect(unpacker.cancelled, [unpacker.jobs.single.id]);
      expect(Directory('${folder.path}/comic').existsSync(), isFalse);
      await expectLater(waiting, throwsA(isA<PageUnavailable>()));
      await expectLater(pages.page(2), throwsA(isA<PageUnavailable>()));
    });

    test('what the unpacker says afterwards is ignored', () async {
      final pages = open(6);
      final waiting = pages.page(0).catchError((_) => pageBytes(0));
      final job = unpacker.jobs.single;

      pages.close();
      unpacker.finish(job, 0);
      unpacker.end(job, error: UnpackError.noSpace);
      await waiting;

      expect(problems, isEmpty);
      expect(Directory('${folder.path}/comic').existsSync(), isFalse);
    });

    test('with nothing running cancels nothing', () {
      final pages = open(3);

      pages.close();

      expect(unpacker.cancelled, isEmpty);
    });
  });

  test('another comic\'s job is not mine', () async {
    final mine = open(4);
    final other = RarPages(
      unpacker: unpacker,
      source: 'content://other',
      folder: Directory('${folder.path}/other'),
      pages: pagesOf(4),
      solid: false,
      onProblem: problems.add,
    );
    final a = mine.page(0);
    final b = other.page(0);
    expect(unpacker.jobs, hasLength(2));

    unpacker.finish(unpacker.jobs[1], 0);
    expect(await b, pageBytes(0));
    unpacker.finish(unpacker.jobs[0], 0);
    expect(await a, pageBytes(0));
  });

  test('deleting all removes every comic\'s pages and nothing else', () async {
    final root = Directory('${folder.path}/rar_pages')..createSync();
    File('${root.path}/a/1').createSync(recursive: true);
    File('${root.path}/b/2').createSync(recursive: true);
    final keep = File('${folder.path}/keep')..createSync();

    RarPages.deleteAll(root);

    expect(root.existsSync(), isFalse);
    expect(keep.existsSync(), isTrue);
    // Nothing there is no trouble either.
    RarPages.deleteAll(root);
  });
}
