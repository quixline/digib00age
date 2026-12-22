// What kind of archive a file is, told from its first bytes, and the codes for
// the ones that can't be read (v2.9 Item 2).
import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/fd_source.dart';
import 'package:digib00age/services/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late FakeDescriptors io;

  setUp(() => io = FakeDescriptors());

  ArchiveKind kindOf(List<int> bytes) =>
      sniffArchive(FdSource(io.add(bytes), io));

  const rar4 = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00];
  const rar5 = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00];

  group('sniffArchive', () {
    test('a zip is a zip, whatever it is called', () {
      expect(kindOf(cbzBytes()), ArchiveKind.zip);
    });

    test('an empty zip is a zip', () {
      expect(kindOf([0x50, 0x4B, 0x05, 0x06, ...List.filled(18, 0)]),
          ArchiveKind.zip);
    });

    test('RAR4 and RAR5 are told apart by their signatures', () {
      expect(kindOf([...rar4, 0x00, 0x00]), ArchiveKind.rar4);
      expect(kindOf([...rar5, 0x00, 0x00]), ArchiveKind.rar5);
    });

    test('a file that is only a signature is still that kind', () {
      expect(kindOf(rar4), ArchiveKind.rar4);
      expect(kindOf(rar5), ArchiveKind.rar5);
    });

    test('RAR 1.x, an unknown version and junk are unknown', () {
      expect(kindOf([0x52, 0x45, 0x7E, 0x5E, 0, 0, 0, 0]), ArchiveKind.unknown);
      expect(kindOf([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x02, 0x00]),
          ArchiveKind.unknown);
      expect(kindOf('not an archive at all'.codeUnits), ArchiveKind.unknown);
    });

    test('a file too short to tell, or empty, is unknown', () {
      expect(kindOf([0x50, 0x4B]), ArchiveKind.unknown);
      expect(kindOf(<int>[]), ArchiveKind.unknown);
    });

    test('a file that gives back less than asked is not read past its end', () {
      io.atMost = 3;
      expect(kindOf(rar5), ArchiveKind.rar5);
    });
  });

  group('a zip entry is a page entry', () {
    test('with its name, checksum and size', () {
      final source = FdSource(io.add(cbzBytes(pages: 1)), io);

      final PageEntry entry = readZipEntries(source).single;

      expect(entry.name, 'p1.jpg');
      expect(entry.size, 6);
      expect(entry.crc32, isNonZero);
    });
  });

  group('ArchiveUnreadable', () {
    test('is a format exception that carries its reason', () {
      for (final reason in UnreadableReason.values) {
        final error = ArchiveUnreadable(reason);
        expect(error, isA<FormatException>());
        expect(error.reason, reason);
        expect(error.message, isNotEmpty);
      }
    });

    test('has every reason the design lists', () {
      expect(UnreadableReason.values.map((r) => r.name), [
        'notSupported',
        'damaged',
        'passwordProtected',
        'multiPart',
        'solidRar4',
        'noChecksums',
        'tooLarge',
      ]);
    });
  });
}
