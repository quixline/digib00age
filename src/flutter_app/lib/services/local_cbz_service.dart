import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/comic_info.dart';
import 'archive_listing.dart';
import 'fd_source.dart';
import 'rar_pages.dart';
import 'rar_reader.dart';
import 'rar_unpacker.dart';
import 'zip_reader.dart';
import 'error_log.dart';

const _imageExts = {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp'};

/// Whether an archive entry is junk left by a Mac or a hidden file, not a page.
/// The same rule as the server's (backend/archive_formats.py, BUG-028).
bool isJunkEntry(String name) =>
    p.url.basename(name).startsWith('.') ||
    name.startsWith('__MACOSX/') ||
    name.contains('/__MACOSX/');

const _localFilePickerChannel = MethodChannel('digib00age/local_file_picker');

/// Runs [work] away from the screen's thread.
typedef Background = Future<R> Function<R>(R Function() work);

Future<R> _isolate<R>(R Function() work) => Isolate.run(work);

/// What a file's card shows, read from the file itself.
class ComicFacts {
  const ComicFacts({
    required this.sizeBytes,
    required this.pageCount,
    required this.fingerprint,
    this.cover,
    this.coverItem,
    this.comicInfo,
    this.comicInfoItem,
  });

  final int sizeBytes;
  final int pageCount;
  /// See LocalCbzService.fingerprint.
  final String fingerprint;
  /// The first page, if there is one that can be read.
  final Uint8List? cover;
  /// For a CBR, which page is the cover. It can't be unpacked where the facts
  /// are read (a background thread has no way to the unpacker), so it is named
  /// here and unpacked afterwards with [LocalCbzService.unpackCover]. None for a
  /// solid RAR5, whose first page can take most of the file to reach (v2.9
  /// Item 5).
  final UnpackItem? coverItem;

  /// What the comic's ComicInfo.xml says, read from a CBZ (v2.18 Item 6).
  final ComicInfo? comicInfo;

  /// A CBR's ComicInfo.xml, unpacked afterwards as its cover is. None for a
  /// solid RAR5, or one too big to be a real ComicInfo.
  final UnpackItem? comicInfoItem;
}

// An archive's pages, without junk, by name.
Map<String, ZipEntry> _pageEntries(ZipSource source) =>
    _pagesAmong(readZipEntries(source));

Map<String, ZipEntry> _pagesAmong(List<ZipEntry> entries) => {
      for (final e in entries)
        if (e.isFile &&
            !isJunkEntry(e.name) &&
            _imageExts.contains(p.extension(e.name).toLowerCase()))
          e.name: e,
    };

bool _isPage(String name) =>
    !isJunkEntry(name) &&
    _imageExts.contains(p.extension(name).toLowerCase());

// A RAR's pages, by name. A RAR whose list can't be trusted, or that can't be
// unpacked a page at a time, says why instead. The reasons come in this order
// (v2.9 Item 2; `SPEC.md` §19). Solid RAR5 is readable.
Map<String, PageEntry> _rarPages(ZipSource source) =>
    _rarSelection(source).pages;

// The same, with the list the pages came from.
({RarListing listing, Map<String, RarEntry> pages}) _rarSelection(
    ZipSource source) {
  final listing = readRarListing(source);
  final files = listing.entries.where((e) => !e.isDirectory);
  if (listing.headersEncrypted || files.any((e) => e.encrypted)) {
    throw ArchiveUnreadable(UnreadableReason.passwordProtected);
  }
  if (listing.volume || files.any((e) => e.continued)) {
    throw ArchiveUnreadable(UnreadableReason.multiPart);
  }
  if (listing.kind == ArchiveKind.rar4 && listing.solid) {
    throw ArchiveUnreadable(UnreadableReason.solidRar4);
  }
  // A repeated name keeps the last, as for a zip.
  final pages = {
    for (final e in files)
      if (!e.isLink && _isPage(e.name)) e.name: e,
  };
  if (pages.values.any((e) => !e.hasChecksum)) {
    throw ArchiveUnreadable(UnreadableReason.noChecksums);
  }
  return (listing: listing, pages: pages);
}

bool _isRar(ZipSource source) {
  final kind = sniffArchive(source);
  return kind == ArchiveKind.rar4 || kind == ArchiveKind.rar5;
}

// The pages of the archive, whichever kind it is, by name.
Map<String, PageEntry> _pagesOf(ZipSource source) =>
    _isRar(source) ? _rarPages(source) : _pageEntries(source);

// A hash of each page's checksum and unpacked size, in page order. Stored with
// saved places, so it must not change.
String _fingerprintOf(Map<String, PageEntry> entries) {
  final names = entries.keys.toList()..sort();
  final data = ByteData(names.length * 12);
  for (var i = 0; i < names.length; i++) {
    final entry = entries[names[i]]!;
    data.setUint32(i * 12, entry.crc32, Endian.little);
    data.setUint64(i * 12 + 4, entry.size, Endian.little);
  }
  return sha256.convert(data.buffer.asUint8List()).toString();
}

ComicFacts _factsFrom(ZipSource source, int sizeBytes) {
  if (_isRar(source)) {
    // A cover has to be unpacked, so it is only named here (v2.9 Item 5).
    final (:listing, :pages) = _rarSelection(source);
    final names = pages.keys.toList()..sort();
    final first = names.isEmpty || listing.solid ? null : pages[names.first]!;
    final info = listing.solid
        ? null
        : pickComicInfo(
            listing.entries.where((e) =>
                !e.isDirectory && !e.isLink && e.hasChecksum && e.size > 0),
            (RarEntry e) => e.name);
    // A first page too big to unpack gives no cover (v2.17 Item 3).
    return ComicFacts(
      comicInfoItem: info == null || info.size > maxComicInfoBytes
          ? null
          : UnpackItem(
              ordinal: listing.ordinals[info]!,
              index: 0,
              crc32: info.crc32,
              size: info.size,
            ),
      sizeBytes: sizeBytes,
      pageCount: pages.length,
      fingerprint: _fingerprintOf(pages),
      coverItem: first == null || first.size > maxPageBytes
          ? null
          : UnpackItem(
              ordinal: listing.ordinals[first]!,
              index: 0,
              crc32: first.crc32,
              size: first.size,
            ),
    );
  }
  final all = readZipEntries(source);
  final entries = _pagesAmong(all);
  final names = entries.keys.toList()..sort();
  ComicInfo? comicInfo;
  final info = pickComicInfo(all.where((e) => e.isFile), (ZipEntry e) => e.name);
  if (info != null && info.size <= maxComicInfoBytes) {
    try {
      // Checked against its checksum, as a page is.
      comicInfo = parseComicInfo(readZipEntry(source, info));
    } catch (_) {
      // The comic reads without it.
    }
  }
  Uint8List? cover;
  if (names.isNotEmpty) {
    try {
      cover = readZipEntry(source, entries[names.first]!);
    } catch (_) {
      // The rest can still be told.
    }
  }
  return ComicFacts(
    sizeBytes: sizeBytes,
    pageCount: names.length,
    fingerprint: _fingerprintOf(entries),
    cover: cover,
    comicInfo: comicInfo,
  );
}

// Made here, outside the service, so that the work sent to another thread holds
// nothing but what it needs. A descriptor is left open: whoever opened it
// closes it.
ComicFacts Function() _pathFacts(String path) =>
    () => _factsFrom(FileZipSource(path), File(path).lengthSync());

ComicFacts Function() _descriptorFacts(int fd, Descriptors io) =>
    () => _factsFrom(FdSource(fd, io), io.length(fd));

// A page of a CBZ, read on another thread (v2.17 Item 1). The same rule as
// above: nothing goes with it but what it needs.
Uint8List Function() _pathPage(String path, ZipEntry entry) =>
    () => readZipEntry(FileZipSource(path), entry);

Uint8List Function() _descriptorPage(int fd, Descriptors io, ZipEntry entry) =>
    () => readZipEntry(FdSource(fd, io), entry);

/// Whether a comic's location is a link Android hands over, which has to be
/// opened before it is read, rather than a path.
bool isContentLink(String location) => location.startsWith('content://');

/// A comic chosen from the device's own storage.
class DeviceFile {
  const DeviceFile({
    required this.location,
    required this.name,
    required this.lasting,
    this.oldPath,
    this.provider,
  });

  /// A content link, or the path of the app's own copy.
  final String location;
  /// The file's own name, which a link doesn't show.
  final String name;
  /// Whether it can be opened again later, and so listed.
  final bool lasting;
  /// Where this file's cache copy was kept, when every file was copied.
  final String? oldPath;
  /// The name of the app providing the link, if Android says.
  final String? provider;
}

// A descriptor and how many readers are using it.
class _Held {
  _Held(this.pending);
  final Future<FdSource> pending;
  FdSource? source;
  var count = 0;
  // Pages being read from it on another thread, which it stays open for.
  final reads = <Future<void>>{};
}

class LocalCbzService {
  /// The app uses the defaults; tests pass their own descriptors.
  LocalCbzService({
    this._descriptors = const LibcDescriptors(),
    bool? onAndroid,
    this._unpacker,
    this._pagesFolder,
    this._pageReader = _isolate,
  }) : _android = onAndroid ?? Platform.isAndroid;

  final Descriptors _descriptors;
  // Where a CBZ page too big to read at once is read.
  final Background _pageReader;
  final bool _android;
  final _held = <String, _Held>{};

  // What unpacks a CBR's pages: made when the first is wanted, so that a CBZ
  // never needs it. Where the pages are put is a folder under the app's cache.
  RarUnpacker? _unpacker;
  final Directory? _pagesFolder;

  /// Whether this platform has a picker for device files.
  bool get canPickFiles => _android;

  // Pick a CBZ from device storage. Returns null if cancelled or unsupported
  // on this platform.
  //
  // Android uses a native MethodChannel (MainActivity.kt) instead of
  // file_selector — see BUG-020 (docs/BUGS.md / archive/bugs-fixed-archive.md)
  // for why: file_selector loads the whole picked file into memory before
  // returning it, which crashes on comic archives over ~250MB, and its
  // MIME-type filtering silently hides valid .cbz files whose OS-assigned
  // MIME type doesn't match. The native side accepts any file type, leaving
  // validation to this class's own archive read below, and hands back a link
  // that is read in place (v2.7 Item 5). That channel has no Windows-side
  // implementation — desktop is expected to be on the same LAN as the server
  // (server mode), so local file picking is out of scope there rather than
  // ported; callers hide the affordance on Windows
  // instead of calling this.
  Future<DeviceFile?> pickFile() async {
    if (!_android) return null;
    final picked = await _localFilePickerChannel
        .invokeMapMethod<String, Object?>('pickCbz');
    return picked == null ? null : _deviceFile(picked);
  }

  // A file that can't be read where it is gets copied into the app's own
  // storage, where it stays until it is taken off the list.
  Future<DeviceFile> _deviceFile(Map<String, Object?> picked) async {
    final link = picked['uri'] as String;
    final lasting = picked['lasting'] as bool;
    DeviceFile at(String location, {required bool lasting}) => DeviceFile(
          location: location,
          name: picked['name'] as String,
          lasting: lasting,
          oldPath: picked['oldPath'] as String?,
          // A cache copy is the app's own, whoever provided the original.
          provider: isContentLink(location)
              ? picked['provider'] as String?
              : null,
        );

    if (await _readableInPlace(link)) return at(link, lasting: lasting);
    String? copy;
    try {
      copy = await _localFilePickerChannel.invokeMethod<String>(
          'copyToApp', link);
    } on PlatformException {
      // Nothing can be done with it: the reader says it can't be opened.
    }
    if (lasting) await release(link);
    return copy == null ? at(link, lasting: false) : at(copy, lasting: true);
  }

  Future<bool> _readableInPlace(String link) async {
    try {
      (await _openLink(link)).close();
      return true;
    } on PlatformException {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  Future<FdSource> _openLink(String link) async {
    final fd = await _localFilePickerChannel.invokeMethod<int>(
        'openForReading', link);
    final source = FdSource(fd!, _descriptors);
    if (source.isSeekable) return source;
    source.close();
    throw FileSystemException("The file can't be read where it is", link);
  }

  /// Gets a comic ready to be read. A path needs nothing. Each opening that
  /// succeeds is matched by a call to [close].
  Future<void> open(String location) async {
    if (!isContentLink(location)) return;
    final held = _held[location] ??= _Held(_openLink(location));
    held.count++;
    try {
      held.source = await held.pending;
    } catch (e) {
      ErrorLog.warn('archive', "Couldn't open a comic file", e);
      if (identical(_held[location], held)) _held.remove(location);
      rethrow;
    }
  }

  /// Lets go of a comic. It stays open while another reader has it.
  void close(String location) {
    final held = _held[location];
    if (held == null || --held.count > 0) return;
    _held.remove(location);
    if (_cachedPath == location) clear();
    // It may still be on its way, or have pages being read from it: once
    // closed, its number can be given to another file.
    held.pending.then((source) async {
      await Future.wait(held.reads.toList());
      source.close();
    }, onError: (Object _) {});
  }

  /// Lets go of a file that is no longer needed: gives up lasting access to a
  /// link, or deletes the app's own copy. Android leaves any other path alone.
  /// Never throws.
  Future<void> release(String location) async {
    try {
      await _localFilePickerChannel.invokeMethod<void>(
          isContentLink(location) ? 'releaseAccess' : 'deleteCopy', location);
    } catch (_) {
      // Kept access, or a copy left behind, does no harm.
    }
  }

  // The comic behind a content://|file:// URI, from a .cbz opened externally
  // via "Open With" (see BUG-017). Android-only, same reasoning as pickFile()
  // above.
  Future<DeviceFile?> resolveSharedUri(String uriString) async {
    // Only content: links. A file: link is a path any app could send, such as
    // one in this app's own storage (v2.17 Item 9).
    if (!_android || Uri.parse(uriString).scheme != 'content') return null;
    final shared = await _localFilePickerChannel
        .invokeMapMethod<String, Object?>('resolveSharedUri', uriString);
    return shared == null ? null : _deviceFile(shared);
  }

  ZipSource _source(String location) {
    if (!isContentLink(location)) return FileZipSource(location);
    final source = _held[location]?.source;
    if (source == null) {
      throw FileSystemException("The file isn't open", location);
    }
    return source;
  }

  // The archive is read from storage as it's needed, never loaded whole: a large
  // one doesn't fit in memory (BUG-066). Its list of pages is read once and kept,
  // along with the most recently read pages.
  static const _pageCacheBytes = 64 * 1024 * 1024;

  String? _cachedPath;
  Map<String, ZipEntry> _entries = const {};
  List<String> _names = const [];
  // Oldest first.
  final _pages = <int, Uint8List>{};
  int _heldBytes = 0;

  /// Reads a comic's facts without opening it for reading: it has its own
  /// descriptor, and the open comic and its held pages are left alone. Throws
  /// if the file can't be read.
  Future<ComicFacts> inspect(String location,
      {Background background = _isolate}) async {
    if (!isContentLink(location)) return background(_pathFacts(location));
    final source = await _openLink(location);
    try {
      return await background(
          _descriptorFacts(source.descriptor, _descriptors));
    } finally {
      source.close();
    }
  }

  var _covers = 0;

  // Long enough for a page of an ordinary RAR, which is quick even at 1 GB.
  static const _coverTimeout = Duration(seconds: 30);

  /// The bytes of a CBR's cover page, named by [ComicFacts.coverItem], or null
  /// if it can't be had. The page is unpacked on its own, into a scratch folder
  /// that is deleted again, without touching a comic being read (v2.9 Item 5).
  /// Never throws.
  Future<Uint8List?> unpackCover(String location, UnpackItem item) =>
      unpackOne(location, item);

  /// What a CBR's ComicInfo.xml says, named by [ComicFacts.comicInfoItem]
  /// (v2.18 Item 6). Null if it can't be had. Never throws.
  Future<ComicInfo?> unpackComicInfo(String location, UnpackItem item) async {
    final bytes = await unpackOne(location, item);
    return bytes == null ? null : parseComicInfo(bytes);
  }

  /// One file of a CBR, unpacked on its own as [unpackCover] says.
  Future<Uint8List?> unpackOne(String location, UnpackItem item) async {
    RarPages? rar;
    try {
      final root = await _pagesRoot();
      rar = RarPages(
        unpacker: _unpacker ??= PlatformRarUnpacker(),
        source: location,
        folder: Directory(p.join(root.path, 'cover-${++_covers}')),
        pages: [item],
        solid: false,
        readAhead: 0,
      );
      return await rar.page(0).timeout(_coverTimeout);
    } catch (_) {
      return null;
    } finally {
      rar?.close();
    }
  }

  void _loadList(String filePath) {
    if (_cachedPath == filePath) return;
    clear();
    final source = _source(filePath);
    if (_isRar(source)) {
      final (:listing, :pages) = _rarSelection(source);
      _names = pages.keys.toList()..sort();
      _rarItems = [
        for (var i = 0; i < _names.length; i++)
          UnpackItem(
            ordinal: listing.ordinals[pages[_names[i]]]!,
            index: i,
            crc32: pages[_names[i]]!.crc32,
            size: pages[_names[i]]!.size,
          ),
      ];
      _rarSolid = listing.solid;
      // A solid one's pages are all unpacked at once, so all of them that can
      // be must fit the budget (v2.17 Item 3).
      if (_rarSolid &&
          _rarItems!.where(fitsAPage).fold(0, (t, i) => t + i.size) >
              solidBudgetBytes) {
        final refused = ArchiveUnreadable(UnreadableReason.tooLarge);
        clear();
        throw refused;
      }
    } else {
      _entries = _pageEntries(source);
      _names = _entries.keys.toList()..sort();
    }
    _cachedPath = filePath;
  }

  // The open comic is a RAR, whose pages are unpacked into files.
  List<UnpackItem>? _rarItems;
  var _rarSolid = false;
  RarPages? _rar;
  Future<RarPages>? _rarMaking;
  var _comics = 0;
  final _problems = StreamController<UnpackError>.broadcast();

  /// Something went wrong that the person reading should be told about: the
  /// tablet is full.
  Stream<UnpackError> get problems => _problems.stream;

  /// Whether the pages of the open comic at [filePath] come from
  /// [readPageAsync] because they must be unpacked first, as a CBR's do. A
  /// CBZ's are read at once with [readPage]. Known once [listPages] has read the
  /// comic's list.
  bool pagesAreAsync(String filePath) =>
      _cachedPath == filePath && _rarItems != null;

  /// A CBZ page bigger than this is read on another thread, so that the screen
  /// never waits for it (v2.17 Item 1). A smaller one takes no longer to read
  /// than to hand over.
  static const inlinePageBytes = 1024 * 1024;

  Future<RarPages> _rarFor(String filePath) =>
      _rarMaking ??= _makeRar(filePath);

  Future<RarPages> _makeRar(String filePath) async {
    final root = await _pagesRoot();
    // The comic may have been closed while the folder was being found.
    if (_cachedPath != filePath) throw PageUnavailable(UnpackError.cancelled);
    final rar = RarPages(
      unpacker: _unpacker ??= PlatformRarUnpacker(),
      source: filePath,
      folder: Directory(p.join(root.path, '${++_comics}')),
      pages: _rarItems!,
      solid: _rarSolid,
      onProblem: _problems.add,
    );
    return _rar = rar;
  }

  static Future<Directory> _defaultPagesRoot() async => Directory(
      p.join((await getApplicationCacheDirectory()).path, 'rar_pages'));

  Future<Directory> _pagesRoot() async =>
      _pagesFolder ?? await _defaultPagesRoot();

  /// Deletes the pages an earlier run of the app left behind.
  Future<void> cleanUp() async => RarPages.deleteAll(await _pagesRoot());

  /// [cleanUp] for the app's own folder, called as it starts. Never throws: the
  /// system empties its cache in time anyway.
  static Future<void> deleteLeftovers() async {
    try {
      RarPages.deleteAll(await _defaultPagesRoot());
    } catch (_) {}
  }

  // Returns sorted list of image file names inside the CBZ
  List<String> listPages(String filePath) {
    _loadList(filePath);
    return _names;
  }

  // The number of pages in a file that isn't being opened for reading. Nothing
  // about it is kept, so a file replaced later is read afresh.
  int countPages(String filePath) => _pagesOf(_source(filePath)).length;

  /// What identifies a comic on this device, whatever it is called or wherever
  /// it is: a hash of each page's checksum and unpacked size, in page order.
  /// Taken from the file list, so nothing is unpacked. Stored with the saved
  /// place, so it must not change.
  String fingerprint(String filePath) =>
      _fingerprintOf(_pagesOf(_source(filePath)));

  // Extract a single page image by index; returns raw bytes. A page still held
  // comes back as the same object, which lets the viewer reuse the picture it
  // has already decoded.
  Uint8List readPage(String filePath, int index) {
    _loadList(filePath);
    if (index < 0 || index >= _names.length) {
      throw RangeError.index(index, _names, 'page');
    }
    if (_rarItems != null) {
      throw StateError("A CBR's pages are unpacked first: use readPageAsync");
    }
    final held = _pages.remove(index);
    if (held != null) return _pages[index] = held;
    return _keep(index, readZipEntry(_source(filePath), _entries[_names[index]]!));
  }

  // Holds [page] as the most recently read, letting go of the oldest.
  Uint8List _keep(int index, Uint8List page) {
    final old = _pages.remove(index);
    if (old != null) _heldBytes -= old.length;
    _pages[index] = page;
    _heldBytes += page.length;
    while (_heldBytes > _pageCacheBytes && _pages.length > 1) {
      _heldBytes -= _pages.remove(_pages.keys.first)!.length;
    }
    return page;
  }

  // A CBZ page, read on another thread if it is big.
  Future<Uint8List> _readZipPage(String filePath, int index) async {
    RangeError.checkValidIndex(index, _names, 'page');
    final held = _pages[index];
    final entry = _entries[_names[index]]!;
    if (held != null || entry.size <= inlinePageBytes) {
      return readPage(filePath, index);
    }
    final Future<Uint8List> reading;
    if (isContentLink(filePath)) {
      final open = _held[filePath];
      final source = open?.source;
      if (source == null) {
        throw FileSystemException("The file isn't open", filePath);
      }
      reading = _pageReader(
          _descriptorPage(source.descriptor, _descriptors, entry));
      final done = reading.then<void>((_) {}, onError: (Object _) {});
      open!.reads.add(done);
      done.whenComplete(() => open.reads.remove(done));
    } else {
      reading = _pageReader(_pathPage(filePath, entry));
    }
    final page = await reading;
    // The comic may have been closed, or another opened, while it was read.
    return _cachedPath == filePath ? _keep(index, page) : page;
  }

  /// A page's bytes, whatever the kind of comic, as the reader shows them. A
  /// CBR's page is waited for while it is unpacked (with the next few, in one
  /// go); one that can't be unpacked throws [PageUnavailable]. A big CBZ page is
  /// read on another thread.
  Future<Uint8List> readPageAsync(String filePath, int index) async {
    _loadList(filePath);
    if (_rarItems == null) return _readZipPage(filePath, index);
    RangeError.checkValidIndex(index, _names, 'page');
    final rar = await _rarFor(filePath);
    return rar.page(index);
  }

  // Extract cover thumbnail bytes (first page)
  Uint8List? readCover(String filePath) {
    try {
      return readPage(filePath, 0);
    } catch (_) {
      return null;
    }
  }

  // Forgets the open comic's page list and held pages once it is closed.
  // LocalCbzService lives as long as the app does, so without this they would
  // stay in memory after reading (part of BUG-020 — see
  // archive/bugs-fixed-archive.md).
  void clear() {
    _cachedPath = null;
    _entries = const {};
    _names = const [];
    _pages.clear();
    _heldBytes = 0;
    // A CBR's unpacking stops, and its pages go.
    _rar?.close();
    _rar = null;
    _rarMaking = null;
    _rarItems = null;
    _rarSolid = false;
  }

  String titleFromPath(String filePath) => p.basenameWithoutExtension(filePath);
}
