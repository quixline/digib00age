// The calls sync depends on say whether they worked, and give up if the server
// never answers (v2.7 Item 4).
import 'dart:async';

import 'package:digib00age/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<T> withServer<T>(
        Future<http.Response> Function(http.Request) reply, Future<T> Function() body) =>
    http.runWithClient(body, () => MockClient(reply));

void main() {
  final api = ApiService('http://test.invalid');

  test('updateProgress throws on an error reply', () async {
    await withServer(
      (_) async => http.Response('no', 500),
      () => expectLater(
          api.updateProgress(7, currentPage: 1), throwsA(isA<ApiException>())),
    );
  });

  for (final read in [true, false]) {
    Future<bool> mark() => read ? api.markRead(7) : api.markUnread(7);
    final name = read ? 'markRead' : 'markUnread';

    test('$name reports success', () async {
      expect(await withServer((_) async => http.Response('{}', 200), mark), isTrue);
    });

    test('$name reports an error reply', () async {
      expect(await withServer((_) async => http.Response('no', 500), mark), isFalse);
    });

    test('$name reports no connection', () async {
      expect(
          await withServer((_) async => throw http.ClientException('offline'), mark),
          isFalse);
    });
  }

  final calls = <String, Future<Object?> Function()>{
    'syncProgress': () => api.syncProgress({'items': []}),
    'updateProgress': () => api.updateProgress(7, currentPage: 1),
    'getIssue': () => api.getIssue(7),
  };
  for (final MapEntry(key: name, value: call) in calls.entries) {
    testWidgets('$name gives up on a server that never answers', (tester) async {
      Object? error;
      unawaited(withServer((_) => Completer<http.Response>().future, call)
          .then<void>((_) {}, onError: (Object e) => error = e));

      await tester.pump(const Duration(seconds: 11));

      expect(error, isA<TimeoutException>());
    });
  }
}
