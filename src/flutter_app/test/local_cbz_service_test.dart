// Reading a CBZ from storage a page at a time (BUG-066), across the kinds of zip
// file a comic can be.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// What each fixture below holds: two pages, a folder entry and a text file.
final _one = utf8.encode('one ' * 40);
final _two = utf8.encode('two ' * 40);

// Written by Python's zipfile, for layouts the Dart encoder doesn't produce.
const _dataDescriptors =
    'UEsDBBQACAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAYS9QSwcIAAAAAAAAAAAAAAAAUEsDBB'
    'QACAAIAAAAIQAAAAAAAAAAAAAAAAAJAAAAYi8wMDIucG5nKynPVygZxBgAUEsHCJPbI8sJ'
    'AAAAoAAAAFBLAwQUAAgACAAAACEAAAAAAAAAAAAAAAAACQAAAGEvMDAxLmpwZ8vPS1XIH8'
    'QYAFBLBwhVu+/uCQAAAKAAAABQSwMEFAAIAAgAAAAhAAAAAAAAAAAAAAAAAAkAAABub3Rl'
    'cy50eHTLyy9RSFQoSExPBQBQSwcI8S7+fwwAAAAKAAAAUEsBAhQAFAAIAAAAAAAhAAAAAA'
    'AAAAAAAAAAAAIAAAAAAAAAAAAAAIABAAAAAGEvUEsBAhQAFAAIAAgAAAAhAJPbI8sJAAAA'
    'oAAAAAkAAAAAAAAAAAAAAIABMAAAAGIvMDAyLnBuZ1BLAQIUABQACAAIAAAAIQBVu+/uCQ'
    'AAAKAAAAAJAAAAAAAAAAAAAACAAXAAAABhLzAwMS5qcGdQSwECFAAUAAgACAAAACEA8S7+'
    'fwwAAAAKAAAACQAAAAAAAAAAAAAAgAGwAAAAbm90ZXMudHh0UEsFBgAAAAAEAAQA1QAAAP'
    'MAAAAAAA==';
const _zip64 =
    'UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAYS9QSwMELQAAAAgAAAAhAJPbI8v///'
    '///////wkAFABiLzAwMi5wbmcBABAAoAAAAAAAAAAJAAAAAAAAACspz1coGcQYAFBLAwQt'
    'AAAACAAAACEAVbvv7v//////////CQAUAGEvMDAxLmpwZwEAEACgAAAAAAAAAAkAAAAAAA'
    'AAy89LVcgfxBgAUEsDBC0AAAAIAAAAIQDxLv5///////////8JABQAbm90ZXMudHh0AQAQ'
    'AAoAAAAAAAAADAAAAAAAAADLyy9RSFQoSExPBQBQSwECFAAUAAAAAAAAACEAAAAAAAAAAA'
    'AAAAAAAgAAAAAAAAAAAAAAgAEAAAAAYS9QSwECLQAtAAAACAAAACEAk9sjy///////////'
    'CQAcAAAAAAAAAAAAgAH/////Yi8wMDIucG5nAQAYAKAAAAAAAAAACQAAAAAAAAAgAAAAAA'
    'AAAFBLAQItAC0AAAAIAAAAIQBVu+/u//////////8JABwAAAAAAAAAAACAAf////9hLzAw'
    'MS5qcGcBABgAoAAAAAAAAAAJAAAAAAAAAGQAAAAAAAAAUEsBAi0ALQAAAAgAAAAhAPEu/n'
    '///////////wkAHAAAAAAAAAAAAIAB/////25vdGVzLnR4dAEAGAAKAAAAAAAAAAwAAAAA'
    'AAAAqAAAAAAAAABQSwYGLAAAAAAAAAAtAC0AAAAAAAAAAAAEAAAAAAAAAAQAAAAAAAAAKQ'
    'EAAAAAAADvAAAAAAAAAFBLBgcAAAAAGAIAAAAAAAABAAAAUEsFBgAAAAAEAAQAKQEAAO8A'
    'AAAAAA==';
const _bzip2 =
    'UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAYS9QSwMELgAAAAwAAAAhAJPbI8swAA'
    'AAoAAAAAkAAABiLzAwMi5wbmdCWmg5MUFZJlNZH963PgAAO5GAQAAAAISAIAAwzTQKUGCc'
    'JonCeLuSKcKEgP71ufBQSwMELgAAAAwAAAAhAFW77+4uAAAAoAAAAAkAAABhLzAwMS5qcG'
    'dCWmg5MUFZJlNZpKWmagAAT5EAQAACAaAAMM00ClBgmicJwni7kinChIUlLTNQUEsDBC4A'
    'AAAMAAAAIQDxLv5/MAAAAAoAAAAJAAAAbm90ZXMudHh0QlpoOTFBWSZTWb4GuFcAAAMRgE'
    'AAIoHEACAAMQwIINNqaRKGnE8XckU4UJC+BrhXUEsBAhQAFAAAAAAAAAAhAAAAAAAAAAAA'
    'AAAAAAIAAAAAAAAAAAAAAIABAAAAAGEvUEsBAi4ALgAAAAwAAAAhAJPbI8swAAAAoAAAAA'
    'kAAAAAAAAAAAAAAIABIAAAAGIvMDAyLnBuZ1BLAQIuAC4AAAAMAAAAIQBVu+/uLgAAAKAA'
    'AAAJAAAAAAAAAAAAAACAAXcAAABhLzAwMS5qcGdQSwECLgAuAAAADAAAACEA8S7+fzAAAA'
    'AKAAAACQAAAAAAAAAAAAAAgAHMAAAAbm90ZXMudHh0UEsFBgAAAAAEAAQA1QAAACMBAAAA'
    'AA==';

/// A zip made by the Dart encoder, pages either compressed or stored.
List<int> _encoded({required bool compress}) {
  final archive = Archive();
  for (final (name, data) in [
    ('b/002.png', _two),
    ('a/001.jpg', _one),
    ('notes.txt', utf8.encode('not a page')),
  ]) {
    archive.addFile(compress
        ? ArchiveFile(name, data.length, data)
        : ArchiveFile.noCompress(name, data.length, data));
  }
  return ZipEncoder().encode(archive)!;
}

/// [zip] with [comment] added to the end, as comic tagging tools do.
List<int> _commented(List<int> zip, String comment) {
  final out = Uint8List.fromList([...zip, ...utf8.encode(comment)]);
  ByteData.sublistView(out).setUint16(zip.length - 2, comment.length, Endian.little);
  return out;
}

/// The zip64 fixture with the old end record deferring to the zip64 one, as in
/// files too big for the old fields.
List<int> _zip64Only() {
  final out = base64.decode(_zip64);
  final end = ByteData.sublistView(out, out.length - 22);
  end.setUint16(8, 0xFFFF, Endian.little);
  end.setUint16(10, 0xFFFF, Endian.little);
  end.setUint32(12, 0xFFFFFFFF, Endian.little);
  end.setUint32(16, 0xFFFFFFFF, Endian.little);
  return out;
}

void main() {
  late Directory dir;
  late LocalCbzService service;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('digib00age_cbz_');
    service = LocalCbzService();
  });

  tearDown(() {
    service.clear();
    dir.deleteSync(recursive: true);
  });

  String write(List<int> bytes, [String name = 'comic.cbz']) {
    final file = File(p.join(dir.path, name))..writeAsBytesSync(bytes);
    return file.path;
  }

  final layouts = <String, List<int>>{
    'compressed pages': _encoded(compress: true),
    'stored pages': _encoded(compress: false),
    'with an archive comment':
        _commented(_encoded(compress: true), '{"ComicBookInfo/1.0": "${'x' * 3000}"}'),
    'with data descriptors': base64.decode(_dataDescriptors),
    'zip64': base64.decode(_zip64),
    'zip64 end record only': _zip64Only(),
    'bzip2 compressed pages': base64.decode(_bzip2),
  };

  for (final MapEntry(key: layout, value: bytes) in layouts.entries) {
    test('reads the pages in name order: $layout', () {
      final path = write(bytes);

      expect(service.listPages(path), ['a/001.jpg', 'b/002.png']);
      expect(service.countPages(path), 2);
      expect(service.readPage(path, 0), _one);
      expect(service.readPage(path, 1), _two);
    });
  }

  test('a page past the end is a range error', () {
    final path = write(_encoded(compress: true));

    expect(() => service.readPage(path, 2), throwsRangeError);
    expect(() => service.readPage(path, -1), throwsRangeError);
  });

  for (final (what, bytes) in [
    ('a RAR file', utf8.encode('Rar! not a zip archive' * 10000)),
    ('an empty file', <int>[]),
    ('a zip cut short', _encoded(compress: false).sublist(0, 200)),
  ]) {
    test('$what is refused', () {
      final path = write(bytes);

      expect(() => service.listPages(path), throwsA(anything));
      expect(() => service.countPages(path), throwsA(anything));
    }, timeout: const Timeout(Duration(seconds: 10)));
  }

  test('a page is read from the file when it is asked for, not on opening', () {
    final path = write(_encoded(compress: false));
    service.listPages(path);

    // Change page 1 where it lies. Stored pages appear in the file as they are.
    final bytes = File(path).readAsBytesSync();
    final at = String.fromCharCodes(bytes).indexOf('one one');
    bytes.setAll(at, utf8.encode('ONE'));
    File(path).writeAsBytesSync(bytes);

    expect(utf8.decode(service.readPage(path, 0)), startsWith('ONE one'));
  });

  test('only recently read pages are kept in memory', () {
    // Five 20 MB pages: more than should be held at once.
    final archive = Archive();
    for (var i = 0; i < 5; i++) {
      final data = Uint8List(20 * 1024 * 1024)..[0] = i;
      archive.addFile(ArchiveFile.noCompress('$i.jpg', data.length, data));
    }
    final path = write(ZipEncoder().encode(archive)!);

    final read = [for (var i = 0; i < 5; i++) service.readPage(path, i)];

    // The viewer relies on getting the same bytes back for a page on screen,
    // or it decodes the picture again on every redraw.
    expect(identical(service.readPage(path, 4), read[4]), isTrue);
    expect(identical(service.readPage(path, 3), read[3]), isTrue);
    final first = service.readPage(path, 0);
    expect(identical(first, read[0]), isFalse, reason: 'page 0 should have been let go');
    expect(first[0], 0);
  });

  test('Mac junk files are not pages', () {
    final archive = Archive();
    for (final name in [
      'p1.jpg',
      '__MACOSX/p1.jpg',
      'a/__MACOSX/x.jpg',
      'a/._p1.jpg',
      '.hidden.png',
    ]) {
      archive.addFile(ArchiveFile(name, 1, [1]));
    }
    final path = write(ZipEncoder().encode(archive)!);

    expect(service.listPages(path), ['p1.jpg']);
    expect(service.countPages(path), 1);
  });

  test('pages kept for one file are not served for another', () {
    final first = write(_encoded(compress: true), 'first.cbz');
    final second = write(cbzWith(utf8.encode('other')), 'second.cbz');

    expect(service.readPage(first, 0), _one);
    expect(service.readPage(second, 0), utf8.encode('other'));
    expect(service.readPage(first, 0), _one);
  });

  test('the file is not held open between reads', () {
    final path = write(_encoded(compress: true));
    service.readPage(path, 0);

    File(path).deleteSync();

    expect(File(path).existsSync(), isFalse);
  });

  group('fingerprint', () {
    final pages = {'a/001.jpg': _one, 'b/002.png': _two};

    String of(List<int> bytes, [String name = 'comic.cbz']) =>
        service.fingerprint(write(bytes, name));

    // The stored identity of every device comic: it must not change by accident.
    test("is a hash of each page's CRC-32 and unpacked size, in page order", () {
      final data = ByteData(24);
      for (final (i, page) in [_one, _two].indexed) {
        data.setUint32(i * 12, getCrc32(page), Endian.little);
        data.setUint64(i * 12 + 4, page.length, Endian.little);
      }

      expect(of(_zipOf(pages)),
          sha256.convert(data.buffer.asUint8List()).toString());
    });

    test('does not depend on how the file is packed', () {
      expect({for (final bytes in layouts.values) of(bytes)}, hasLength(1));
    });

    test('survives a rename, a metadata edit and added Mac files', () {
      final plain = of(_zipOf(pages));

      expect(of(_zipOf(pages), 'renamed.cbz'), plain);
      expect(
          of(_zipOf({...pages, 'ComicInfo.xml': utf8.encode('<ComicInfo/>')})),
          plain);
      expect(
          of(_zipOf({
            '__MACOSX/a/001.jpg': [1],
            'a/._001.jpg': [2],
            ...pages,
          })),
          plain);
    });

    test('differs when a page changes, is added or removed', () {
      final seen = {
        of(_zipOf(pages)),
        of(_zipOf({...pages, 'b/002.png': utf8.encode('changed')})),
        of(_zipOf({...pages, 'c/003.png': _one})),
        of(_zipOf({'a/001.jpg': _one})),
      };

      expect(seen, hasLength(4));
    });

    test('does not unpack any page', () {
      final path = write(_encoded(compress: false));
      final before = service.fingerprint(path);
      final bytes = File(path).readAsBytesSync();
      bytes.setAll(String.fromCharCodes(bytes).indexOf('one one'),
          utf8.encode('ONE'));
      File(path).writeAsBytesSync(bytes);

      expect(service.fingerprint(path), before);
    });

    test('reads the file as it is now', () {
      final path = write(_zipOf(pages));
      service.listPages(path);
      final before = service.fingerprint(path);

      write(_zipOf({'a/001.jpg': _two}));

      expect(service.fingerprint(path), isNot(before));
    });
  });

  test('counting pages does not leave an old copy of the file remembered', () {
    final path = write(_encoded(compress: true));
    expect(service.countPages(path), 2);

    write(cbzWith(utf8.encode('replaced')));

    expect(service.listPages(path), ['only.jpg']);
  });
}

/// A zip of stored entries, in the order given.
List<int> _zipOf(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final MapEntry(key: name, value: data) in entries.entries) {
    // The encoder needs bytes, not a plain list, for a stored entry.
    archive.addFile(ArchiveFile.noCompress(
        name, data.length, Uint8List.fromList(data)));
  }
  return ZipEncoder().encode(archive)!;
}

List<int> cbzWith(List<int> page) => ZipEncoder()
    .encode(Archive()..addFile(ArchiveFile('only.jpg', page.length, page)))!;
