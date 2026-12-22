import 'dart:io';

/// A small always-on error log (v2.14 Item 10): warnings and errors, plus a few
/// lifecycle lines, in one file kept to 1 MB with one older copy beside it. A
/// fault that can't be repeated on request has then already left its details
/// behind, and the person can copy them into a message. Nothing here sends
/// anything anywhere.
///
/// Until [start] is called, logging does nothing, so a service can log without
/// being given a logger and its tests need no file.
class ErrorLog {
  ErrorLog._(this.file, this._maxBytes, this._now, this._hidden);

  static const maxBytes = 1024 * 1024;

  /// The same line again within this long is written once, then counted.
  static const repeatWindow = Duration(seconds: 60);
  static const reportLines = 200;
  static const _memoryLines = 300;

  final File file;
  final int _maxBytes;
  final DateTime Function() _now;
  final List<String> Function() _hidden;

  // The last lines written this run, for a report if the file can't be read.
  final List<String> _memory = [];
  String? _lastKey;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _repeats = 0;

  static ErrorLog? _current;

  /// The running log, or null before [start].
  static ErrorLog? get current => _current;

  /// Starts the log in [folder]. [hidden] gives text to replace with
  /// `<server>` wherever it appears: the server's address, which is kept out
  /// of the log and of the report. Safe to call again.
  static ErrorLog start(
    Directory folder, {
    List<String> Function()? hidden,
    int maxBytes = ErrorLog.maxBytes,
    DateTime Function()? now,
  }) {
    final log = ErrorLog._(File('${folder.path}${Platform.pathSeparator}digib00age.log'),
        maxBytes, now ?? DateTime.now, hidden ?? () => const []);
    _current = log;
    return log;
  }

  /// For tests: back to doing nothing.
  static void stop() => _current = null;

  static void info(String area, String message) =>
      _current?._line('INFO ', area, message, null, null);

  static void warn(String area, String message, [Object? error]) =>
      _current?._line('WARN ', area, message, error, null);

  static void error(String area, String message,
          [Object? error, StackTrace? stack]) =>
      _current?._line('ERROR', area, message, error, stack);

  /// Takes out what must never reach a log or a report: the server's address,
  /// and secret-looking values.
  /// What of the server's [address] is kept out of the log and the report: the
  /// address, and its host on its own, which a failed connection names
  /// (v2.17 Item 11). The longer first, so that the address is replaced whole.
  static List<String> serverParts(String address) {
    final host = Uri.tryParse(address)?.host ?? '';
    return [address, if (host.isNotEmpty && host != address) host];
  }

  static String scrub(String text, [List<String> hidden = const []]) {
    var out = text;
    for (final secret in hidden) {
      if (secret.length >= 4) out = out.replaceAll(secret, '<server>');
    }
    out = out.replaceAllMapped(_param, (m) => '${m[1]}=<hidden>');
    return out.replaceAllMapped(_credentials, (m) => '${m[1]}<hidden>@');
  }

  static final _param = RegExp(
      r'(?<![A-Za-z0-9])(api[_-]?key|apikey|password|passwd|token|secret|session)=([^&\s"' "'" r';]+)',
      caseSensitive: false);
  static final _credentials = RegExp(r'(//)[^\s/@:]+:[^\s/@]+@');

  /// What went wrong, in one place: the error's type and message, and (for an
  /// error, not a warning) the top of where it came from.
  static String describe(Object error, [StackTrace? stack]) {
    final head = '${error.runtimeType}: $error';
    if (stack == null) return head;
    final top = stack.toString().split('\n').where((l) => l.trim().isNotEmpty).take(8);
    return '$head\n${top.join('\n')}';
  }

  String _stamp() {
    final d = _now();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)} ${p(d.hour)}:${p(d.minute)}:${p(d.second)}';
  }

  void _line(String level, String area, String message, Object? error, StackTrace? stack) {
    final key = '$level|$area|$message';
    final at = _now();
    if (_lastKey == key && at.difference(_lastAt) < repeatWindow) {
      _repeats++;
      return;
    }
    flush();
    _lastKey = key;
    _lastAt = at;
    final detail = error == null ? '' : ' — ${describe(error, stack)}';
    _write('${_stamp()} $level $area: $message$detail');
  }

  /// Writes the count of a line that was being repeated, if there is one.
  void flush() {
    if (_repeats > 0) {
      _write('${_stamp()} INFO  log: the line above repeated $_repeats more '
          'time${_repeats == 1 ? '' : 's'}');
    }
    _repeats = 0;
  }

  // A log that can't be written is not a reason to stop the app.
  void _write(String text) {
    final clean = scrub(text, _hidden()).trimRight();
    _memory.add(clean);
    if (_memory.length > _memoryLines) _memory.removeAt(0);
    try {
      file.parent.createSync(recursive: true);
      if (file.existsSync() && file.lengthSync() > _maxBytes) {
        final older = File('${file.path}.1');
        if (older.existsSync()) older.deleteSync();
        file.renameSync(older.path);
      }
      file.writeAsStringSync('$clean\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // nowhere to say so
    }
  }

  /// The last [count] lines, the older copy first. If the files can't be read,
  /// the lines written since the app started.
  List<String> recent([int count = reportLines]) {
    flush();
    final lines = <String>[];
    try {
      for (final f in [File('${file.path}.1'), file]) {
        if (f.existsSync()) {
          lines.addAll(f.readAsLinesSync().where((l) => l.isNotEmpty));
        }
      }
    } catch (_) {
      lines
        ..clear()
        ..addAll(_memory);
    }
    if (lines.isEmpty) lines.addAll(_memory);
    return lines.length > count ? lines.sublist(lines.length - count) : lines;
  }
}
