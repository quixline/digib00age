import '../models/downloaded_issue.dart';
import '../models/held_issue.dart';
import '../models/issue.dart';
import '../models/server_details.dart';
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

IssueChange compareWithServer(DownloadedIssue download, Issue server) =>
    compareLabels(download,
        series: server.series,
        number: server.number,
        pageCount: server.pageCount);

/// The same comparison, from what the server says the issue is called and how
/// many pages it has.
IssueChange compareLabels(
  DownloadedIssue download, {
  required String series,
  String? number,
  int? pageCount,
}) {
  final names = series != download.series || number != download.number;
  // Compared with the count the server gave before, because the server and the
  // device count a file's pages differently. An older download has no such
  // count, and its own is only trusted together with a name difference.
  final stored = download.serverPageCount;
  final pages =
      pageCount != null && pageCount != (stored ?? download.pageCount);

  if (names) return pages ? IssueChange.differentComic : IssueChange.labels;
  return pages && stored != null ? IssueChange.pages : IssueChange.none;
}

/// Whether what the server says under this download's id is about another comic.
bool isAnotherComic(DownloadedIssue download, ServerDetails server) =>
    compareLabels(download,
        series: server.series,
        number: server.number,
        pageCount: server.pageCount) ==
    IssueChange.differentComic;

/// [copy] with what follows it, taken from the server's [server] issue. The
/// next issue is asked for its number; if that fails, what was already known is
/// kept only if it is about the same issue.
Future<T> withNextFrom<T extends HeldIssue>(
    ApiService api, T copy, Issue server) async {
  T noted(int? id, String? number, {bool checked = true}) =>
      copy.withNext(id, number, checked: checked) as T;
  final nextId = server.nextIssueId;
  if (nextId == null) return noted(null, null);
  try {
    return noted(nextId, (await api.getIssue(nextId)).number);
  } catch (_) {
    return copy.nextIssueId == nextId
        ? copy
        : noted(null, null, checked: false);
  }
}
