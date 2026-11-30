// Asking the server which comics a device's files are (v2.8 Item 4).
import 'dart:async';
import 'dart:convert';

import 'package:digib00age/models/server_details.dart';
import 'package:digib00age/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<T> withServer<T>(Future<http.Response> Function(http.Request) reply,
        Future<T> Function() body) =>
    http.runWithClient(body, () => MockClient(reply));

const _issue = {
  'issue_id': 7,
  'series': 'Night Harbour',
  'number': '3',
  'title': 'Low Water',
  'publisher': 'Tidewater',
  'year': 2024,
  'page_count': 26,
  'favorites': true,
  'personal_rating': 4,
  'queued_for_reading': true,
  'flagged_for_review': true,
  'read_status': 'reading',
  'current_page': 11,
  'last_read_at': '2026-11-28T18:40:05+00:00',
};

void main() {
  final api = ApiService('http://test.invalid');

  test('a match reply is read', () async {
    http.Request? sent;
    final reply = await withServer((request) async {
      sent = request;
      return http.Response(
          jsonEncode({
            'files': {'abc': 7},
            'issues': [_issue],
            'complete': false,
          }),
          200);
    }, () => api.match(fingerprints: ['abc', 'def'], issueIds: [7, 9]));

    expect((sent!.method, sent!.url.path), ('POST', '/api/match'));
    expect(jsonDecode(sent!.body), {
      'fingerprints': ['abc', 'def'],
      'issue_ids': [7, 9],
    });
    expect(reply.files, {'abc': 7});
    expect(reply.complete, isFalse);
    final d = reply.issues.single;
    expect((d.issueId, d.series, d.number, d.title),
        (7, 'Night Harbour', '3', 'Low Water'));
    expect((d.publisher, d.year, d.pageCount), ('Tidewater', 2024, 26));
    expect((d.favorite, d.rating, d.queued, d.flagged), (true, 4, true, true));
    expect((d.readStatus, d.currentPage), ('reading', 11));
    expect(d.lastReadAt, DateTime.utc(2026, 11, 28, 18, 40, 5));
  });

  test('details that are not known are left empty', () {
    final d = ServerDetails.fromJson(
        {'issue_id': 8, 'series': 'Single', 'number': null});

    expect((d.number, d.publisher, d.year, d.rating, d.lastReadAt),
        (null, null, null, null, null));
    expect((d.favorite, d.queued, d.readStatus, d.currentPage),
        (false, false, 'unread', 0));
  });

  test('details survive being saved and read back', () {
    final d = ServerDetails.fromJson(_issue);

    final again = ServerDetails.fromJson(
        jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);

    expect(again.toJson(),
        {..._issue, 'last_read_at': '2026-11-28T18:40:05.000Z'});
  });

  test('an error status throws', () async {
    await withServer(
      (_) async => http.Response('Not Found', 404),
      () => expectLater(
          api.match(fingerprints: ['abc']), throwsA(isA<ApiException>())),
    );
  });

  testWidgets('match gives up on a server that never answers', (tester) async {
    Object? error;
    unawaited(withServer((_) => Completer<http.Response>().future,
            () => api.match(fingerprints: ['abc']))
        .then<void>((_) {}, onError: (Object e) => error = e));

    await tester.pump(const Duration(seconds: 11));

    expect(error, isA<TimeoutException>());
  });
}
