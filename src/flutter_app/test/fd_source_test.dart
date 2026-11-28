// Reading a file through the descriptor Android hands over (v2.7 Item 5).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:digib00age/services/fd_source.dart';
import 'package:digib00age/services/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late FakeDescriptors io;

  setUp(() => io = FakeDescriptors());

  FdSource sourceOf(List<int> bytes) => FdSource(io.add(bytes), io);

  test('a zip reads back when each read gives only a few bytes', () {
    io.atMost = 7;
    final source = sourceOf(cbzBytes(pages: 2));

    final entries = readZipEntries(source);

    expect([for (final e in entries) e.name], ['p1.jpg', 'p2.jpg']);
    expect(utf8.decode(readZipEntry(source, entries[1])), 'page 2');
  });

  test('a file that has shrunk is refused, without reading for ever', () {
    final bytes = cbzBytes();
    final source = sourceOf(bytes);
    final entries = readZipEntries(source);
    // The size says one thing, and reading stops short of it.
    io.endsAt = 10;

    expect(() => readZipEntries(source), throwsFormatException);
    expect(() => readZipEntry(source, entries[0]), throwsFormatException);
    expect(io.reads, lessThan(20));
  });

  test("a descriptor that can't be read at a chosen position isn't seekable",
      () {
    final source = sourceOf(cbzBytes());
    expect(source.isSeekable, isTrue);

    io.seekable = false;

    expect(source.isSeekable, isFalse);
  });

  test('closing twice closes once, and nothing can be read afterwards', () {
    final source = sourceOf(cbzBytes());

    source.close();
    source.close();

    expect(io.closed, hasLength(1));
    // The number may belong to another file by now.
    expect(() => readZipEntries(source), throwsA(isA<FileSystemException>()));
    expect(io.reads, 0);
  });

  test('a failed read is passed on', () {
    final source = sourceOf(cbzBytes());
    io.fails = true;

    expect(() => readZipEntries(source), throwsA(isA<FileSystemException>()));
  });

  test('a read is no longer than asked', () {
    final source = sourceOf(List.generate(100, (i) => i));

    final read = source.withBytes((bytes) => bytes.read(10, 5));

    expect(read, Uint8List.fromList([10, 11, 12, 13, 14]));
  });
}
