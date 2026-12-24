// Reading what a file's card shows, once, and keeping it (v2.8 Item 2).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/comic_info.dart';
import 'archive_listing.dart';
import 'file_catalogue.dart';
import 'local_cbz_service.dart';
import 'pixel_budget.dart';
import 'read_attempts.dart';
import 'error_log.dart';

/// A small PNG of a page, for a card.
typedef Thumbnailer = Future<Uint8List> Function(Uint8List page);

const _coverWidth = 360;

/// A card's cover: [page] shrunk to 360 pixels across, as a PNG.
Future<Uint8List> coverThumbnail(Uint8List page) async {
  // Its size is read from its header, and a picture with too many pixels is
  // refused before it is decoded (v2.17 Item 2).
  final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(page),
      getTargetSize: (width, height) {
    checkPixels(width, height);
    return ui.TargetImageSize(width: math.min(_coverWidth, width));
  });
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
    this._thumbnail = coverThumbnail,
    this._background,
    ReadAttempts? attempts,
  }) : _attempts = attempts ?? ReadAttempts();

  final LocalCbzService localCbz;
  final FileCatalogue files;
  final Directory? _coverDir;
  final Thumbnailer _thumbnail;
  final Background? _background;
  final ReadAttempts _attempts;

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

  // Why the files last tried couldn't be read, kept while the app runs only. A
  // file can be mended or replaced, so a verdict is found again, not saved.
  final _unreadable = <String, UnreadableReason>{};

  /// Why the last read of [location] failed, or null if it didn't (v2.9
  /// Item 5). Anything other than a reason the reader knows, such as a file
  /// that isn't an archive or can't be opened, is [UnreadableReason.notSupported].
  UnreadableReason? unreadableReason(String location) => _unreadable[location];

  Future<FileDetails?> _read(String location, int? stamp, int? size) async {
    try {
      final saved = await _saved(location);
      if (saved != null &&
          saved.stamp == stamp &&
          (size == null || saved.sizeBytes == size) &&
          _complete(saved)) {
        _unreadable.remove(location);
        if (saved.comicInfoRead) return saved;
        // Kept before ComicInfo was read: only that is read now.
        return await _addComicInfo(saved);
      }
      // A file whose reads keep being cut short is left alone (v2.17 Item 1).
      if (!await _attempts.mayRead(location, stamp, size)) {
        ErrorLog.warn('files', 'Left a comic alone: reading it stopped the app');
        _unreadable[location] = UnreadableReason.damaged;
        return null;
      }
      await _attempts.starting(location, stamp, size);
      final ComicFacts facts;
      String? cover;
      ComicInfo? comicInfo;
      try {
        facts = await inspect(location);
        // A CBR's cover has to be unpacked, which is done here, not where the
        // list was read (v2.9 Item 5).
        var page = facts.cover;
        final item = facts.coverItem;
        if (page == null && item != null) {
          page = await localCbz.unpackCover(location, item);
        }
        cover = await _saveCover(facts.fingerprint, page);
        comicInfo = await _comicInfoOf(location, facts);
      } finally {
        await _attempts.finished(location);
      }
      _unreadable.remove(location);
      if (cover == null) _noCover.add(location);
      final details = FileDetails(
        location: location,
        sizeBytes: size ?? facts.sizeBytes,
        stamp: stamp,
        pageCount: facts.pageCount,
        fingerprint: facts.fingerprint,
        coverPath: cover,
        comicInfo: comicInfo,
      );
      try {
        await files.saveDetails(details);
      } catch (e) {
        ErrorLog.warn('files', "Couldn't keep a comic's details", e);
        // Read again next time.
      }
      return details;
    } catch (e) {
      ErrorLog.warn('files', "Couldn't read a comic on this device", e);
      _unreadable[location] =
          e is ArchiveUnreadable ? e.reason : UnreadableReason.notSupported;
      return null;
    }
  }

  // A CBR's ComicInfo has to be unpacked, as its cover does (v2.18 Item 6).
  Future<ComicInfo?> _comicInfoOf(String location, ComicFacts facts) async {
    if (facts.comicInfo case final info?) return info;
    final item = facts.comicInfoItem;
    return item == null ? null : localCbz.unpackComicInfo(location, item);
  }

  Future<FileDetails> _addComicInfo(FileDetails saved) async {
    final location = saved.location;
    ComicInfo? info;
    try {
      if (!await _attempts.mayRead(location, saved.stamp, saved.sizeBytes)) {
        return saved;
      }
      await _attempts.starting(location, saved.stamp, saved.sizeBytes);
      try {
        info = await _comicInfoOf(location, await inspect(location));
      } finally {
        await _attempts.finished(location);
      }
    } catch (e) {
      // The card stands as it was; looked at again next time.
      ErrorLog.warn('files', "Couldn't read a comic's ComicInfo", e);
      return saved;
    }
    final details = saved.withComicInfo(info);
    try {
      await files.saveDetails(details);
    } catch (e) {
      ErrorLog.warn('files', "Couldn't keep a comic's details", e);
    }
    return details;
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
  Future<String?> _saveCover(String fingerprint, Uint8List? page) async {
    if (page == null) return null;
    try {
      final png = await _thumbnail(page);
      final dir = _coverDir ??
          Directory(
              p.join((await getApplicationCacheDirectory()).path, 'covers'));
      await dir.create(recursive: true);
      final path = p.join(dir.path, '$fingerprint.png');
      await File(path).writeAsBytes(png);
      return path;
    } catch (_) {
      return null;
    }
  }
}
