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

  DownloadedIssue({
    required this.issueId,
    required this.series,
    this.number,
    this.title,
    required this.localFilePath,
    required this.pageCount,
    required this.downloadedAt,
    this.notOnServer = false,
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
      );
}
