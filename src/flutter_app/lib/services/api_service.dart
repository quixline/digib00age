import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/series.dart';
import '../models/issue.dart';
import '../models/custom_tab.dart';
import '../models/folder_entry.dart';
import '../models/server_details.dart';
import 'error_log.dart';

class ApiService {
  String baseUrl; // e.g. "http://192.168.1.10:9800"

  ApiService(this.baseUrl);

  // How long the calls that sync depends on wait for an answer. One send runs
  // at a time, so a request left hanging would hold up every later one.
  static const requestTimeout = Duration(seconds: 10);

  String get apiBase => '$baseUrl/api';

  String coverUrl(int issueId) => '$apiBase/cover/$issueId';
  String pageUrl(int issueId, int pageNumber) => '$apiBase/page/$issueId/$pageNumber';

  // Returns true if the server responds within 3 seconds.
  // Uses /api/ping rather than an /api/admin/* route — the admin routes sit
  // behind require_admin_auth, which requires a login once a password is set,
  // so a LAN client like the Flutter app would read as "offline" without one
  // even with a healthy server (BUG-019).
  Future<bool> checkConnection() async {
    try {
      final res = await http
          .get(Uri.parse('$apiBase/ping'))
          .timeout(const Duration(seconds: 3));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Whether the server answered, and the version it says it is (an older
  /// server says none). Used by the diagnostic report.
  Future<({bool reachable, String? version})> pingDetails() async {
    try {
      final res = await http
          .get(Uri.parse('$apiBase/ping'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return (reachable: false, version: null);
      final body = jsonDecode(res.body);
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
    try {
      final res = await http
          .get(Uri.parse('$apiBase/updates'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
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
    final res = await http.get(uri);
    _assertOk(res);
    final list = jsonDecode(res.body) as List;
    return list.map((e) => Series.fromJson(e as Map<String, dynamic>)).toList();
  }

  // Visible custom tabs (CUSTOM_TABS_SPEC.md) for the nav rail's Libraries
  // section, in creation order.
  Future<List<CustomTabInfo>> getNavConfig() async {
    final res = await http.get(Uri.parse('$apiBase/nav/config'));
    _assertOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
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
    final res = await http.get(uri);
    _assertOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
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
    final res = await http.get(Uri.parse('$apiBase/home/strips'));
    _assertOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['strips'] as List).cast<Map<String, dynamic>>();
  }

  /// A series; with [field] and [value], only its issues that match them.
  Future<Map<String, dynamic>> getSeriesDetail(int anchorId,
      {String? field, String? value}) async {
    final res = await http.get(Uri.parse('$apiBase/series/$anchorId').replace(
        queryParameters:
            field == null ? null : {'field': field, 'value': ?value}));
    _assertOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Issue> getIssue(int id) async {
    final res = await http
        .get(Uri.parse('$apiBase/issue/$id'))
        .timeout(requestTimeout);
    _assertOk(res);
    return Issue.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getPages(int issueId) async {
    final res = await http.get(Uri.parse('$apiBase/issue/$issueId/pages'));
    _assertOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> getContinueReading() async {
    final res = await http.get(Uri.parse('$apiBase/reading/continue'));
    _assertOk(res);
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> search(String query) async {
    final uri = Uri.parse('$apiBase/search').replace(
      queryParameters: {'q': query},
    );
    final res = await http.get(uri);
    _assertOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['results'] as List).cast<Map<String, dynamic>>();
  }

  // Throws if the server didn't take it, so the page can be queued and sent
  // later.
  Future<void> updateProgress(int issueId, {String? status, int? currentPage}) async {
    final body = <String, dynamic>{};
    if (status != null) body['status'] = status;
    if (currentPage != null) body['current_page'] = currentPage;
    final res = await http
        .post(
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
      final res = await http
          .post(Uri.parse('$apiBase/progress/$issueId/$action'))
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
    await http.post(
      Uri.parse('$apiBase/progress/bulk/$path'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'issue_ids': [issueId]}),
    );
  }

  Future<void> setRating(int issueId, int rating) async {
    await http.post(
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
  Future<(Stream<List<int>> bytes, String extension)> downloadIssue(int issueId) async {
    final client = http.Client();
    try {
      final res = await client.send(
          http.Request('GET', Uri.parse('$apiBase/issue/$issueId/download')));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw ApiException(res.statusCode, await res.stream.bytesToString());
      }
      final contentType = res.headers['content-type'] ?? '';
      final ext = contentType.contains('cbr') ? '.cbr' : '.cbz';
      return (_closingAfter(res.stream, client), ext);
    } catch (_) {
      client.close();
      rethrow;
    }
  }

  Stream<List<int>> _closingAfter(Stream<List<int>> bytes, http.Client client) async* {
    try {
      await for (final chunk in bytes) {
        yield chunk;
      }
    } finally {
      client.close();
    }
  }

  // Batch-reconciles offline-captured progress against the server
  // (v2.5 Item 3) — see backend/routers/sync.py for the conflict rule.
  Future<Map<String, dynamic>> syncProgress(Map<String, dynamic> payload) async {
    final res = await http
        .post(
          Uri.parse('$apiBase/sync/progress'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(requestTimeout);
    _assertOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Which of the server's issues these files and ids are (v2.8 Item 4) — see
  /// backend/routers/match.py. At most 500 of the two together.
  Future<MatchReply> match({
    List<String> fingerprints = const [],
    List<int> issueIds = const [],
  }) async {
    final res = await http
        .post(
          Uri.parse('$apiBase/match'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(
              {'fingerprints': fingerprints, 'issue_ids': issueIds}),
        )
        .timeout(requestTimeout);
    _assertOk(res);
    return MatchReply.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<List<Map<String, dynamic>>> getPublishers() async {
    final res = await http.get(Uri.parse('$apiBase/browse/publishers'));
    _assertOk(res);
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> getGenres() async {
    final res = await http.get(Uri.parse('$apiBase/browse/genres'));
    _assertOk(res);
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> getAdminStats() async {
    final res = await http.get(Uri.parse('$apiBase/admin/stats'));
    _assertOk(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  void _assertOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.statusCode, res.body);
    }
  }
}

class ApiException implements Exception {
  final int statusCode;
  final String body;
  ApiException(this.statusCode, this.body);

  @override
  String toString() => 'ApiException($statusCode): $body';
}
