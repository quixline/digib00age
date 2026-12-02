// A stand-in for the Android unpacker that takes each page from the same
// comic's zip twin (the RAR samples hold the same pages as the zip samples).
// It finds a page by its place in the RAR, as the real one does, so a wrong
// place shows up as a wrong page (v2.9 Items 4 and 5).
import 'dart:typed_data';

import 'package:digib00age/services/rar_reader.dart';
import 'package:digib00age/services/rar_unpacker.dart';
import 'package:digib00age/services/zip_reader.dart';

import 'fake_unpacker.dart';

const fixtures = 'test/fixtures/fingerprint';

// A RAR4 name holds 16-bit characters only: RAR for Linux stores U+1F600 as
// U+F600. The zip twin has the real one.
String twinName(String name) => name.replaceAll('\uF600', '\u{1F600}');

/// The zip sample that holds the same pages as the RAR sample [name].
String twinOf(String name) {
  if (name.startsWith('solid_')) return '$fixtures/plain.cbz';
  return '$fixtures/${name.replaceAll(RegExp(r'_rar[45]\.cbr$'), '.cbz')}';
}

class TwinUnpacker extends FakeUnpacker {
  TwinUnpacker(this.rarPath, this.zipPath) {
    final listing = readRarListing(FileZipSource(rarPath));
    _names = [
      for (final e in listing.entries)
        if (!e.isDirectory) e.name,
    ];
    final zip = FileZipSource(zipPath);
    _pages = {
      for (final e in readZipEntries(zip)) e.name: readZipEntry(zip, e),
    };
  }

  final String rarPath;
  final String zipPath;
  late final List<String> _names;
  late final Map<String, Uint8List> _pages;
  var passes = 0;

  @override
  void start(UnpackJob job) {
    jobs.add(job);
    passes++;
    for (final item in job.items) {
      final bytes = _pages[twinName(_names[item.ordinal])];
      finish(job, item.index,
          bytes: bytes, error: bytes == null ? UnpackError.mismatch : null);
    }
    end(job);
  }
}
