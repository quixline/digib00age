// The tablet's error log (v2.14 Item 10): always on, 1 MB and one older copy,
// scrubbed, and quiet about repeats.
import 'dart:io';

import 'package:digib00age/services/error_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  var at = DateTime(2026, 12, 19, 10, 0, 0);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('errlog');
    at = DateTime(2026, 12, 19, 10, 0, 0);
  });
  tearDown(() {
    ErrorLog.stop();
    dir.deleteSync(recursive: true);
  });

  ErrorLog start({int? maxBytes, List<String> Function()? hidden}) =>
      ErrorLog.start(dir,
          maxBytes: maxBytes ?? ErrorLog.maxBytes,
          hidden: hidden,
          now: () => at);

  String text(ErrorLog log) => log.file.readAsStringSync();

  test('a line has a time, a level and an area, and an error adds what went wrong', () {
    final log = start();

    ErrorLog.warn('sync', "Couldn't send 2 places", const FormatException('bad reply'));

    expect(text(log).trim(),
        "2026-12-19 10:00:00 WARN  sync: Couldn't send 2 places — FormatException: FormatException: bad reply");
  });

  test('an error keeps the top of its stack, a warning only the message', () {
    final log = start();

    ErrorLog.error('app', 'boom', StateError('x'), StackTrace.fromString('#0 a\n#1 b\n#2 c'));
    ErrorLog.warn('app', 'quiet', StateError('y'));

    final out = text(log);
    expect(out, contains('#0 a'));
    expect(out, contains('#2 c'));
    expect(out.split('\n').where((l) => l.contains('quiet')).single, isNot(contains('#0')));
  });

  test('before the log is started, logging does nothing and does not fail', () {
    ErrorLog.warn('a', 'nobody is listening');
    expect(ErrorLog.current, isNull);
  });

  test('the log stops at its size and keeps one older copy', () {
    final log = start(maxBytes: 2000);

    for (var i = 0; i < 100; i++) {
      at = at.add(const Duration(seconds: 61)); // not a repeat
      ErrorLog.info('x', 'line $i ${'y' * 100}');
    }

    expect(File('${log.file.path}.1').existsSync(), isTrue);
    expect(File('${log.file.path}.2').existsSync(), isFalse);
    expect(log.file.lengthSync(), lessThan(2000 + 300));
    expect(text(log), contains('line 99'));
  });

  test('the same line again within a minute is written once and then counted', () {
    final log = start();

    for (var i = 0; i < 5; i++) {
      ErrorLog.warn('sync', 'server down');
      at = at.add(const Duration(seconds: 1));
    }
    ErrorLog.warn('sync', 'something else');

    final lines = text(log).trim().split('\n');
    expect(lines.length, 3);
    expect(lines[1], contains('the line above repeated 4 more times'));
    expect(lines[2], contains('something else'));
  });

  test('the same line a minute later is written again', () {
    final log = start();

    ErrorLog.warn('sync', 'server down');
    at = at.add(const Duration(seconds: 61));
    ErrorLog.warn('sync', 'server down');

    expect(text(log).trim().split('\n').length, 2);
  });

  test('a count still waiting is written when the recent lines are read', () {
    final log = start();
    ErrorLog.warn('a', 'again');
    ErrorLog.warn('a', 'again');

    final recent = log.recent();

    expect(recent.length, 2);
    expect(recent.last, endsWith('repeated 1 more time'));
  });

  test('recent gives the last lines, the older copy first', () {
    final log = start();
    File('${log.file.path}.1').writeAsStringSync('old 1\nold 2\n');
    log.file.writeAsStringSync('new 1\nnew 2\n');

    expect(log.recent(3), ['old 2', 'new 1', 'new 2']);
  });

  test("the server's address is replaced wherever it appears", () {
    final log = start(hidden: () => ['http://192.168.1.10:9800']);

    ErrorLog.warn('server', "The server at http://192.168.1.10:9800 didn't answer.");

    expect(text(log), contains("The server at <server> didn't answer."));
    expect(text(log), isNot(contains('192.168.1.10')));
  });

  test("the server's host is replaced on its own too (v2.17 Item 11)", () {
    final log = start(
        hidden: () => ErrorLog.serverParts('http://192.168.1.10:9800'));

    ErrorLog.warn('sync', 'Connection refused, address = 192.168.1.10, port = 50432');
    ErrorLog.warn('server', "The server at http://192.168.1.10:9800 didn't answer.");

    expect(text(log), isNot(contains('192.168.1.10')));
    expect(text(log), contains('address = <server>, port = 50432'));
    expect(text(log), contains("The server at <server> didn't answer."));
  });

  test("the parts of the server's address", () {
    expect(ErrorLog.serverParts('http://quixy:9800'), ['http://quixy:9800', 'quixy']);
    expect(ErrorLog.serverParts(''), ['']);
  });

  test('a secret in an address, and a password in a link, are removed', () {
    final out = ErrorLog.scrub('GET http://u:hunter2@host/x?api_key=abc123&page=2 token=zzz');

    expect(out, isNot(matches(RegExp('hunter2|abc123|zzz'))));
    expect(out, contains('page=2'));
  });

  test('ordinary text is left alone', () {
    expect(ErrorLog.scrub('Scan done, 3 new.'), 'Scan done, 3 new.');
  });

  test('a log that cannot be written does nothing and does not throw', () {
    final blocker = File('${dir.path}/file')..writeAsStringSync('not a folder');
    ErrorLog.start(Directory('${blocker.path}/sub'));

    ErrorLog.error('x', 'nowhere to go');

    // The lines are still there for the report, from memory.
    expect(ErrorLog.current!.recent().single, endsWith('ERROR x: nowhere to go'));
  });
}
