// Reading the list of files in a RAR without unpacking it (v2.9 Item 2).
import 'dart:io';
import 'dart:typed_data';

import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/fd_source.dart';
import 'package:digib00age/services/rar_reader.dart';
import 'package:digib00age/services/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/rar_builder.dart';

void main() {
  late FakeDescriptors io;

  setUp(() => io = FakeDescriptors());

  RarListing read(List<int> bytes) =>
      readRarListing(FdSource(io.add(bytes), io));

  Matcher unreadable(UnreadableReason reason) => throwsA(
      isA<ArchiveUnreadable>().having((e) => e.reason, 'reason', reason));

  group('RAR5', () {
    test('lists each file with its name, checksum and size', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('001.jpg', size: 1234, crc: 0xDEADBEEF),
        rar5File('sub/002.png', size: 99, crc: 7),
        rar5End(),
      ]));

      expect(listing.kind, ArchiveKind.rar5);
      expect([for (final e in listing.entries) e.name], ['001.jpg', 'sub/002.png']);
      expect(listing.entries[0].crc32, 0xDEADBEEF);
      expect(listing.entries[0].size, 1234);
      expect(listing.entries[1].crc32, 7);
      expect(listing.entries.every((e) => e.hasChecksum), isTrue);
      expect(listing.solid, isFalse);
      expect(listing.volume, isFalse);
      expect(listing.headersEncrypted, isFalse);
    });

    test('a size over 4 GB is read whole', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('big.jpg', size: 5 * 1024 * 1024 * 1024, crc: 1),
        rar5End(),
      ]));

      expect(listing.entries.single.size, 5 * 1024 * 1024 * 1024);
    });

    test('data areas are skipped by position, not read', () {
      final data = Uint8List(1 << 20);
      final listing = read(rar5Archive([
        rar5Main(),
        for (var i = 0; i < 3; i++)
          rar5File('$i.jpg', size: data.length, crc: i, data: data),
        rar5End(),
      ]));

      expect(listing.entries, hasLength(3));
      expect(listing.entries[2].name, '2.jpg');
      // A read or so for each header, nothing for the 3 MB between them.
      expect(io.reads, lessThan(12));
    });

    test('names are UTF-8 with forward slashes', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('Café/страница 01.png', crc: 1),
        rar5File(r'a\b.jpg', crc: 2),
        rar5End(),
      ]));

      expect([for (final e in listing.entries) e.name],
          ['Café/страница 01.png', 'a/b.jpg']);
    });

    test('a name that is not UTF-8 is read as far as it goes', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('', rawName: [0x61, 0xFF, 0x2E, 0x6A], crc: 1),
        rar5End(),
      ]));

      expect(listing.entries.single.name, startsWith('a'));
      expect(listing.entries.single.name, endsWith('.j'));
    });

    test('directories, links, encrypted files and missing checksums are marked',
        () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('dir', directory: true, crc: null),
        rar5File('link.jpg', link: true, crc: 1),
        rar5File('secret.jpg', encrypted: true, crc: 1),
        rar5File('blake.jpg', blake2: true, crc: null, size: 5),
        rar5File('plain.jpg', crc: 1),
        rar5End(),
      ]));

      final byName = {for (final e in listing.entries) e.name: e};
      expect(byName['dir']!.isDirectory, isTrue);
      expect(byName['link.jpg']!.isLink, isTrue);
      expect(byName['secret.jpg']!.encrypted, isTrue);
      expect(byName['blake.jpg']!.hasChecksum, isFalse);
      expect(byName['plain.jpg']!.isDirectory, isFalse);
      expect(byName['plain.jpg']!.isLink, isFalse);
      expect(byName['plain.jpg']!.encrypted, isFalse);
      expect(byName['plain.jpg']!.hasChecksum, isTrue);
    });

    test('solid, multi-volume and continued files are noted', () {
      final solid = read(rar5Archive([rar5Main(solid: true), rar5End()]));
      expect(solid.solid, isTrue);

      final volume = read(rar5Archive([
        rar5Main(volume: true),
        rar5File('a.jpg', crc: 1, continuedInto: true),
        rar5End(),
      ]));
      expect(volume.volume, isTrue);
      expect(volume.entries.single.continued, isTrue);

      final later = read(rar5Archive([
        rar5Main(volume: true),
        rar5File('a.jpg', crc: 1, continuedFrom: true),
        rar5End(),
      ]));
      expect(later.entries.single.continued, isTrue);
    });

    test('an encrypted file list is noted, and nothing after it is read', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5EncryptionHeader(),
        List.filled(300, 0xAB),
      ]));

      expect(listing.headersEncrypted, isTrue);
      expect(listing.entries, isEmpty);
    });

    test('a RAR made with -hp starts with the encryption header', () {
      final listing = read(rar5Archive([
        rar5EncryptionHeader(),
        List.filled(300, 0xAB),
      ]));

      expect(listing.headersEncrypted, isTrue);
      expect(listing.entries, isEmpty);
    });

    test('a block of a kind it does not know is skipped', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5Block(77, body: [1, 2, 3], data: [9, 9, 9]),
        rar5File('a.jpg', crc: 1),
        rar5End(),
      ]));

      expect(listing.entries.single.name, 'a.jpg');
    });

    test('an archive with no end block, cut at a block, is accepted', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('a.jpg', crc: 1),
      ]));

      expect(listing.entries.single.name, 'a.jpg');
    });

    test('nothing after the end block is read', () {
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('a.jpg', crc: 1),
        rar5End(),
        List.filled(50, 0xEE),
      ]));

      expect(listing.entries, hasLength(1));
    });

    test('it reads the same when each read gives a few bytes', () {
      io.atMost = 3;
      final listing = read(rar5Archive([
        rar5Main(),
        rar5File('a.jpg', size: 5, crc: 1, data: Uint8List(40)),
        rar5File('b.jpg', size: 6, crc: 2),
        rar5End(),
      ]));

      expect([for (final e in listing.entries) e.name], ['a.jpg', 'b.jpg']);
    });

    group('is damaged when', () {
      test('only the signature is there', () {
        expect(() => read(rar5Signature), unreadable(UnreadableReason.damaged));
      });

      test('the first block is not the main header', () {
        expect(() => read(rar5Archive([rar5File('a.jpg', crc: 1), rar5End()])),
            unreadable(UnreadableReason.damaged));
      });

      test("a header's checksum is wrong", () {
        expect(
            () => read(rar5Archive([
                  rar5Main(),
                  rar5File('a.jpg', crc: 1, badCrc: true),
                  rar5End(),
                ])),
            unreadable(UnreadableReason.damaged));
      });

      test('a header is cut short', () {
        final whole = rar5Archive([rar5Main(), rar5File('a.jpg', crc: 1)]);
        expect(() => read(whole.sublist(0, whole.length - 3)),
            unreadable(UnreadableReason.damaged));
      });

      test('a data area runs past the end of the file', () {
        final whole = rar5Archive([
          rar5Main(),
          rar5File('a.jpg', crc: 1, data: Uint8List(100)),
          rar5End(),
        ]);
        expect(() => read(whole.sublist(0, whole.length - 60)),
            unreadable(UnreadableReason.damaged));
      });

      test('a header says it is empty, or enormous', () {
        expect(
            () => read(
                [...rar5Signature, ...rar5Main(), 0, 0, 0, 0, 0, 1, 2, 3, 4]),
            unreadable(UnreadableReason.damaged));
        expect(
            () => read([
                  ...rar5Signature,
                  ...rar5Main(),
                  0, 0, 0, 0, ...vint(10 * 1024 * 1024), 2, 0,
                ]),
            unreadable(UnreadableReason.damaged));
      });
    });

    test('a file that is not a RAR is not supported', () {
      expect(() => read(cbzBytes()), unreadable(UnreadableReason.notSupported));
      expect(() => read('plain text'.codeUnits),
          unreadable(UnreadableReason.notSupported));
      expect(() => read(<int>[]), unreadable(UnreadableReason.notSupported));
    });

    test('a file that has gone is a file system error, as for a zip', () {
      expect(() => readRarListing(FileZipSource('/nowhere/gone.cbr')),
          throwsA(isA<FileSystemException>()));
    });
  });

  group('RAR4', () {
    // A name field as RAR stores one with a Unicode name: the plain name, a
    // zero, then the encoded form.
    List<int> stored(String plain, List<int> encoded) =>
        [...plain.codeUnits, 0, ...encoded];

    String nameOf(String plain, List<int> encoded) => read(rar4Archive([
          rar4Main(),
          rar4File('', rawName: stored(plain, encoded), unicode: true),
          rar4End(),
        ])).entries.single.name;

    test('lists each file with its name, checksum and size', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('001.jpg', size: 1234, crc: 0xDEADBEEF),
        rar4File('sub/002.png', size: 99, crc: 7),
        rar4End(),
      ]));

      expect(listing.kind, ArchiveKind.rar4);
      expect([for (final e in listing.entries) e.name], ['001.jpg', 'sub/002.png']);
      expect(listing.entries[0].crc32, 0xDEADBEEF);
      expect(listing.entries[0].size, 1234);
      expect(listing.entries[1].crc32, 7);
      expect(listing.entries.every((e) => e.hasChecksum), isTrue);
      expect(listing.solid, isFalse);
      expect(listing.volume, isFalse);
      expect(listing.headersEncrypted, isFalse);
    });

    test('a size over 4 GB is read whole', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('big.jpg', size: 5 * 1024 * 1024 * 1024, crc: 1),
        rar4End(),
      ]));

      expect(listing.entries.single.size, 5 * 1024 * 1024 * 1024);
    });

    test('data areas are skipped by position, not read', () {
      final data = Uint8List(1 << 20);
      final listing = read(rar4Archive([
        rar4Main(),
        for (var i = 0; i < 3; i++)
          rar4File('$i.jpg', size: data.length, crc: i, data: data),
        rar4End(),
      ]));

      expect(listing.entries, hasLength(3));
      expect(io.reads, lessThan(12));
    });

    test('names without the Unicode flag are UTF-8 with forward slashes', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('Café/page 1.png', crc: 1),
        rar4File(r'a\b.jpg', crc: 2),
        rar4End(),
      ]));

      expect([for (final e in listing.entries) e.name],
          ['Café/page 1.png', 'a/b.jpg']);
    });

    group('Unicode names', () {
      test('letters kept as they are, one byte each', () {
        expect(
            nameOf('e.jpg', [0x00, 0x00, 0xE9, 0x2E, 0x6A, 0x70, 0x00, 0x67]),
            'é.jpg');
      });

      test('letters in a block of 256 given by a high byte', () {
        expect(
            nameOf('?.jpg', [0x04, 0x40, 0x36, 0x2E, 0x6A, 0x70, 0x00, 0x67]),
            'ж.jpg');
      });

      test('two bytes each, which makes a pair for an emoji', () {
        expect(
            nameOf('?.jpg', [
              0x00, 0xA0, 0x3D, 0xD8, 0x00, 0xDE, 0x2E, 0x6A, 0x00, 0x70, 0x67
            ]),
            '😀.jpg');
      });

      test('a run copied from the plain name', () {
        expect(nameOf('e page.jpg', [0x00, 0x30, 0xE9, 0x07]), 'é page.jpg');
      });

      test('a run copied from the plain name and shifted', () {
        // Each letter plus one, in the block of 0x0400.
        expect(nameOf('abc', [0x04, 0xC0, 0x81, 0x01]), 'ѢѣѤ');
      });

      test('a name field with no zero is read as it is', () {
        final listing = read(rar4Archive([
          rar4Main(),
          rar4File('plain.jpg', crc: 1, unicode: true),
          rar4End(),
        ]));

        expect(listing.entries.single.name, 'plain.jpg');
      });

      test('an encoding that runs short stops at what it has', () {
        // The run says three letters are to be copied; the plain name has one.
        expect(nameOf('a', [0x00, 0x30, 0x41, 0x05]), 'A');
      });
    });

    test('directories, links, encrypted files and solid files are marked', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('dir', directory: true),
        rar4File('link.jpg', host: 3, attributes: 0xA1FF),
        rar4File('secret.jpg', encrypted: true, crc: 1),
        rar4File('later.jpg', solid: true, crc: 2),
        rar4File('plain.jpg', crc: 3),
        rar4End(),
      ]));

      final byName = {for (final e in listing.entries) e.name: e};
      expect(byName['dir']!.isDirectory, isTrue);
      expect(byName['link.jpg']!.isLink, isTrue);
      expect(byName['secret.jpg']!.encrypted, isTrue);
      expect(byName['later.jpg']!.encrypted, isFalse);
      expect(byName['plain.jpg']!.isDirectory, isFalse);
      expect(byName['plain.jpg']!.isLink, isFalse);
      expect(byName['plain.jpg']!.hasChecksum, isTrue);
    });

    test('a Windows file with link-like attributes is not a link', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('a.jpg', host: 2, attributes: 0xA1FF, crc: 1),
        rar4End(),
      ]));

      expect(listing.entries.single.isLink, isFalse);
    });

    test('solid, multi-volume and continued files are noted', () {
      expect(read(rar4Archive([rar4Main(solid: true), rar4End()])).solid, isTrue);

      final volume = read(rar4Archive([
        rar4Main(volume: true),
        rar4File('a.jpg', crc: 1, continuedInto: true),
        rar4End(),
      ]));
      expect(volume.volume, isTrue);
      expect(volume.entries.single.continued, isTrue);

      final later = read(rar4Archive([
        rar4Main(volume: true),
        rar4File('a.jpg', crc: 1, continuedFrom: true),
        rar4End(),
      ]));
      expect(later.entries.single.continued, isTrue);
    });

    test('an encrypted file list is noted, and nothing after it is read', () {
      final listing = read(rar4Archive([
        rar4Main(headersEncrypted: true),
        List.filled(300, 0xAB),
      ]));

      expect(listing.headersEncrypted, isTrue);
      expect(listing.entries, isEmpty);
    });

    test('service blocks and unknown blocks are skipped by their size', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4Block(0x7A, 0x8000,
            after: [...le32(10), ...List.filled(5, 1)], data: Uint8List(10)),
        rar4Block(0x99, 0x0000, after: [1, 2, 3]),
        rar4File('a.jpg', crc: 1),
        rar4End(),
      ]));

      expect(listing.entries.single.name, 'a.jpg');
    });

    test('an archive with no end block, cut at a block, is accepted', () {
      final listing = read(rar4Archive([rar4Main(), rar4File('a.jpg', crc: 1)]));

      expect(listing.entries.single.name, 'a.jpg');
    });

    test('nothing after the end block is read', () {
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('a.jpg', crc: 1),
        rar4End(),
        List.filled(50, 0xEE),
      ]));

      expect(listing.entries, hasLength(1));
    });

    test('it reads the same when each read gives a few bytes', () {
      io.atMost = 3;
      final listing = read(rar4Archive([
        rar4Main(),
        rar4File('a.jpg', size: 5, crc: 1, data: Uint8List(40)),
        rar4File('b.jpg', size: 6, crc: 2),
        rar4End(),
      ]));

      expect([for (final e in listing.entries) e.name], ['a.jpg', 'b.jpg']);
    });

    group('is damaged when', () {
      test('only the signature is there', () {
        expect(() => read(rar4Signature), unreadable(UnreadableReason.damaged));
      });

      test('the first block is not the main header', () {
        expect(() => read(rar4Archive([rar4File('a.jpg', crc: 1), rar4End()])),
            unreadable(UnreadableReason.damaged));
      });

      test("a header's checksum is wrong", () {
        for (final bad in [
          rar4File('a.jpg', crc: 1, badCrc: true),
          rar4Block(0x7A, 0, badCrc: true),
        ]) {
          expect(() => read(rar4Archive([rar4Main(), bad, rar4End()])),
              unreadable(UnreadableReason.damaged));
        }
        expect(
            () => read(rar4Archive([
                  rar4Block(0x73, 0, after: List.filled(6, 0), badCrc: true),
                  rar4End(),
                ])),
            unreadable(UnreadableReason.damaged));
      });

      test('a header is cut short', () {
        final whole = rar4Archive([rar4Main(), rar4File('a.jpg', crc: 1)]);
        expect(() => read(whole.sublist(0, whole.length - 3)),
            unreadable(UnreadableReason.damaged));
        expect(() => read(whole.sublist(0, 7 + 4)),
            unreadable(UnreadableReason.damaged));
      });

      test('a data area runs past the end of the file', () {
        final whole = rar4Archive([
          rar4Main(),
          rar4File('a.jpg', crc: 1, data: Uint8List(100)),
          rar4End(),
        ]);
        expect(() => read(whole.sublist(0, whole.length - 60)),
            unreadable(UnreadableReason.damaged));
      });

      test('a header says it is smaller than its own fields', () {
        final block = rar4Main();
        // The size field is bytes 5 and 6 of a block.
        final broken = [...block]..[5] = 3;
        expect(() => read([...rar4Signature, ...broken]),
            unreadable(UnreadableReason.damaged));
      });

      test('a name is longer than its header', () {
        final block = rar4File('a.jpg', crc: 1);
        // The name length field is at 26 and 27 of a file block.
        final broken = [...block]..[26] = 200;
        expect(() => read(rar4Archive([rar4Main(), broken, rar4End()])),
            unreadable(UnreadableReason.damaged));
      });
    });

    test('RAR before version 3 is not supported', () {
      expect(
          () => read([0x52, 0x45, 0x7E, 0x5E, ...List.filled(30, 0)]),
          unreadable(UnreadableReason.notSupported));
    });
  });
}
