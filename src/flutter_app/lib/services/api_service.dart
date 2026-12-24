import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import '../models/series.dart';
import '../models/issue.dart';
import '../models/custom_tab.dart';
import '../models/folder_entry.dart';
import '../models/server_details.dart';
import 'error_log.dart';
import 'server_images.dart' show serverImagesOffline;

class ApiService {
  String baseUrl; // e.g. "http://<server>:9800"

  // Only the app's own service sets the pictures' switch: one made to test an
  // address leaves it as it is.
  ApiService(this.baseUrl, {bool offline = false}) : _offline = offline {
    if (offline) serverImagesOffline = true;
  }

  bool _offline;

  /// Gone offline (v2.18 Item 5): the address is kept, but nothing is asked
  /// of the server, as with none set; the server's pictures aren't fetched
  /// either.
  bool get offline => _offline;
  set offline(bool v) {
    _offline = v;
    serverImagesOffline = v;
  }

  // How long the calls that sync depends on wait for an answer. One send runs
  // at a time, so a request left hanging would hold up every later one.
  static const requestTimeout = Duration(seconds: 10);

  String get apiBase => '$baseUrl/api';

  /// Whether a server has been set. With none, nothing is asked of anyone: a
  /// check says it isn't there, and a call throws [NoServerSet] (v2.17 Item 6).
  bool get hasServer =>
      !_offline && baseUrl.contains('://') && !baseUrl.endsWith('://');

  /// The most an answer may hold, far past any real one (v2.17 Item 5). A
  /// bigger one is refused as it arrives, not read whole.
  static const maxAnswerBytes = 32 * 1024 * 1024;

  /// An answer bigger than this is decoded on another thread, so the screen
  /// doesn't wait for it.
  static const backgroundDecodeBytes = 256 * 1024;

  /// The biggest comic downloaded: far past any real one, but short of filling
  /// a tablet.
  static const maxDownloadBytes = 4 * 1024 * 1024 * 1024;

  // Every call is made here (v2.17 Item 5): a redirect is never followed, so
  // the answer is always the server's own, and an answer is read only up to
  // [maxAnswerBytes].
  Future<http.Response> _get(Uri uri) => _send('GET', uri);

  Future<http.Response> _post(Uri uri,
          {Map<String, String>? headers, String? body}) =>
      _send('POST', uri, headers: headers, body: body);

  Future<http.Response> _send(String method, Uri uri,
      {Map<String, String>? headers, String? body}) async {
    if (!hasServer) throw const NoServerSet();
    final client = http.Client();
    try {
      final request = http.Request(method, uri)..followRedirects = false;
      if (headers != null) request.headers.addAll(headers);
      if (body != null) request.body = body;
      final res = await client.send(request);
      final bytes = await _readCapped(res.stream, res.contentLength,
          maxAnswerBytes, 'The server sent too much');
      return http.Response.bytes(bytes, res.statusCode,
          headers: res.headers, request: res.request);
    } finally {
      client.close();
    }
  }

  static Future<Uint8List> _readCapped(Stream<List<int>> stream, int? length,
      int limit, String tooMuch) async {
    if (length != null && length > limit) throw FormatException(tooMuch);
    final out = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      out.add(chunk);
      if (out.length > limit) throw FormatException(tooMuch);
    }
    return out.takeBytes();
  }

  // A big answer is decoded on another thread.
  static Future<Object?> _decode(http.Response res) {
    final text = res.body;
    if (res.bodyBytes.length <= backgroundDecodeBytes) {
      return Future.value(jsonDecode(text));
    }
    return Isolate.run(() => jsonDecode(text));
  }

  String coverUrl(int issueId) => '$apiBase/cover/$issueId';
  String pageUrl(int issueId, int pageNumber) => '$apiBase/page/$issueId/$pageNumber';

  // Returns true if the server responds within 3 seconds.
  // Uses /api/ping rather than an /api/admin/* route — the admin routes sit
  // behind require_admin_auth, which requires a login once a password is set,
  // so a LAN client like the Flutter app would read as "offline" without one
  // even with a healthy server (BUG-019).
  Future<bool> checkConnection() async {
    if (!hasServer) return false;
    try {
      final res = await _get(Uri.parse('$apiBase/ping'))
          .timeout(const Duration(seconds: 3));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Whether the server answered, and the version it says it is (an older
  /// server says none). Used by the diagnostic report.
  Future<({bool reachable, String? version})> pingDetails() async {
    if (!hasServer) return (reachable: false, version: null);
    try {
      final res = await _get(Uri.parse('$apiBase/ping'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return (reachable: false, version: null);
      final body = (await _decode(res));
      final version = body is Map ? body['version'] : null;
      return (reachable: true, version: version is String ? version : null);
    } catch (_) {
      return (reachable: false, version: null);
    }
  }

  /// What the server says the newest tablet-app version is (v2.14 Item 13):
  /// the answer for `android`, or null if the server isn't reachable, is too
  /// old to know the question, or hasn't checked for updates yet.
  Future<Object?> androidUpdate() async {
    if (!hasServer) return null;
    try {
      final res = await _get(Uri.parse('$apiBase/updates'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      final body = (await _decode(res));
      return body is Map ? body['android'] : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<Series>> getLibrary({
    String? group,
    int? tabId,
    String? field,
    String? value,
    String? q,
  }) async {
    final params = <String, String>{
      'group': ?group,
      'tab_id': ?tabId?.toString(),
      'field': ?field,
      'value': ?value,
      'q': ?q,
    };
    final uri = Uri.parse('$apiBase/library')
        .replace(queryParameters: params.isEmpty ? null : params);
    final res = await _get(uri);
    _assertOk(res);
    final list = (await _decode(res)) as List;
    return list.map((e) => Series.fromJson(e as Map<String, dynamic>)).toList();
  }

  // Visible custom tabs (CUSTOM_TABS_SPEC.md) for the nav rail's Libraries
  // section, in creation order.
  Future<List<CustomTabInfo>> getNavConfig() async {
    final res = await _get(Uri.parse('$apiBase/nav/config'));
    _assertOk(res);
    final body = (await _decode(res)) as Map<String, dynamic>;
    return (body['custom_tabs'] as List)
        .map((e) => CustomTabInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // Folder View browse mode (CUSTOM_TABS_SPEC.md §9) — one directory level
  // under a folder-mode custom tab's root. `files` reuses the same shape
  // /api/issue/{id} returns, so Issue.fromJson parses it directly.
  Future<({List<FolderEntry> folders, List<Issue> files})> getFolderContents(
    int tabId,
    String path,
  ) async {
    final uri = Uri.parse('$apiBase/library/tab/$tabId/folder')
        .replace(queryParameters: {'path': path});
    final res = await _get(uri);
    _assertOk(res);
    final body = (await _decode(res)) as Map<String, dynamic>;
    final folders = (body['folders'] as List)
        .map((e) => FolderEntry.fromJson(e as Map<String, dynamic>))
        .toList();
    final files = (body['files'] as List)
        .map((e) => Issue.fromJson(e as Map<String, dynamic>))
        .toList();
    return (folders: folders, files: files);
  }

  // Home page strips (HOME_STRIPS_SPEC.md) — defaults + admin-added.
  Future<List<Map<String, dynamic>>> getHomeStrips() async {
    final res = await _get(Uri.parse('$apiBase/home/strips'));
    _assertOk(res);
    final body = (await _decode(res)) as Map<String, dynamic>;
    return (body['strips'] as List).cast<Map<String, dynamic>>();
  }

  /// A series; with [field] and [value], only its issues that match them.
  Future<Map<String, dynamic>> getSeriesDetail(int anchorId,
      {String? field, String? value}) async {
    final res = await _get(Uri.parse('$apiBase/series/$anchorId').replace(
        queryParameters:
            field == null ? null : {'field': field, 'value': ?value}));
    _assertOk(res);
    return (await _decode(res)) as Map<String, dynamic>;
  }

  Future<Issue> getIssue(int id) async {
    final res = await _get(Uri.parse('$apiBase/issue/$id'))
        .timeout(requestTimeout);
    _assertOk(res);
    return Issue.fromJson((await _decode(res)) as Map<String, dynamic>);
  }

  /// The most pages an issue from the server may have (v2.17 Item 5): far past
  /// any real comic. A count over it isn't believed.
  static const maxServerPages = 100000;

  /// The issue's pages, with its `page_count` checked: a count that isn't
  /// from 0 to [maxServerPages] is a [FormatException].
  Future<Map<String, dynamic>> getPages(int issueId) async {
    final res = await _get(Uri.parse('$apiBase/issue/$issueId/pages'));
    _assertOk(res);
    final pages = (await _decode(res)) as Map<String, dynamic>;
    final count = pages['page_count'];
    if (count is! int || count < 0 || count > maxServerPages) {
      throw const FormatException("The server's page count can't be right");
    }
    return pages;
  }

  Future<List<Map<String, dynamic>>> getContinueReading() async {
    final res = await _get(Uri.parse('$apiBase/reading/continue'));
    _assertOk(res);
    return ((await _decode(res)) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> search(String query) async {
    final uri = Uri.parse('$apiBase/search').replace(
      queryParameters: {'q': query},
    );
    final res = await _get(uri);
    _assertOk(res);
    final body = (await _decode(res)) as Map<String, dynamic>;
    return (body['results'] as List).cast<Map<String, dynamic>>();
  }

  // Throws if the server didn't take it, so the page can be queued and sent
  // later.
  Future<void> updateProgress(int issueId, {String? status, int? currentPage}) async {
    final body = <String, dynamic>{};
    if (status != null) body['status'] = status;
    if (currentPage != null) body['current_page'] = currentPage;
    final res = await _post(
          Uri.parse('$apiBase/progress/$issueId'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(requestTimeout);
    _assertOk(res);
  }

  /// Whether the server marked the issue.
  Future<bool> markRead(int issueId) => _mark(issueId, 'mark-read');

  /// Whether the server marked the issue.
  Future<bool> markUnread(int issueId) => _mark(issueId, 'mark-unread');

  Future<bool> _mark(int issueId, String action) async {
    try {
      final res = await _post(Uri.parse('$apiBase/progress/$issueId/$action'))
          .timeout(requestTimeout);
      _assertOk(res);
      return true;
    } catch (e) {
      ErrorLog.warn('server', "Couldn't mark issue $issueId as $action", e);
      return false;
    }
  }

  // No single-issue favourite/rating endpoint exists — reuse the bulk
  // endpoints with a one-element id list.
  Future<void> toggleFavorite(int issueId, bool favorite) async {
    final path = favorite ? 'favorite' : 'unfavorite';
    await _post(
      Uri.parse('$apiBase/progress/bulk/$path'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'issue_ids': [issueId]}),
    );
  }

  /// Adds an issue to the reading queue, or takes it out (v2.18 Item 3).
  Future<void> setQueued(int issueId, bool queued) async {
    final path = queued ? 'queue-reading' : 'unqueue-reading';
    await _post(
      Uri.parse('$apiBase/progress/bulk/$path'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'issue_ids': [issueId]}),
    );
  }

  Future<void> setRating(int issueId, int rating) async {
    await _post(
      Uri.parse('$apiBase/progress/bulk/rate'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'issue_ids': [issueId], 'rating': rating}),
    );
  }

  // Fetches the whole CBZ/CBR file for offline download (v2.5 Item 3).
  // Returns the file's bytes plus the real extension (from Content-Type, which
  // backend/routers/reader.py's download_issue() sets per the actual file —
  // ".cbz" or ".cbr") so the caller never mislabels a CBR download as a CBZ.
  // The file is handed over as it arrives: a large issue doesn't fit in memory
  // (BUG-066). The caller must read [bytes] to the end or cancel it.
  // It is never more than [maxDownloadBytes], nor more than the server said it
  // would send (v2.17 Item 5); the stream fails as soon as it is.
  Future<(Stream<List<int>> bytes, String extension)> downloadIssue(int issueId) async {
    if (!hasServer) throw const NoServerSet();
    final client = http.Client();
    try {
      final res = await client.send(http.Request(
          'GET', Uri.parse('$apiBase/issue/$issueId/download'))
        ..followRedirects = false);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final said = await _readCapped(res.stream, null, maxAnswerBytes,
            'The server sent too much');
        throw ApiException(res.statusCode, utf8.decode(said, allowMalformed: true));
      }
      final length = res.contentLength;
      if (length != null && length > maxDownloadBytes) {
        throw const FormatException('The comic is too large to download');
      }
      final contentType = res.headers['content-type'] ?? '';
      final ext = contentType.contains('cbr') ? '.cbr' : '.cbz';
      return (
        _closingAfter(res.stream, client,
            limit: math.min(length ?? maxDownloadBytes, maxDownloadBytes)),
        ext
      );
    } catch (_) {
      client.close();
      rethrow;
    }
  }

  Stream<List<int>> _closingAfter(Stream<List<int>> bytes, http.Client client,
      {required int limit}) async* {
    try {
      var total = 0;
      await for (final chunk in bytes) {
        total += chunk.length;
        if (total > limit) {
          throw const FormatException(
              'The server sent more than the comic it said it would');
        }
        yield chunk;
      }
    } finally {
      client.close();
    }
  }

  // Batch-reconciles offline-captured progress against the server
  // (v2.5 Item 3) — see backend/routers/sync.py for the conflict rule.
  Future<Map<String, dynamic>> syncProgress(Map<String, dynamic> payload) async {
    final res = await _post(
          Uri.parse('$apiBase/sync/progress'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(requestTimeout);
    _assertOk(res);
    return (await _decode(res)) as Map<String, dynamic>;
  }

  /// Which of the server's issues these files and ids are (v2.8 Item 4) — see
  /// backend/routers/match.py. At most 500 of the two together.
  Future<MatchReply> match({
    List<String> fingerprints = const [],
    List<int> issueIds = const [],
  }) async {
    final res = await _post(
          Uri.parse('$apiBase/match'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(
              {'fingerprints': fingerprints, 'issue_ids': issueIds}),
        )
        .timeout(requestTimeout);
    _assertOk(res);
    return MatchReply.fromJson((await _decode(res)) as Map<String, dynamic>);
  }

  Future<List<Map<String, dynamic>>> getPublishers() async {
    final res = await _get(Uri.parse('$apiBase/browse/publishers'));
    _assertOk(res);
    return ((await _decode(res)) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> getGenres() async {
    final res = await _get(Uri.parse('$apiBase/browse/genres'));
    _assertOk(res);
    return ((await _decode(res)) as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> getAdminStats() async {
    final res = await _get(Uri.parse('$apiBase/admin/stats'));
    _assertOk(res);
    return (await _decode(res)) as Map<String, dynamic>;
  }

  void _assertOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.statusCode, res.body);
    }
  }
}

/// A call made with no server set (v2.17 Item 6).
class NoServerSet implements Exception {
  const NoServerSet();

  @override
  String toString() => 'No server is set';
}

class ApiException implements Exception {
  final int statusCode;
  /// The start of what the server said, which goes into the log: an answer
  /// can be long, and isn't the app's own words (v2.17 Item 11).
  final String body;
  ApiException(this.statusCode, String body)
      : body = body.length > maxBody ? '${body.substring(0, maxBody)}…' : body;

  static const maxBody = 200;

  @override
  String toString() => 'ApiException($statusCode): $body';
}
