// Reading what a file's card shows, once, and keeping it (v2.8 Item 2).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'file_catalogue.dart';
import 'local_cbz_service.dart';

/// A small PNG of a page, for a card.
typedef Thumbnailer = Future<Uint8List> Function(Uint8List page);

const _coverWidth = 360;

Future<Uint8List> _shrink(Uint8List page) async {
  final codec = await ui.instantiateImageCodec(page,
      targetWidth: _coverWidth, allowUpscaling: false);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class FileDetailsReader {
  /// The app uses the defaults; tests pass their own.
  FileDetailsReader(
    this.localCbz,
    this.files, {
    this._coverDir,
    this._thumbnail = _shrink,
    this._background,
  });

  final LocalCbzService localCbz;
  final FileCatalogue files;
  final Directory? _coverDir;
  final Thumbnailer _thumbnail;
  final Background? _background;

  // Files whose cover couldn't be made, so they aren't re-read every time.
  final _noCover = <String>{};

  // Reads under way, so that a file asked for again is read once.
  final _reading = <(String, int?, int?), Future<FileDetails?>>{};

  /// What the file at [location] holds now, read afresh and not saved. Throws
  /// if it can't be read.
  Future<ComicFacts> inspect(String location) {
    final background = _background;
    return background == null
        ? localCbz.inspect(location)
        : localCbz.inspect(location, background: background);
  }

  /// The saved details, read afresh if [stamp] or [size] differs from what was
  /// saved, or the cover has gone. [stamp] and [size] are what is known about
  /// the file without opening it. Null if it can't be read. Never throws.
  Future<FileDetails?> read(String location, {int? stamp, int? size}) {
    final key = (location, stamp, size);
    return _reading[key] ??=
        _read(location, stamp, size).whenComplete(() {
      _reading.remove(key);
    });
  }

  Future<FileDetails?> _read(String location, int? stamp, int? size) async {
    try {
      final saved = await _saved(location);
      if (saved != null &&
          saved.stamp == stamp &&
          (size == null || saved.sizeBytes == size) &&
          _complete(saved)) {
        return saved;
      }
      final facts = await inspect(location);
      final cover = await _saveCover(facts);
      if (cover == null) _noCover.add(location);
      final details = FileDetails(
        location: location,
        sizeBytes: size ?? facts.sizeBytes,
        stamp: stamp,
        pageCount: facts.pageCount,
        fingerprint: facts.fingerprint,
        coverPath: cover,
      );
      try {
        await files.saveDetails(details);
      } catch (_) {
        // Read again next time.
      }
      return details;
    } catch (_) {
      return null;
    }
  }

  Future<FileDetails?> _saved(String location) async {
    try {
      return await files.details(location);
    } catch (_) {
      return null;
    }
  }

  bool _complete(FileDetails saved) {
    if (saved.fingerprint == null) return false;
    final cover = saved.coverPath;
    if (cover == null) return _noCover.contains(saved.location);
    return File(cover).existsSync();
  }

  // In the cache, which Android may empty: a cover that has gone is made again.
  Future<String?> _saveCover(ComicFacts facts) async {
    final page = facts.cover;
    if (page == null) return null;
    try {
      final png = await _thumbnail(page);
      final dir = _coverDir ??
          Directory(
              p.join((await getApplicationCacheDirectory()).path, 'covers'));
      await dir.create(recursive: true);
      final path = p.join(dir.path, '${facts.fingerprint}.png');
      await File(path).writeAsBytes(png);
      return path;
    } catch (_) {
      return null;
    }
  }
}
