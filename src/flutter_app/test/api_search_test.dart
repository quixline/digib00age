// What the tablet's search asks the server (v2.18 Item 10).
import 'dart:convert';

import 'package:digib00age/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final api = ApiService('http://test.invalid');

  test('a search is the library narrowed by the words, each card ranked',
      () async {
    http.Request? sent;
    final cards = await http.runWithClient(
      () => api.getLibrary(q: 'tin man'),
      () => MockClient((request) async {
        sent = request;
        return http.Response(
            jsonEncode([
              {'series_anchor_id': 7, 'series': 'Tin Man', 'search_rank': 1},
              {'series_anchor_id': 8, 'series': 'Unsearched'},
            ]),
            200);
      }),
    );

    expect(sent!.url.path, '/api/library');
    expect(sent!.url.queryParameters, {'q': 'tin man'});
    expect([for (final c in cards) c.searchRank], [1, null]);
  });

  test('a series page from a search asks only for what matched', () async {
    http.Request? sent;
    await http.runWithClient(
      () => api.getSeriesDetail(7, q: 'tin'),
      () => MockClient((request) async {
        sent = request;
        return http.Response(jsonEncode({'series': 'Tin Man'}), 200);
      }),
    );

    expect(sent!.url.path, '/api/series/7');
    expect(sent!.url.queryParameters, {'q': 'tin'});
  });
}
