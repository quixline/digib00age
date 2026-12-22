// What unpacks a CBR's pages (v2.9 Item 4). On Android that is libarchive,
// called from Kotlin (RarUnpacker.kt) over a channel; tests use a fake. The
// app reads the list of files itself (rar_reader.dart); this only turns pages
// into files.
import 'dart:async';

import 'package:flutter/services.dart';

/// Why a page, or a job, didn't come out.
enum UnpackError {
  /// The tablet is full.
  noSpace,

  /// What came out isn't the page the list describes.
  mismatch,

  /// The archive or the page couldn't be read.
  unreadable,

  /// The page is bigger than the reader unpacks (v2.17 Item 3).
  tooLarge,

  /// The job was stopped, or the comic closed.
  cancelled,
  other;

  static UnpackError fromName(Object? name) => values.firstWhere(
        (e) => e.name == name,
        orElse: () => other,
      );
}

/// One page to unpack, and what it must come to.
class UnpackItem {
  const UnpackItem({
    required this.ordinal,
    required this.index,
    required this.crc32,
    required this.size,
  });

  /// Its place among the archive's files that are not folders, in the order
  /// they are stored. Names aren't compared: they are read in two places and
  /// could be decoded differently, the size and CRC-32 can't.
  final int ordinal;

  /// Its place in the reading order, and the name of its file in the cache.
  final int index;
  final int crc32;
  final int size;

  Map<String, Object> toMap() =>
      {'ordinal': ordinal, 'index': index, 'crc32': crc32, 'size': size};
}

/// Pages to unpack from one comic.
class UnpackJob {
  const UnpackJob({
    required this.id,
    required this.source,
    required this.folder,
    required this.solid,
    required this.items,
  });

  final int id;

  /// A content link or a path.
  final String source;

  /// Where the page files go.
  final String folder;

  /// Every page is to be unpacked, in the order stored, as a solid archive has
  /// to be read from its start.
  final bool solid;
  final List<UnpackItem> items;

  Map<String, Object> toMap() => {
        'job': id,
        'source': source,
        'folder': folder,
        'solid': solid,
        'items': [for (final i in items) i.toMap()],
      };
}

sealed class UnpackEvent {
  const UnpackEvent(this.jobId);
  final int jobId;
}

/// A page's file is written, or couldn't be.
final class PageUnpacked extends UnpackEvent {
  const PageUnpacked(super.jobId, this.index, [this.error]);
  final int index;
  final UnpackError? error;
}

/// The job is over. [error] says it stopped early.
final class JobFinished extends UnpackEvent {
  const JobFinished(super.jobId, [this.error]);
  final UnpackError? error;
}

abstract interface class RarUnpacker {
  Stream<UnpackEvent> get events;

  /// Starts [job] in the background.
  void start(UnpackJob job);

  /// Stops a job as soon as it can. Pages it has written are left.
  void cancel(int jobId);
}

/// The Android unpacker, over the channel MainActivity registers.
class PlatformRarUnpacker implements RarUnpacker {
  PlatformRarUnpacker() {
    _channel.setMethodCallHandler(_incoming);
  }

  static const _channel = MethodChannel('digib00age/rar_unpacker');

  final _events = StreamController<UnpackEvent>.broadcast();

  @override
  Stream<UnpackEvent> get events => _events.stream;

  Future<void> _incoming(MethodCall call) async {
    final arguments = (call.arguments as Map).cast<String, Object?>();
    final job = arguments['job'] as int;
    switch (call.method) {
      case 'page':
        final error = arguments['error'];
        _events.add(PageUnpacked(job, arguments['index'] as int,
            error == null ? null : UnpackError.fromName(error)));
      case 'done':
        final error = arguments['error'];
        _events.add(
            JobFinished(job, error == null ? null : UnpackError.fromName(error)));
    }
  }

  @override
  void start(UnpackJob job) {
    unawaited(_channel.invokeMethod<void>('start', job.toMap()).then(
      (_) {},
      onError: (Object _) => _events.add(JobFinished(job.id, UnpackError.other)),
    ));
  }

  @override
  void cancel(int jobId) {
    unawaited(_channel
        .invokeMethod<void>('cancel', jobId)
        .then((_) {}, onError: (Object _) {}));
  }
}
