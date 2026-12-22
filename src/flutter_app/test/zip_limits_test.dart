// A zip page is unpacked to no more than its list says, and only if it matches
// the list's checksum (v2.17 Item 1): a tiny file can't unpack to gigabytes,
// and a zip can't borrow another comic's fingerprint with different pages.
import 'dart:io';
import 'dart:typed_data';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/zip_builder.dart';

Matcher _refused(UnreadableReason reason) => throwsA(
    isA<ArchiveUnreadable>().having((e) => e.reason, 'reason', reason));

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('digib00age_zip_'));
  tearDown(() => dir.deleteSync(recursive: true));

  // The first entry of a zip made from [entries], and its source.
  (ZipSource, ZipEntry) zipOf(List<RawEntry> entries) {
    final file = File(p.join(dir.path, 'comic.cbz'))
      ..writeAsBytesSync(buildZip(entries));
    final source = FileZipSource(file.path);
    return (source, readZipEntries(source).first);
  }

  final zeros = Uint8List(8 * 1024 * 1024);

  for (final (method, name) in [(8, 'deflate'), (12, 'bzip2')]) {
    test('a $name page that unpacks to more than its list says is refused',
        () {
      // Megabytes of zeros, listed as a kilobyte: the shape of a zip bomb.
      final (source, entry) = zipOf([
        RawEntry.of('p.jpg', zeros,
            method: method, size: 1024, crc32: 0),
      ]);
      final watch = Stopwatch()..start();

      expect(() => readZipEntry(source, entry),
          _refused(UnreadableReason.damaged));
      // Stopped near the kilobyte, not after unpacking the lot.
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('a $name page that unpacks to less than its list says is refused',
        () {
      final data = Uint8List.fromList(List.generate(5000, (i) => i * 7));
      final (source, entry) = zipOf([
        RawEntry.of('p.jpg', data, method: method, size: data.length + 10),
      ]);

      expect(() => readZipEntry(source, entry),
          _refused(UnreadableReason.damaged));
    });

    test('a $name page whose checksum is wrong is refused', () {
      final data = Uint8List.fromList(List.generate(5000, (i) => i * 7));
      final real = RawEntry.of('p.jpg', data, method: method);
      final (source, entry) = zipOf([
        RawEntry.of('p.jpg', data, method: method, crc32: real.crc32 ^ 1),
      ]);

      expect(() => readZipEntry(source, entry),
          _refused(UnreadableReason.damaged));
    });

    test('a good $name page is read', () {
      final data = Uint8List.fromList(List.generate(300000, (i) => i % 251));
      final (source, entry) = zipOf([RawEntry.of('p.jpg', data, method: method)]);

      expect(readZipEntry(source, entry), data);
    });
  }

  test('a stored page whose checksum is wrong is refused', () {
    final data = Uint8List.fromList(List.generate(500, (i) => i));
    final real = RawEntry.of('p.jpg', data, method: 0);
    final (source, entry) = zipOf([
      RawEntry.of('p.jpg', data, method: 0, crc32: real.crc32 + 1),
    ]);

    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.damaged));
  });

  test('a stored page whose packed size isn\'t its size is refused', () {
    final data = Uint8List.fromList(List.generate(500, (i) => i));
    final (source, entry) = zipOf([
      RawEntry.of('p.jpg', data, method: 0, size: 400),
    ]);

    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.damaged));
  });

  test('a page listed over the largest a page can be is refused unread', () {
    final (source, entry) = zipOf([
      RawEntry.of('p.jpg', [1, 2, 3], size: maxPageBytes + 1),
    ]);

    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.tooLarge));
  });

  test('a page at the largest size is not refused for its size', () {
    final (source, entry) = zipOf([
      RawEntry.of('p.jpg', [1, 2, 3], size: maxPageBytes),
    ]);

    // Refused only because it doesn't unpack to that.
    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.damaged));
  });

  test('a page packed far bigger than it unpacks to is refused unread', () {
    final (source, entry) = zipOf([
      RawEntry('p.jpg',
          method: 8, packed: Uint8List(10000), crc32: 0, size: 10),
    ]);

    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.damaged));
  });

  test('a broken deflate stream is damaged, not some other error', () {
    final (source, entry) = zipOf([
      RawEntry('p.jpg',
          method: 8,
          packed: Uint8List.fromList(List.filled(200, 0xFF)),
          crc32: 0,
          size: 1000),
    ]);

    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.damaged));
  });

  test('an unknown kind of packing is not supported', () {
    final (source, entry) = zipOf([
      RawEntry('p.jpg', method: 14, packed: [1, 2, 3], crc32: 0, size: 3),
    ]);

    expect(() => readZipEntry(source, entry),
        _refused(UnreadableReason.notSupported));
  });

  test('a password-protected page says so', () {
    final file = File(p.join(dir.path, 'locked.cbz'))
      ..writeAsBytesSync(buildZip([RawEntry.of('p.jpg', [1, 2, 3])]));
    // Set the encrypted flag in the list.
    final bytes = file.readAsBytesSync();
    final at = String.fromCharCodes(bytes).indexOf('PK\x01\x02');
    bytes[at + 8] |= 1;
    file.writeAsBytesSync(bytes);
    final source = FileZipSource(file.path);

    expect(() => readZipEntry(source, readZipEntries(source).first),
        _refused(UnreadableReason.passwordProtected));
  });

  test('an empty page is read', () {
    final (source, entry) = zipOf([RawEntry.of('p.jpg', const [], method: 8)]);

    expect(readZipEntry(source, entry), isEmpty);
  });
}
