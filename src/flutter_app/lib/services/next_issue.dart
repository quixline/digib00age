// What the reader can offer after a downloaded issue when the server can't be
// asked, worked out from what is saved on the device.
import '../models/downloaded_issue.dart';

sealed class NextStep {
  const NextStep();
}

/// Nothing to offer.
class NoNext extends NextStep {
  const NoNext();
}

/// An issue that can be opened.
class OfferIssue extends NextStep {
  final int issueId;
  final String series;
  final String? number;
  const OfferIssue(this.issueId, this.series, this.number);
}

/// The next issue isn't on this device. [later] is the next one that is.
class NotDownloaded extends NextStep {
  final String? number;
  final DownloadedIssue? later;
  const NotDownloaded(this.number, this.later);
}

/// The order of downloads within a series, as the server orders them: numbered
/// issues by value, then the rest by id.
int compareDownloaded(DownloadedIssue a, DownloadedIssue b) {
  int rank(DownloadedIssue d) => double.tryParse(d.number ?? '') != null ? 0 : 1;
  final ra = rank(a), rb = rank(b);
  if (ra != rb) return ra.compareTo(rb);
  if (ra == 0) {
    final cmp = double.parse(a.number!).compareTo(double.parse(b.number!));
    if (cmp != 0) return cmp;
  }
  return a.issueId.compareTo(b.issueId);
}

NextStep nextFromDownloads(
    DownloadedIssue current, List<DownloadedIssue> all) {
  // The downloads that follow this one, nearest first.
  List<DownloadedIssue> after(bool Function(DownloadedIssue) sameSeries) =>
      all
          .where((d) => sameSeries(d) && compareDownloaded(d, current) > 0)
          .toList()
        ..sort(compareDownloaded);

  OfferIssue offer(DownloadedIssue d) =>
      OfferIssue(d.issueId, d.series, d.number);

  // Never connected since it was downloaded: the next download is the best
  // that can be said.
  if (!current.nextChecked) {
    final following = after((d) => d.series == current.series);
    return following.isEmpty ? const NoNext() : offer(following.first);
  }

  final nextId = current.nextIssueId;
  if (nextId == null) return const NoNext();
  for (final d in all) {
    if (d.issueId == nextId) return offer(d);
  }
  final later = after((d) =>
      d.series == current.series &&
      d.volume == current.volume &&
      // The button that opens it names its number.
      d.number != null);
  return NotDownloaded(current.nextNumber, later.firstOrNull);
}
