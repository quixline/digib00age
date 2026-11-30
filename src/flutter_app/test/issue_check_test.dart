// Is the issue on the server still the comic that was downloaded? (v2.7 Item 4)
import 'package:digib00age/models/downloaded_issue.dart';
import 'package:digib00age/services/issue_check.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

DownloadedIssue download({
  String series = 'The Foundry',
  String? number = '1',
  int pageCount = 3,
  int? serverPageCount = 3,
  bool notOnServer = false,
}) =>
    DownloadedIssue(
      issueId: 7,
      series: series,
      number: number,
      localFilePath: '/nowhere/7.cbz',
      pageCount: pageCount,
      downloadedAt: DateTime.utc(2026),
      serverPageCount: serverPageCount,
      notOnServer: notOnServer,
    );

void main() {
  test('nothing differs', () {
    expect(compareWithServer(download(), serverIssue(7)), IssueChange.none);
  });

  test("the server's count is compared with the stored one, not the device's", () {
    expect(compareWithServer(download(pageCount: 5), serverIssue(7)),
        IssueChange.none);
  });

  for (final (what, server) in [
    ('series', serverIssue(7, series: 'Other')),
    ('number', serverIssue(7, number: '2')),
    ('removed number', serverIssue(7, number: null)),
  ]) {
    test('a different $what only is a label change', () {
      expect(compareWithServer(download(), server), IssueChange.labels);
    });
  }

  test('a different page count only', () {
    expect(compareWithServer(download(), serverIssue(7, pageCount: 4)),
        IssueChange.pages);
  });

  test('both differ: possibly a different comic', () {
    expect(
        compareWithServer(
            download(), serverIssue(7, series: 'Other', pageCount: 4)),
        IssueChange.differentComic);
  });

  test('a title or volume change is not a difference', () {
    expect(compareWithServer(download(), serverIssue(7, title: 'New', volume: 2)),
        IssueChange.none);
  });

  test('a server without a page count never differs on pages', () {
    expect(
        compareWithServer(
            download(), serverIssue(7, series: 'Other', pageCount: null)),
        IssueChange.labels);
  });

  test('an older download with only a different count is unchanged', () {
    expect(
        compareWithServer(
            download(serverPageCount: null), serverIssue(7, pageCount: 4)),
        IssueChange.none);
  });

  test('an older download with a different name and count may be another comic', () {
    expect(
        compareWithServer(download(serverPageCount: null),
            serverIssue(7, series: 'Other', pageCount: 4)),
        IssueChange.differentComic);
  });

  test('an older download with a different name and the same count', () {
    expect(
        compareWithServer(
            download(serverPageCount: null), serverIssue(7, series: 'Other')),
        IssueChange.labels);
  });

  test("updating takes the server's labels and clears not on server", () {
    final updated = download(notOnServer: true).updatedFrom(
        serverIssue(7, series: 'Renamed', number: null, title: 'T', volume: 2),
        IssueChange.labels);

    expect((updated.series, updated.number, updated.title, updated.volume),
        ('Renamed', null, 'T', 2));
    expect(updated.notOnServer, isFalse);
    expect(updated.localFilePath, '/nowhere/7.cbz');
    expect(updated.pageCount, 3);
  });

  test('an older download stores the server count', () {
    final updated = download(serverPageCount: null)
        .updatedFrom(serverIssue(7, pageCount: 4), IssueChange.none);

    expect(updated.serverPageCount, 4);
  });

  test('a pages change keeps the stored count', () {
    final updated =
        download().updatedFrom(serverIssue(7, pageCount: 4), IssueChange.pages);

    expect(updated.serverPageCount, 3);
  });

  test('labels alone can be compared', () {
    IssueChange compare({String series = 'The Foundry', int? pages = 3}) =>
        compareLabels(download(),
            series: series, number: '1', pageCount: pages);

    expect(compare(), IssueChange.none);
    expect(compare(series: 'Other'), IssueChange.labels);
    expect(compare(series: 'Other', pages: 4), IssueChange.differentComic);
  });

  test('being another comic takes the place of being missing', () {
    final other = download(notOnServer: true).withOtherComic();

    expect((other.otherComic, other.notOnServer, other.isOnServer),
        (true, false, false));
    expect(download().isOnServer, isTrue);
    expect(download(notOnServer: true).isOnServer, isFalse);
  });

  test('another comic is remembered until the issue matches again', () {
    final other = download().withOtherComic();

    expect(DownloadedIssue.fromJson(other.toJson()).otherComic, isTrue);
    expect(other.withNext(8, '2').otherComic, isTrue);
    expect(other.withNotOnServer(true).otherComic, isTrue);
    expect(other.updatedFrom(serverIssue(7), IssueChange.none).otherComic,
        isFalse);
  });

  test('older records still load, and are stored as before', () {
    final saved = download().toJson();

    expect(saved.containsKey('otherComic'), isFalse);
    expect(DownloadedIssue.fromJson(saved).otherComic, isFalse);
  });

  test('the new fields survive being saved', () {
    final saved = DownloadedIssue.fromJson(download()
        .updatedFrom(serverIssue(7, volume: 2), IssueChange.none)
        .toJson());

    expect((saved.volume, saved.serverPageCount), (2, 3));
  });
}
