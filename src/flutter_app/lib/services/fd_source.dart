// A file Android hands over as a descriptor, read where it sits (v2.7 Item 5):
// it has no path the app can rely on, and isn't copied.
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'zip_reader.dart';

/// The calls made on a file descriptor.
abstract interface class Descriptors {
  /// Size of what [fd] refers to; negative if it can't be read at a chosen
  /// position.
  int length(int fd);

  /// One read of up to [count] bytes from [start]; empty at the end. Throws
  /// [FileSystemException] if the read fails.
  Uint8List read(int fd, int start, int count);

  void close(int fd);
}

typedef _PreadC = IntPtr Function(Int32, Pointer<Uint8>, Size, Int64);
typedef _Pread = int Function(int, Pointer<Uint8>, int, int);
typedef _LseekC = Int64 Function(Int32, Int64, Int32);
typedef _Lseek = int Function(int, int, int);
typedef _CloseC = Int32 Function(Int32);
typedef _Close = int Function(int);

const _seekToEnd = 2;

/// The C library's own calls, in their 64-bit forms so that large files work
/// on 32-bit devices too. Looked up when first used: Windows has none of them,
/// and never opens a descriptor.
class LibcDescriptors implements Descriptors {
  const LibcDescriptors();

  static final _libc = DynamicLibrary.process();
  static final _pread = _libc.lookupFunction<_PreadC, _Pread>('pread64');
  static final _lseek = _libc.lookupFunction<_LseekC, _Lseek>('lseek64');
  static final _close = _libc.lookupFunction<_CloseC, _Close>('close');

  @override
  int length(int fd) => _lseek(fd, 0, _seekToEnd);

  @override
  Uint8List read(int fd, int start, int count) {
    final buffer = malloc<Uint8>(count);
    try {
      final got = _pread(fd, buffer, count, start);
      if (got < 0) throw const FileSystemException("Couldn't read the file");
      return Uint8List.fromList(buffer.asTypedList(got));
    } finally {
      malloc.free(buffer);
    }
  }

  @override
  void close(int fd) => _close(fd);
}

/// The bytes behind an open descriptor, which this closes.
class FdSource implements ZipSource {
  FdSource(this._fd, this._io);
  final int _fd;
  final Descriptors _io;
  var _closed = false;

  bool get isSeekable => _io.length(_fd) >= 0;

  /// For reading on another thread while this one keeps it open.
  int get descriptor => _fd;

  @override
  T withBytes<T>(T Function(ZipBytes bytes) body) {
    // Once closed, the number may be given to another file.
    if (_closed) throw const FileSystemException('The file has been closed');
    return body(_DescriptorBytes(_fd, _io));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _io.close(_fd);
  }
}

class _DescriptorBytes implements ZipBytes {
  _DescriptorBytes(this._fd, this._io);
  final int _fd;
  final Descriptors _io;

  @override
  late final int length = math.max(_io.length(_fd), 0);

  // A read may give less than asked: carry on until there is no more.
  @override
  Uint8List read(int start, int count) {
    final bytes = Uint8List(count);
    var got = 0;
    while (got < count) {
      final piece = _io.read(_fd, start + got, count - got);
      if (piece.isEmpty) break;
      bytes.setRange(got, got + piece.length, piece);
      got += piece.length;
    }
    return got == count ? bytes : Uint8List.sublistView(bytes, 0, got);
  }
}
