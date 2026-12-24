// What the app takes from a server, which may not be the user's own (v2.17
// Item 5): never a redirect, never more than it can hold, and no count it can't
// believe. Against a real server on this machine where it matters how the
// client behaves; a mock where only what arrives matters.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:digib00age/services/api_service.dart';
import 'package:digib00age/services/server_images.dart';
import 'package:digib00age/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fakes.dart';

/// A server on this machine that answers with [reply].
Future<HttpServer> _serve(
    FutureOr<void> Function(HttpRequest request) reply) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await reply(request);
    } catch (_) {
      // The client went away.
    }
    try {
      await request.response.close();
    } catch (_) {}
  });
  addTearDown(() => server.close(force: true));
  return server;
}

String _base(HttpServer server) => 'http://127.0.0.1:${server.port}';

void main() {
  group('a redirect', () {
    test('is never followed: the ping is not the server answering', () async {
      var otherAsked = 0;
      final other = await _serve((r) {
        otherAsked++;
        r.response.write('{}');
      });
      final server = await _serve((r) => r.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', '${_base(other)}/api/ping'));

      expect(await ApiService(_base(server)).checkConnection(), isFalse);
      expect(otherAsked, 0);
    });

    test('is an error for a call', () async {
      final server = await _serve((r) => r.response
        ..statusCode = HttpStatus.movedPermanently
        ..headers.set('location', 'http://127.0.0.1:1/api/library'));

      await expectLater(ApiService(_base(server)).getLibrary(),
          throwsA(isA<ApiException>()));
    });

    test('is not followed for a download either', () async {
      final server = await _serve((r) => r.response
        ..statusCode = HttpStatus.temporaryRedirect
        ..headers.set('location', 'http://127.0.0.1:1/x.cbz'));

      await expectLater(ApiService(_base(server)).downloadIssue(7),
          throwsA(isA<ApiException>()));
    });
  });

  group('an answer', () {
    test('past the limit, with no length given, is refused as it arrives',
        () async {
      // Sent a megabyte at a time until the client stops reading.
      var sent = 0;
      final server = await _serve((r) async {
        r.response.write('[');
        final chunk = '"${'x' * (1024 * 1024 - 3)}",';
        for (var i = 0; i < 100; i++) {
          r.response.write(chunk);
          sent += chunk.length;
          await r.response.flush();
        }
      });

      await expectLater(ApiService(_base(server)).getLibrary(),
          throwsA(isA<FormatException>()));
      expect(sent, lessThan(100 * 1024 * 1024));
    });

    test('that says it is past the limit is refused before it is read',
        () async {
      final api = ApiService('http://test.invalid');
      await http.runWithClient(
        () => expectLater(api.getLibrary(), throwsA(isA<FormatException>())),
        () => MockClient.streaming((request, _) async => http.StreamedResponse(
            const Stream.empty(), 200,
            contentLength: ApiService.maxAnswerBytes + 1)),
      );
    });

    test('that is big but allowed is read, and decoded away from the screen',
        () async {
      final series = [
        for (var i = 0; i < 4000; i++)
          {'series_anchor_id': i, 'series': 'Series $i ${'·' * 60}'},
      ];
      final body = jsonEncode(series);
      expect(body.length, greaterThan(ApiService.backgroundDecodeBytes));
      final server = await _serve((r) => r.response
        ..headers.contentType = ContentType.json
        ..write(body));

      final library = await ApiService(_base(server)).getLibrary();

      expect(library, hasLength(4000));
      expect(library.last.name, startsWith('Series 3999 ·'));
    });

    test('an error answer is cut to its start', () async {
      final api = ApiService('http://test.invalid');
      await http.runWithClient(
        () => expectLater(
            api.getLibrary(),
            throwsA(isA<ApiException>().having(
                (e) => e.toString().length, 'told', lessThan(400)))),
        () => MockClient((_) async => http.Response('x' * 100000, 500)),
      );
    });
  });

  group('a download', () {
    Future<List<int>> fetch(Stream<List<int>> body, {int? length}) {
      final api = ApiService('http://test.invalid');
      return http.runWithClient(
        () async {
          final (bytes, _) = await api.downloadIssue(7);
          return [for (final chunk in await bytes.toList()) ...chunk];
        },
        () => MockClient.streaming((request, _) async => http.StreamedResponse(
            body, 200,
            contentLength: length,
            headers: {'content-type': 'application/x-cbz'})),
      );
    }

    test('arrives whole as it is sent', () async {
      expect(await fetch(Stream.value([1, 2, 3]), length: 3), [1, 2, 3]);
    });

    test('that goes past the length the server gave fails', () async {
      await expectLater(fetch(Stream.fromIterable([[1, 2, 3], [4, 5]]), length: 3),
          throwsA(isA<FormatException>()));
    });

    test('that says it is over 4 GB is refused before it is read', () async {
      await expectLater(
          fetch(const Stream.empty(), length: ApiService.maxDownloadBytes + 1),
          throwsA(isA<FormatException>()));
    });

    test('the limit is 4 GB', () {
      expect(ApiService.maxDownloadBytes, 4 * 1024 * 1024 * 1024);
    });
  });

  group("the server's page count", () {
    Future<Object?> pagesSaying(Object? count) {
      final api = ApiService('http://test.invalid');
      return http.runWithClient(
        () => api.getPages(7),
        () => MockClient((_) async =>
            http.Response(jsonEncode({'page_count': count}), 200)),
      );
    }

    test('is used when it can be right', () async {
      expect(await pagesSaying(0), {'page_count': 0});
      expect(await pagesSaying(24), {'page_count': 24});
      expect(await pagesSaying(ApiService.maxServerPages),
          {'page_count': ApiService.maxServerPages});
    });

    for (final count in [-1, ApiService.maxServerPages + 1, 1 << 40, '12', null]) {
      test('is refused when it is $count', () async {
        await expectLater(pagesSaying(count), throwsA(isA<FormatException>()));
      });
    }
  });

  group('a picture from the server', () {
    Future<List<int>> fetch(int limit, Stream<List<int>> body, {int? length}) async {
      final service = CappedFileService(limit,
          client: MockClient.streaming((request, _) async {
        expect(request.followRedirects, isFalse);
        return http.StreamedResponse(body, 200, contentLength: length);
      }));
      final res = await service.get('http://test.invalid/api/page/1/0');
      return [for (final chunk in await res.content.toList()) ...chunk];
    }

    test('arrives whole when it is within its limit', () async {
      expect(await fetch(10, Stream.value([1, 2, 3])), [1, 2, 3]);
    });

    test('fails once past its limit, with no length given', () async {
      await expectLater(fetch(4, Stream.fromIterable([[1, 2, 3], [4, 5]])),
          throwsA(isA<FormatException>()));
    });

    test('fails once past the length it gave', () async {
      await expectLater(fetch(100, Stream.fromIterable([[1, 2, 3], [4]]), length: 3),
          throwsA(isA<FormatException>()));
    });

    test('that says it is past its limit is refused at once', () async {
      await expectLater(fetch(4, const Stream.empty(), length: 5),
          throwsA(isA<FormatException>()));
    });

    test('a redirect is not followed', () async {
      final server = await _serve((r) => r.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', 'http://127.0.0.1:1/elsewhere.png'));

      final res = await CappedFileService(100)
          .get('${_base(server)}/api/cover/1');

      expect(res.statusCode, HttpStatus.found);
    });

    test('pages and covers have their limits', () {
      expect(maxCoverBytes, 16 * 1024 * 1024);
    });
  });

  group('plain http outside the home network', () {
    // The desktop's cases (electron_shared/tests/server-address.test.ts).
    test('is flagged', () {
      for (final typed in [
        'comics.example.com', 'http://comics.example.com:9800', '8.8.8.8',
        '172.32.0.1', '172.15.0.1', '192.169.1.1', '11.0.0.1',
      ]) {
        expect(SettingsService.isUnprotectedServer(typed), isTrue,
            reason: typed);
      }
    });

    test('https, this device and the home network are not', () {
      for (final typed in [
        'https://comics.example.com', 'localhost', 'localhost:9800',
        '127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.1', '192.168.1.10',
        '169.254.1.1', 'library', 'library:9800', 'nas.local', 'nas.lan',
        'nas.home', 'http://[::1]:9800', 'http://[fd12::1]', 'http://[fe80::1]',
        'NAS.LOCAL.', 'HTTPS://comics.example.com',
      ]) {
        expect(SettingsService.isUnprotectedServer(typed), isFalse,
            reason: typed);
      }
    });

    // BUG-2026-12-23-A: the desktop's cases.
    test('numbers still being typed are not flagged', () {
      for (final typed in [
        '192', '192.168', '192.168.1', '192.168.1.', 'http://192.168.1.',
        '10.', '10.0.0.', '172.20.', '203.0.113.', '8.8.8.',
        'http://192.168:9800', '1.2.3.4.5',
      ]) {
        expect(SettingsService.isUnprotectedServer(typed), isFalse,
            reason: typed);
      }
    });

    test('a finished outside address is still flagged', () {
      for (final typed in [
        '203.0.113.5', 'http://203.0.113.5:9800', 'comics.example.com',
        'http://comics.example.com:9800',
      ]) {
        expect(SettingsService.isUnprotectedServer(typed), isTrue,
            reason: typed);
      }
      expect(SettingsService.isUnprotectedServer('192.168.1.10'), isFalse);
    });

    test('an address that is not one is not flagged', () {
      for (final typed in ['', '   ', 'http://']) {
        expect(SettingsService.isUnprotectedServer(typed), isFalse,
            reason: typed);
      }
    });
  });

  group('with no server set (v2.17 Item 6)', () {
    test('the app has no address to talk to', () async {
      final settings = await loadSettings();

      expect(settings.serverUrl, '');
      expect(SettingsService.namesAServer(settings.serverUrl), isFalse);
    });

    test('an address that was saved is kept', () async {
      final settings =
          await loadSettings({'server_url': 'http://192.168.1.10:9800'});

      expect(settings.serverUrl, 'http://192.168.1.10:9800');
    });

    test('no one is asked anything', () async {
      final asked = <Uri>[];
      final api = ApiService('');
      await http.runWithClient(() async {
        expect(api.hasServer, isFalse);
        expect(await api.checkConnection(), isFalse);
        expect((await api.pingDetails()).reachable, isFalse);
        expect(await api.androidUpdate(), isNull);
        await expectLater(api.getLibrary(), throwsA(isA<NoServerSet>()));
        await expectLater(api.downloadIssue(1), throwsA(isA<NoServerSet>()));
        await expectLater(
            api.syncProgress({'items': []}), throwsA(isA<NoServerSet>()));
      }, () => MockClient((request) async {
            asked.add(request.url);
            return http.Response('{}', 200);
          }));

      expect(asked, isEmpty);
    });

    test('nor with only a scheme', () {
      expect(ApiService('http://').hasServer, isFalse);
      expect(ApiService('http://quixy:9800').hasServer, isTrue);
    });
  });
}
