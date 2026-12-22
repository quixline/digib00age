// Which files' details were being read when the app last stopped (v2.17
// Item 1). The Local files page reads every listed file by itself; a file that
// brings the app down while it is read would otherwise be read again at every
// start, and the app would close every time it opened. A file whose read has
// been cut short twice is left alone until it changes.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ReadAttempts {
  /// The app keeps the list in its own folder; tests give a file.
  ReadAttempts([this._file]);

  final File? _file;

  /// How many reads of the same file may be cut short before it is skipped.
  static const allowed = 2;

  // Location: the file as it was when read, and how many reads didn't finish.
  Map<String, ({int? stamp, int? size, int tries})>? _known;
  File? _where;
  var _broken = false;
  Future<void> _writing = Future.value();

  /// Whether the file at [location], as [stamp] and [size] describe it, may be
  /// read: false once [allowed] reads of it have been cut short. Never throws.
  Future<bool> mayRead(String location, int? stamp, int? size) async {
    final known = await _load();
    final last = known?[location];
    return last == null ||
        last.stamp != stamp ||
        last.size != size ||
        last.tries < allowed;
  }

  /// Notes that a read of [location] has started, before it does. Never throws.
  Future<void> starting(String location, int? stamp, int? size) async {
    final known = await _load();
    if (known == null) return;
    final last = known[location];
    final same = last != null && last.stamp == stamp && last.size == size;
    known[location] = (stamp: stamp, size: size, tries: same ? last.tries + 1 : 1);
    await _save(known);
  }

  /// Notes that the read finished, whatever it found. Never throws.
  Future<void> finished(String location) async {
    final known = await _load();
    if (known == null || known.remove(location) == null) return;
    await _save(known);
  }

  Future<Map<String, ({int? stamp, int? size, int tries})>?> _load() async {
    if (_known != null || _broken) return _known;
    try {
      final file = _where ??= _file ??
          File(p.join((await getApplicationSupportDirectory()).path,
              'details-reading.json'));
      final found = <String, ({int? stamp, int? size, int tries})>{};
      if (file.existsSync()) {
        try {
          final saved = jsonDecode(await file.readAsString()) as Map;
          for (final MapEntry(:key, :value) in saved.entries) {
            final v = value as Map;
            found[key as String] = (
              stamp: v['stamp'] as int?,
              size: v['size'] as int?,
              tries: v['tries'] as int,
            );
          }
        } catch (_) {
          // Cut short while it was written: start again.
          found.clear();
        }
      }
      return _known ??= found;
    } catch (_) {
      // Unreadable or nowhere to keep it: every file is read, as before.
      _broken = _known == null;
      return _known;
    }
  }

  // One write at a time, each of the whole list as it is then.
  Future<void> _save(Map<String, ({int? stamp, int? size, int tries})> known) {
    return _writing = _writing.then((_) async {
      try {
        final file = _where!;
        await file.parent.create(recursive: true);
        await file.writeAsString(
            jsonEncode({
              for (final MapEntry(:key, :value) in known.entries)
                key: {
                  'stamp': value.stamp,
                  'size': value.size,
                  'tries': value.tries,
                },
            }),
            flush: true);
      } catch (_) {
        // Kept in memory for this run.
      }
    });
  }
}
