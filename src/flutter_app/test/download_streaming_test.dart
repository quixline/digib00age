// Downloads go to storage as they arrive, so a large issue never has to fit in
// memory (BUG-066). A real HTTP server stands in for the library server.
import 'dart:async';
import 'dart:io';

import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/download_service.dart';
import 'package:digib00age/services/local_cbz_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fakes.dart';

void main() {
  final comic = cbzBytes(pages: 200);
  final half = comic.length ~/ 2;

  late Directory docs;
  late HttpServer server;
  late DownloadService downloads;
  late Future<void> Function(HttpRequest request) respond;

  setUp(() async {
    docs = await useTempDocumentsDir();
    HttpOverrides.global = null; // the test binding blocks real requests
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => respond(request));
    addTearDown(() => server.close(force: true));
    downloads = DownloadService(
      ApiService('http://127.0.0.1:${server.port}'),
      await loadSettings(),
      LocalCbzService(),
    );
  });

  List<File> saved() {
    final dir = Directory(p.join(docs.path, 'downloads'));
    return dir.existsSync() ? dir.listSync().whereType<File>().toList() : [];
  }

  Future<void> sendWhole(HttpRequest request) async {
    request.response.contentLength = comic.length;
    request.response.add(comic);
    await request.response.close();
  }

  /// Sends half the comic, then drops the connection.
  Future<void> sendHalfThenDrop(HttpRequest request) async {
    request.response.contentLength = comic.length;
    final socket = await request.response.detachSocket();
    socket.add(comic.sublist(0, half));
    await socket.flush();
    socket.destroy();
  }

  test('a download is written to storage while it arrives', () async {
    final rest = Completer<void>();
    respond = (request) async {
      request.response.bufferOutput = false;
      request.response.contentLength = comic.length;
      request.response.add(comic.sublist(0, half));
      await request.response.flush();
      await rest.future;
      request.response.add(comic.sublist(half));
      await request.response.close();
    };

    final download = downloads.download(7, series: 'A');
    var written = 0;
    for (var i = 0; i < 250 && written < half; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      written = saved().fold(0, (sum, f) => sum + f.lengthSync());
    }
    final recorded = downloads.list().length;
    rest.complete();
    final entry = await download;

    expect(written, half, reason: 'the first half should be on storage already');
    expect(recorded, 0, reason: 'an unfinished download is not listed');
    expect(File(entry.localFilePath).readAsBytesSync(), comic);
    expect(entry.pageCount, 200);
    expect(saved().map((f) => p.basename(f.path)), ['7.cbz']);
  });

  test('an interrupted download leaves nothing behind', () async {
    respond = sendHalfThenDrop;

    await expectLater(downloads.download(7, series: 'A'), throwsA(anything));

    expect(saved(), isEmpty);
    expect(downloads.list(), isEmpty);
  });

  test('an interrupted download keeps the copy already saved', () async {
    respond = sendWhole;
    final entry = await downloads.download(7, series: 'A');
    respond = sendHalfThenDrop;

    await expectLater(downloads.download(7, series: 'A'), throwsA(anything));

    expect(File(entry.localFilePath).readAsBytesSync(), comic);
    expect(saved().map((f) => p.basename(f.path)), ['7.cbz']);
    expect(downloads.list().single.issueId, 7);
  });

  test('a server error is reported and nothing is saved', () async {
    respond = (request) async {
      request.response.statusCode = 404;
      request.response.write('Issue not found');
      await request.response.close();
    };

    await expectLater(
      downloads.download(7, series: 'A'),
      throwsA(isA<ApiException>()
          .having((e) => e.statusCode, 'status', 404)
          .having((e) => e.body, 'body', 'Issue not found')),
    );

    expect(saved(), isEmpty);
    expect(downloads.list(), isEmpty);
  });
}
