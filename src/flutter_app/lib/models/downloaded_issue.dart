import 'package:path/path.dart' as p;

import '../services/issue_check.dart';
import 'held_issue.dart';
import 'issue.dart';

class DownloadedIssue implements HeldIssue {
  @override
  final int issueId;
  @override
  final String series;
  @override
  final String? number;
  final String? title;
  final String localFilePath;
  final int pageCount;
  final DateTime downloadedAt;
  // The server no longer has this issue: progress isn't sent while this is set.
  final bool notOnServer;
  // The server's issue with this id now looks like another comic.
  final bool otherComic;
  // As the server last described it; absent on older downloads. The page count
  // is the server's own, which can differ from [pageCount].
  @override
  final int? volume;
  final int? serverPageCount;
  @override
  final int? nextIssueId;
  @override
  final String? nextNumber;
  @override
  final bool nextChecked;

  DownloadedIssue({
    required this.issueId,
    required this.series,
    this.number,
    this.title,
    required this.localFilePath,
    required this.pageCount,
    required this.downloadedAt,
    this.notOnServer = false,
    this.otherComic = false,
    this.volume,
    this.serverPageCount,
    this.nextIssueId,
    this.nextNumber,
    this.nextChecked = false,
  });

  /// Whether the server had this comic when last asked.
  bool get isOnServer => !notOnServer && !otherComic;

  /// The name shown for this download's file: "Series Number.cbz", without the
  /// characters a file name can't hold. The app's own copy is named by the
  /// issue's id.
  String get fileName => '$_label${p.extension(localFilePath)}';

  /// The name to give the file if it is moved out of the app. It keeps its
  /// kind, a CBR staying a CBR (v2.9 Item 5); anything else was a download that
  /// opens as a zip. A name starting with a dot would be hidden.
  String get movedName {
    final name = _label.replaceFirst(RegExp(r'^[. ]+'), '');
    final kind = p.extension(localFilePath).toLowerCase() == '.cbr'
        ? '.cbr'
        : '.cbz';
    return '${name.isEmpty ? 'Comic' : name}$kind';
  }

  String get _label => [series, ?number]
      .join(' ')
      .replaceAll(':', ' -')
      .replaceAll(RegExp(r'[\\/*?"<>|]'), '-')
      .replaceAll(RegExp(' {2,}'), ' ')
      .trim();

  DownloadedIssue withNotOnServer(bool value) =>
      _marked(notOnServer: value, otherComic: otherComic);

  /// This record once the server's issue with its id is another comic, which
  /// isn't the same as the issue being missing.
  DownloadedIssue withOtherComic() =>
      _marked(notOnServer: false, otherComic: true);

  DownloadedIssue _marked(
          {required bool notOnServer, required bool otherComic}) =>
      DownloadedIssue(
        issueId: issueId,
        series: series,
        number: number,
        title: title,
        localFilePath: localFilePath,
        pageCount: pageCount,
        downloadedAt: downloadedAt,
        notOnServer: notOnServer,
        otherComic: otherComic,
        volume: volume,
        serverPageCount: serverPageCount,
        nextIssueId: nextIssueId,
        nextNumber: nextNumber,
        nextChecked: nextChecked,
      );

  @override
  DownloadedIssue withNext(int? id, String? number, {bool checked = true}) =>
      DownloadedIssue(
        issueId: issueId,
        series: series,
        number: this.number,
        title: title,
        localFilePath: localFilePath,
        pageCount: pageCount,
        downloadedAt: downloadedAt,
        notOnServer: notOnServer,
        otherComic: otherComic,
        volume: volume,
        serverPageCount: serverPageCount,
        nextIssueId: id,
        nextNumber: number,
        nextChecked: checked,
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
        nextIssueId: nextIssueId,
        nextNumber: nextNumber,
        nextChecked: nextChecked,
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
        if (otherComic) 'otherComic': true,
        'volume': ?volume,
        'serverPageCount': ?serverPageCount,
        'nextIssueId': ?nextIssueId,
        'nextNumber': ?nextNumber,
        if (nextChecked) 'nextChecked': true,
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
        otherComic: j['otherComic'] as bool? ?? false,
        volume: j['volume'] as int?,
        serverPageCount: j['serverPageCount'] as int?,
        nextIssueId: j['nextIssueId'] as int?,
        nextNumber: j['nextNumber'] as String?,
        nextChecked: j['nextChecked'] as bool? ?? false,
      );
}
