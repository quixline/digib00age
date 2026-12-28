// A comic's own ComicInfo.xml, read on the device (v2.18 Item 6): what it says,
// and what is refused.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:archive/archive.dart' as zip show getCrc32;
import 'package:digib00age/models/comic_info.dart';
import 'package:digib00age/services/device_library.dart';
import 'package:digib00age/services/file_catalogue.dart';
import 'package:digib00age/services/file_details.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:digib00age/services/read_attempts.dart';
import 'package:flutter/widgets.dart' show Directionality, Text, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_unpacker.dart';
import 'support/fakes.dart';
import 'support/rar_builder.dart';

const _sample = '''<?xml version="1.0" encoding="utf-8"?>
<ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <Title>The Cursed Earth</Title>
  <Series>Judge Dredd</Series>
  <Number>1</Number>
  <Volume>2016</Volume>
  <Summary>Dredd &amp; co. cross the &lt;Cursed Earth&gt; &#8212; &#x263A;</Summary>
  <Year>2016</Year>
  <Writer>Pat Mills, John Wagner</Writer>
  <Penciller>Mike McMahon</Penciller>
  <Publisher>Rebellion</Publisher>
  <Genre>Science Fiction, Action,</Genre>
  <Format>Limited Series</Format>
  <PageCount>32</PageCount>
  <LanguageISO>en</LanguageISO>
  <AgeRating>Teen</AgeRating>
  <Pages><Page Image="0" Type="FrontCover" /></Pages>
</ComicInfo>''';

Uint8List _bytes(String xml) => Uint8List.fromList(utf8.encode(xml));

List<int> _cbz({String? info, String name = 'ComicInfo.xml'}) {
  final archive = Archive();
  for (var i = 1; i <= 3; i++) {
    final data = utf8.encode('page $i');
    archive.addFile(ArchiveFile('p$i.jpg', data.length, data));
  }
  if (info != null) {
    final data = utf8.encode(info);
    archive.addFile(ArchiveFile(name, data.length, data));
  }
  return ZipEncoder().encode(archive)!;
}

Future<R> _inline<R>(R Function() work) async => work();

void main() {
  group('what it says', () {
    test('the plain fields are read, references and all', () {
      final info = parseComicInfo(_bytes(_sample))!;
      expect(info.series, 'Judge Dredd');
      expect(info.title, 'The Cursed Earth');
      expect(info.number, '1');
      expect(info.volume, 2016);
      expect(info.year, 2016);
      expect(info.publisher, 'Rebellion');
      expect(info.format, 'Limited Series');
      expect(info.genres, ['Science Fiction', 'Action']);
      expect(info.writer, 'Pat Mills, John Wagner');
      expect(info.artist, 'Mike McMahon');
      expect(info.summary, 'Dredd & co. cross the <Cursed Earth> — ☺');
      expect(info.ageRating, 'Teen');
      expect(info.language, 'en');
      expect(info.pageCount, 32);
      expect(info.displayTitle, 'Judge Dredd: The Cursed Earth #1');
    });

    test('CDATA is kept as written; an Unknown age rating is none', () {
      final info = parseComicInfo(_bytes(
          '<ComicInfo><Series>X</Series><Summary><![CDATA[a <b>bold</b> & more]]></Summary>'
          '<AgeRating>Unknown</AgeRating></ComicInfo>'))!;
      expect(info.summary, 'a <b>bold</b> & more');
      expect(info.ageRating, isNull);
      expect(info.displayTitle, 'X');
    });

    test('kept and read back the same', () {
      final info = parseComicInfo(_bytes(_sample))!;
      final again = ComicInfo.fromJson(
          jsonDecode(jsonEncode(info.toJson())) as Map<String, Object?>);
      expect(again.toJson(), info.toJson());
    });
  });

  group('what is refused', () {
    for (final (what, xml) in [
      ('a DTD', '<!DOCTYPE ComicInfo [<!ENTITY x "boom">]><ComicInfo><Series>&x;</Series></ComicInfo>'),
      ('an entity alone', '<!ENTITY x SYSTEM "file:///etc/passwd"><ComicInfo><Series>A</Series></ComicInfo>'),
      ('another kind of file', '<html><Series>A</Series></html>'),
      ('nothing worth showing', '<ComicInfo><Pages /></ComicInfo>'),
      ('not text at all', '\u0000\u0001\u0002'),
    ]) {
      test(what, () => expect(parseComicInfo(_bytes(xml)), isNull));
    }

    test('one too big to be real', () {
      final big = '<ComicInfo><Series>A</Series><Summary>${'x' * maxComicInfoBytes}</Summary></ComicInfo>';
      expect(parseComicInfo(_bytes(big)), isNull);
    });

    test('an entity it does not know is left as typed', () {
      expect(parseComicInfo(_bytes('<ComicInfo><Series>A &nbsp; B</Series></ComicInfo>'))!.series,
          'A &nbsp; B');
    });

    test('a very long field is cut', () {
      final info = parseComicInfo(_bytes('<ComicInfo><Summary>${'y' * 50000}</Summary></ComicInfo>'))!;
      expect(info.summary!.length, 20000);
    });
  });

  // Each of these made the app scan the rest of the file again from every "<"
  // (security review, 28 December 2026).
  group('read in one pass, a file full of', () {
    for (final (what, piece) in [
      ('open tags', '<a>'),
      ('open tags of different names', '#'),
      ('tags that never end', '<a '),
      ('bare <', '<'),
      ('comments', '<!--'),
      ('CDATA', '<![CDATA['),
      ('roots', '<ComicInfo>'),
      ('roots that never end', '<ComicInfo '),
      ('end tags that never end', '</Series '),
    ]) {
      test(what, () {
        final count = 256 * 1024 ~/ (piece.length < 5 ? 5 : piece.length);
        final fill = piece == '#'
            ? [for (var i = 0; i < count; i++) '<a$i>'].join()
            : piece * count;
        for (final shape in [
          '<Series>A</Series>$fill',
          '<Series>A</Series><Summary>$fill</Summary>',
          '<Series>A</Series><Summary>$fill',
        ]) {
          final watch = Stopwatch()..start();
          parseComicInfo(_bytes('<ComicInfo>$shape</ComicInfo>'));
          parseComicInfo(_bytes('<ComicInfo>$shape'));
          expect(watch.elapsedMilliseconds, lessThan(1000));
        }
      });
    }
  });

  test('an empty tag takes nothing from the ones after it, and a tag inside '
      'another is not a field', () {
    final info = parseComicInfo(_bytes(
        '<ComicInfo><Title /><Notes>see <Series>Z</Series></Notes>'
        '<Series>X</Series><Title>Y</Title><Web></ComicInfo>'))!;
    expect(info.series, 'X');
    expect(info.title, 'Y');
  });

  test('a field with stray marks in it is read as before', () {
    final info = parseComicInfo(_bytes(
        '<ComicInfo><Series lang="en">A <b>big</b> one</Series >'
        '<Summary>1 < 2, <br> and <![CDATA[open</Summary></ComicInfo>'))!;
    expect(info.series, 'A big one');
    expect(info.summary, '1  and <![CDATA[open');
  });

  testWidgets('only the Summary may be long, a cut never splits a character, '
      'and there are 50 genres at most', (tester) async {
    final emoji = 'x${'\u{1F600}' * 20000}';
    final genres = [for (var i = 0; i < 400; i++) '${i % 10}'].join(',');
    final info = parseComicInfo(_bytes(
        '<ComicInfo><Series>$emoji</Series><Summary>$emoji</Summary>'
        '<Genre>$genres</Genre></ComicInfo>'))!;
    // Half a character can't be drawn: the page would be an error instead.
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Text(info.series!, maxLines: 1)));
    expect(tester.takeException(), isNull);
    expect(info.series!.length, 999);
    expect(info.summary!.length, 19999);
    expect(info.genres, hasLength(50));
  });

  group('read from the file with its card', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('digib00age_comicinfo_');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    String onDisk(List<int> bytes, String name) {
      final path = p.join(dir.path, name);
      File(path).writeAsBytesSync(bytes);
      return path;
    }

    FileDetailsReader readerFor(LocalCbzService cbz, FileCatalogue files) =>
        FileDetailsReader(cbz, files,
            coverDir: Directory(p.join(dir.path, 'covers')),
            thumbnail: (page) async => page,
            background: _inline,
            attempts: ReadAttempts(File(p.join(dir.path, 'attempts.json'))));

    test("a CBZ's, wherever in it, and the pages are as before", () async {
      final path = onDisk(_cbz(info: _sample, name: 'extras/comicinfo.XML'), 'a.cbz');
      final files = MemoryFileCatalogue();
      final details = (await readerFor(LocalCbzService(), files).read(path))!;
      expect(details.pageCount, 3);
      expect(details.comicInfo!.series, 'Judge Dredd');
      expect(details.comicInfoRead, isTrue);
      // The fingerprint is of the pages only.
      expect(details.fingerprint, LocalCbzService().fingerprint(onDisk(_cbz(), 'b.cbz')));
    });

    test('a CBZ without one reads as it did', () async {
      final path = onDisk(_cbz(), 'a.cbz');
      final details = (await readerFor(LocalCbzService(), MemoryFileCatalogue()).read(path))!;
      expect(details.comicInfo, isNull);
      expect(details.comicInfoRead, isTrue);
    });

    test("a CBR's is unpacked on its own, and checked", () async {
      final page = utf8.encode('page 0');
      final xml = utf8.encode(_sample);
      final rar = rar5Archive([
        rar5Main(),
        rar5File('001.jpg', size: page.length, crc: zip.getCrc32(page), data: page),
        rar5File('ComicInfo.xml', size: xml.length, crc: zip.getCrc32(xml), data: xml),
        rar5End(),
      ]);
      final path = onDisk(rar, 'a.cbr');
      final unpacker = FakeUnpacker()
        ..autoRun = true
        ..content = (_) => xml;
      final cbz = LocalCbzService(
          unpacker: unpacker, pagesFolder: Directory(p.join(dir.path, 'rar_pages')));
      final facts = await cbz.inspect(path, background: _inline);
      expect(facts.comicInfo, isNull);
      expect(facts.comicInfoItem!.ordinal, 1);
      expect((await cbz.unpackComicInfo(path, facts.comicInfoItem!))!.series, 'Judge Dredd');

      // Something else in its place is not taken.
      unpacker.content = (_) => utf8.encode(_sample.replaceAll('Dredd', 'Fakes'));
      expect(await cbz.unpackComicInfo(path, facts.comicInfoItem!), isNull);
    });

    test('details kept before v2.18 are looked at once for it, and kept',
        () async {
      sqfliteFfiInit();
      final dbPath = p.join(dir.path, 'device.db');
      final path = onDisk(_cbz(info: _sample), 'a.cbz');
      final cbz = LocalCbzService();
      // A version 4 database, as v2.17 left it, with this file's details.
      final old = await databaseFactoryFfi.openDatabase(dbPath,
          options: OpenDatabaseOptions(version: 4, onCreate: (db, _) async {
        await db.execute('CREATE TABLE comics (fingerprint TEXT PRIMARY KEY, name TEXT NOT NULL, '
            'location TEXT NOT NULL, page_count INTEGER NOT NULL, current_page INTEGER NOT NULL, '
            'status TEXT NOT NULL, last_read_at TEXT)');
        await db.execute('CREATE TABLE opened_files (location TEXT PRIMARY KEY, name TEXT NOT NULL, '
            'provider TEXT, added_at INTEGER NOT NULL)');
        await db.execute('CREATE TABLE file_details (location TEXT PRIMARY KEY, size INTEGER, '
            'stamp INTEGER, page_count INTEGER, fingerprint TEXT, cover_path TEXT)');
        await db.execute('CREATE TABLE folders (tree TEXT PRIMARY KEY, name TEXT NOT NULL, added_at INTEGER NOT NULL)');
        await db.execute('CREATE TABLE folder_files (location TEXT PRIMARY KEY, tree TEXT NOT NULL, '
            'name TEXT NOT NULL, path TEXT NOT NULL, size INTEGER NOT NULL, modified INTEGER NOT NULL)');
        await db.execute('CREATE TABLE file_matches (fingerprint TEXT PRIMARY KEY, issue_id INTEGER)');
        await db.execute('CREATE TABLE server_issues (issue_id INTEGER PRIMARY KEY, details TEXT NOT NULL)');
      }));
      final cover = File(p.join(dir.path, 'cover.png'))..writeAsBytesSync([1]);
      await old.insert('file_details', {
        'location': path,
        'size': File(path).lengthSync(),
        'stamp': 5,
        'page_count': 3,
        'fingerprint': cbz.fingerprint(path),
        'cover_path': cover.path,
      });
      await old.close();

      final library = SqliteDeviceLibrary(factory: databaseFactoryFfi, path: dbPath);
      addTearDown(library.close);
      final before = (await library.details(path))!;
      expect(before.comicInfoRead, isFalse);

      final details = (await readerFor(cbz, library).read(path, stamp: 5))!;
      expect(details.comicInfo!.title, 'The Cursed Earth');
      // The cover made before is kept.
      expect(details.coverPath, cover.path);
      final kept = (await library.details(path))!;
      expect(kept.comicInfoRead, isTrue);
      expect(kept.comicInfo!.publisher, 'Rebellion');
      // The issue pages table came with the upgrade.
      await library.keepIssuePage(4, {'id': 4});
      expect((await library.keptIssuePage(4))!.json, {'id': 4});
    });
  });
}
