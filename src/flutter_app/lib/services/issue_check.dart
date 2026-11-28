import '../models/downloaded_issue.dart';
import '../models/issue.dart';
import 'api_service.dart';

/// How the server's issue differs from the one that was downloaded.
enum IssueChange {
  none,

  /// Series name or number only: the saved labels are simply updated.
  labels,

  /// Page count only: the server's copy has changed.
  pages,

  /// Both: the id may now belong to another comic (a rebuilt server database
  /// reuses ids), so no progress goes either way.
  differentComic,
}

IssueChange compareWithServer(DownloadedIssue download, Issue server) {
  final names =
      server.series != download.series || server.number != download.number;
  // Compared with the count the server gave before, because the server and the
  // device count a file's pages differently. An older download has no such
  // count, and its own is only trusted together with a name difference.
  final stored = download.serverPageCount;
  final pages = server.pageCount != null &&
      server.pageCount != (stored ?? download.pageCount);

  if (names) return pages ? IssueChange.differentComic : IssueChange.labels;
  return pages && stored != null ? IssueChange.pages : IssueChange.none;
}

/// [download] with what follows it, taken from the server's [server] issue. The
/// next issue is asked for its number; if that fails, what was already known is
/// kept only if it is about the same issue.
Future<DownloadedIssue> withNextFrom(
    ApiService api, DownloadedIssue download, Issue server) async {
  final nextId = server.nextIssueId;
  if (nextId == null) return download.withNext(null, null);
  try {
    return download.withNext(nextId, (await api.getIssue(nextId)).number);
  } catch (_) {
    return download.nextIssueId == nextId
        ? download
        : download.withNext(null, null, checked: false);
  }
}
