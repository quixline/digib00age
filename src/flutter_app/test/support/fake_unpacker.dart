// A stand-in for the Android unpacker (v2.9 Item 4): it writes the pages a job
// asks for, when a test says so, and tells the reader as the real one would.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:digib00age/services/rar_unpacker.dart';

/// What a test's page [index] holds.
Uint8List pageBytes(int index) => Uint8List.fromList(utf8.encode('page $index'));

/// The list of wanted-page facts for [count] pages that hold [pageBytes].
List<UnpackItem> pagesOf(int count, {List<int> Function(int)? content}) => [
      for (var i = 0; i < count; i++)
        UnpackItem(
          // A stored order that is not the reading order.
          ordinal: (i * 7) % count,
          index: i,
          crc32: getCrc32((content ?? pageBytes)(i)),
          size: (content ?? pageBytes)(i).length,
        ),
    ];

class FakeUnpacker implements RarUnpacker {
  final _events = StreamController<UnpackEvent>.broadcast(sync: true);
  final jobs = <UnpackJob>[];
  final cancelled = <int>[];

  /// With this set a job is carried out at once, in the order it lists.
  bool autoRun = false;

  /// What each page holds, by its place in the reading order.
  List<int> Function(int index) content = pageBytes;

  @override
  Stream<UnpackEvent> get events => _events.stream;

  @override
  void start(UnpackJob job) {
    jobs.add(job);
    if (!autoRun) return;
    for (final item in job.items) {
      finish(job, item.index);
    }
    end(job);
  }

  @override
  void cancel(int jobId) => cancelled.add(jobId);

  /// Writes a page's file, as the real unpacker does, and reports it.
  /// [bytes] differ from what was asked for to make a bad page; [error]
  /// reports a failure instead.
  void finish(UnpackJob job, int index, {List<int>? bytes, UnpackError? error}) {
    // As on the tablet, nothing can be written where the folder has gone.
    if (error == null && !Directory(job.folder).existsSync()) {
      error = UnpackError.other;
    }
    if (error == null) {
      File('${job.folder}${Platform.pathSeparator}$index')
          .writeAsBytesSync(bytes ?? content(index));
    }
    _events.add(PageUnpacked(job.id, index, error));
  }

  /// The job is over, as asked or because of [error].
  void end(UnpackJob job, {UnpackError? error}) =>
      _events.add(JobFinished(job.id, error));
}
