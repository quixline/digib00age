import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'zip_reader.dart';

const _imageExts = {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp'};

/// Whether an archive entry is junk left by a Mac or a hidden file, not a page.
/// The same rule as the server's (backend/archive_formats.py, BUG-028).
bool isJunkEntry(String name) =>
    p.url.basename(name).startsWith('.') ||
    name.startsWith('__MACOSX/') ||
    name.contains('/__MACOSX/');

const _localFilePickerChannel = MethodChannel('digib00age/local_file_picker');

class LocalCbzService {
  // Pick a CBZ from device storage. Returns null if cancelled or unsupported
  // on this platform.
  //
  // Android uses a native MethodChannel (MainActivity.kt) instead of
  // file_selector — see BUG-020 (docs/BUGS.md / archive/bugs-fixed-archive.md)
  // for why: file_selector loads the whole picked file into memory before
  // returning it, which crashes on comic archives over ~250MB, and its
  // MIME-type filtering silently hides valid .cbz files whose OS-assigned
  // MIME type doesn't match. The native side streams to a cache file and
  // accepts any file type, leaving validation to this class's own archive
  // read below. That channel has no Windows-side implementation — desktop
  // is expected to be on the same LAN as the server (server mode), so local
  // file picking is out of scope there rather than ported; callers
  // (OfflineLibraryView) hide the affordance on Windows instead of calling
  // this.
  Future<String?> pickFile() async {
    if (!Platform.isAndroid) return null;
    return _localFilePickerChannel.invokeMethod<String>('pickCbz');
  }

  // Resolves a content://|file:// URI (from a .cbz opened externally via
  // "Open With" — see BUG-017) to a local cache path, using the same native
  // copy-to-cache logic pickFile()'s picker result goes through. Android-only,
  // same reasoning as pickFile() above.
  Future<String?> resolveSharedUri(String uriString) async {
    if (!Platform.isAndroid) return null;
    return _localFilePickerChannel.invokeMethod<String>('resolveSharedUri', uriString);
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

  static Map<String, ZipEntry> _imageEntries(String filePath) => {
        for (final e in readZipEntries(FileZipSource(filePath)))
          if (e.isFile &&
              !isJunkEntry(e.name) &&
              _imageExts.contains(p.extension(e.name).toLowerCase()))
            e.name: e,
      };

  void _open(String filePath) {
    if (_cachedPath == filePath) return;
    clear();
    _entries = _imageEntries(filePath);
    _names = _entries.keys.toList()..sort();
    _cachedPath = filePath;
  }

  // Returns sorted list of image file names inside the CBZ
  List<String> listPages(String filePath) {
    _open(filePath);
    return _names;
  }

  // The number of pages in a file that isn't being opened for reading. Nothing
  // about it is kept, so a file replaced later is read afresh.
  int countPages(String filePath) => _imageEntries(filePath).length;

  /// What identifies a comic on this device, whatever it is called or wherever
  /// it is: a hash of each page's checksum and unpacked size, in page order.
  /// Taken from the file list, so nothing is unpacked. Stored with the saved
  /// place, so it must not change.
  String fingerprint(String filePath) {
    final entries = _imageEntries(filePath);
    final names = entries.keys.toList()..sort();
    final data = ByteData(names.length * 12);
    for (var i = 0; i < names.length; i++) {
      final entry = entries[names[i]]!;
      data.setUint32(i * 12, entry.crc32, Endian.little);
      data.setUint64(i * 12 + 4, entry.size, Endian.little);
    }
    return sha256.convert(data.buffer.asUint8List()).toString();
  }

  // Extract a single page image by index; returns raw bytes. A page still held
  // comes back as the same object, which lets the viewer reuse the picture it
  // has already decoded.
  Uint8List readPage(String filePath, int index) {
    _open(filePath);
    if (index < 0 || index >= _names.length) {
      throw RangeError.index(index, _names, 'page');
    }
    var page = _pages.remove(index);
    if (page == null) {
      page = readZipEntry(FileZipSource(filePath), _entries[_names[index]]!);
      _heldBytes += page.length;
    }
    _pages[index] = page;
    while (_heldBytes > _pageCacheBytes && _pages.length > 1) {
      _heldBytes -= _pages.remove(_pages.keys.first)!.length;
    }
    return page;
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
  }

  String titleFromPath(String filePath) => p.basenameWithoutExtension(filePath);
}
