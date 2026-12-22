// The pages of one open CBR: which are unpacked, which are wanted, and the
// bytes of each once it is (v2.9 Item 4). The unpacking is done elsewhere
// (RarUnpacker); this decides what to ask for, and checks what comes back.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import 'rar_unpacker.dart';
import 'zip_reader.dart' show maxPageBytes;

/// The most room a solid CBR's pages may take while it is read: they are all
/// unpacked at once (v2.17 Item 3). The desktop's budget.
const solidBudgetBytes = 4 * 1024 * 1024 * 1024;

/// Whether [item] is small enough to unpack: its size comes from the RAR's
/// own headers, so a bad one is refused before anything is written.
bool fitsAPage(UnpackItem item) => item.size <= maxPageBytes;

/// A page that isn't to be had, and why.
class PageUnavailable implements Exception {
  PageUnavailable(this.reason);
  final UnpackError reason;

  @override
  String toString() => "Page unavailable: ${reason.name}";
}

class RarPages {
  RarPages({
    required this.unpacker,
    required this.source,
    required this.folder,
    required this.pages,
    required this.solid,
    this.onProblem,
    this.readAhead = 4,
  }) {
    _listening = unpacker.events.listen(_onEvent);
  }

  static var _jobs = 0;

  final RarUnpacker unpacker;

  /// The comic's link or path.
  final String source;

  /// Where its pages are written.
  final Directory folder;

  /// Every page, in reading order, with what it must come to.
  final List<UnpackItem> pages;

  /// Pages can only be had by unpacking from the start.
  final bool solid;

  /// Told once if the tablet is full.
  final void Function(UnpackError problem)? onProblem;

  /// How many pages past the one asked for are unpacked with it.
  final int readAhead;

  late final StreamSubscription<UnpackEvent> _listening;
  final _ready = <int>{};
  final _failed = <int, UnpackError>{};
  final _waiting = <int, List<Completer<Uint8List>>>{};
  // What the running job still owes, and what waits for the next one.
  final _owed = <int>{};
  final _queued = <int>[];
  UnpackJob? _job;
  var _solidStarted = false;
  var _reportedFull = false;
  var _closed = false;

  /// Deletes the pages of every comic under [root]: what was left by an earlier
  /// run of the app.
  static void deleteAll(Directory root) {
    try {
      if (root.existsSync()) root.deleteSync(recursive: true);
    } on FileSystemException {
      // The system clears its cache in time.
    }
  }

  /// The bytes of page [index], once it has been unpacked.
  Future<Uint8List> page(int index) {
    RangeError.checkValidIndex(index, pages);
    if (_closed) return Future.error(PageUnavailable(UnpackError.cancelled));
    if (!fitsAPage(pages[index])) {
      return Future.error(PageUnavailable(UnpackError.tooLarge));
    }
    final failed = _failed[index];
    if (failed != null) return Future.error(PageUnavailable(failed));
    if (_ready.contains(index)) return _read(index);
    final waiter = Completer<Uint8List>();
    (_waiting[index] ??= []).add(waiter);
    _want(index);
    return waiter.future;
  }

  /// Stops unpacking and deletes the pages. Anything waiting fails.
  void close() {
    if (_closed) return;
    _closed = true;
    final job = _job;
    _job = null;
    if (job != null) unpacker.cancel(job.id);
    unawaited(_listening.cancel());
    for (final waiters in _waiting.values) {
      for (final w in waiters) {
        w.completeError(PageUnavailable(UnpackError.cancelled));
      }
    }
    _waiting.clear();
    deleteAll(folder);
  }

  void _want(int index) {
    if (solid) {
      if (_solidStarted) return;
      _solidStarted = true;
      // A page too big to unpack is never collected.
      _start([
        for (var i = 0; i < pages.length; i++)
          if (fitsAPage(pages[i])) i,
      ]);
      return;
    }
    if (_owed.contains(index)) return;
    final wanted = [
      for (var i = index; i < math.min(index + readAhead + 1, pages.length); i++)
        if (fitsAPage(pages[i]) &&
            !_ready.contains(i) &&
            !_failed.containsKey(i) &&
            !_owed.contains(i) &&
            !_queued.contains(i))
          i,
    ];
    // The newest ask goes first.
    _queued.insertAll(0, wanted);
    _pump();
  }

  void _pump() {
    if (_job != null || _queued.isEmpty || _closed) return;
    final next = List<int>.of(_queued);
    _queued.clear();
    _start(next);
  }

  void _start(List<int> indices) {
    folder.createSync(recursive: true);
    final job = UnpackJob(
      id: ++_jobs,
      source: source,
      folder: folder.path,
      solid: solid,
      items: [for (final i in indices) pages[i]],
    );
    _job = job;
    _owed.addAll(indices);
    unpacker.start(job);
  }

  void _onEvent(UnpackEvent event) {
    if (_closed || event.jobId != _job?.id) return;
    switch (event) {
      case PageUnpacked(:final index, :final error):
        _owed.remove(index);
        if (error == null) {
          _ready.add(index);
          _deliver(index);
        } else {
          _fail(index, error);
        }
      case JobFinished(:final error):
        // Pages the job never got to.
        final missing = _owed.toList();
        _owed.clear();
        _job = null;
        for (final i in missing) {
          _fail(i, error ?? UnpackError.unreadable);
        }
        _pump();
    }
  }

  void _fail(int index, UnpackError reason) {
    _ready.remove(index);
    _failed[index] = reason;
    if (reason == UnpackError.noSpace && !_reportedFull) {
      _reportedFull = true;
      onProblem?.call(reason);
    }
    final waiters = _waiting.remove(index);
    if (waiters == null) return;
    for (final w in waiters) {
      w.completeError(PageUnavailable(reason));
    }
  }

  Future<void> _deliver(int index) async {
    final waiters = _waiting.remove(index);
    if (waiters == null) return;
    try {
      final bytes = await _read(index);
      for (final w in waiters) {
        w.complete(bytes);
      }
    } catch (e) {
      for (final w in waiters) {
        w.completeError(e);
      }
    }
  }

  // The page's file, which is checked against what the list says it is.
  Future<Uint8List> _read(int index) async {
    final item = pages[index];
    Uint8List bytes;
    try {
      bytes = await File('${folder.path}${Platform.pathSeparator}$index')
          .readAsBytes();
    } on FileSystemException {
      if (_closed) throw PageUnavailable(UnpackError.cancelled);
      _fail(index, UnpackError.unreadable);
      throw PageUnavailable(UnpackError.unreadable);
    }
    if (_closed) throw PageUnavailable(UnpackError.cancelled);
    if (bytes.length != item.size || getCrc32(bytes) != item.crc32) {
      _fail(index, UnpackError.mismatch);
      throw PageUnavailable(UnpackError.mismatch);
    }
    return bytes;
  }
}
