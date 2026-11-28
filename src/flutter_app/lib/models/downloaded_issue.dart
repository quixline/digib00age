import '../services/issue_check.dart';
import 'issue.dart';

class DownloadedIssue {
  final int issueId;
  final String series;
  final String? number;
  final String? title;
  final String localFilePath;
  final int pageCount;
  final DateTime downloadedAt;
  // The server no longer has this issue: progress isn't sent while this is set.
  final bool notOnServer;
  // As the server last described it; absent on older downloads. The page count
  // is the server's own, which can differ from [pageCount].
  final int? volume;
  final int? serverPageCount;

  DownloadedIssue({
    required this.issueId,
    required this.series,
    this.number,
    this.title,
    required this.localFilePath,
    required this.pageCount,
    required this.downloadedAt,
    this.notOnServer = false,
    this.volume,
    this.serverPageCount,
  });

  DownloadedIssue withNotOnServer(bool value) => DownloadedIssue(
        issueId: issueId,
        series: series,
        number: number,
        title: title,
        localFilePath: localFilePath,
        pageCount: pageCount,
        downloadedAt: downloadedAt,
        notOnServer: value,
        volume: volume,
        serverPageCount: serverPageCount,
      );

  /// This record brought up to date with the server's issue. Not used when it
  /// may be a different comic. A changed page count is left as it was, so it
  /// goes on being reported until the issue is downloaded again.
  DownloadedIssue updatedFrom(Issue server, IssueChange change) =>
      DownloadedIssue(
        issueId: issueId,
        series: server.series,
        number: server.number,
        title: server.title,
        localFilePath: localFilePath,
        pageCount: pageCount,
        downloadedAt: downloadedAt,
        volume: server.volume,
        serverPageCount: change == IssueChange.pages
            ? serverPageCount
            : server.pageCount ?? serverPageCount,
      );

  Map<String, dynamic> toJson() => {
        'issueId': issueId,
        'series': series,
        'number': number,
        'title': title,
        'localFilePath': localFilePath,
        'pageCount': pageCount,
        'downloadedAt': downloadedAt.toIso8601String(),
        // Left out unless set, so the stored format of older entries holds.
        if (notOnServer) 'notOnServer': true,
        'volume': ?volume,
        'serverPageCount': ?serverPageCount,
      };

  factory DownloadedIssue.fromJson(Map<String, dynamic> j) => DownloadedIssue(
        issueId: j['issueId'] as int,
        series: j['series'] as String,
        number: j['number'] as String?,
        title: j['title'] as String?,
        localFilePath: j['localFilePath'] as String,
        pageCount: j['pageCount'] as int,
        downloadedAt: DateTime.parse(j['downloadedAt'] as String),
        notOnServer: j['notOnServer'] as bool? ?? false,
        volume: j['volume'] as int?,
        serverPageCount: j['serverPageCount'] as int?,
      );
}
