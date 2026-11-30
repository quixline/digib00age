// What the reader can offer after a downloaded issue when the server can't be
// asked, worked out from what is saved on the device.
import '../models/held_issue.dart';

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
  final HeldIssue? later;
  const NotDownloaded(this.number, this.later);
}

/// The order of issues within a series, as the server orders them: numbered
/// issues by value, then the rest by id.
int compareIssues(HeldIssue a, HeldIssue b) {
  int rank(HeldIssue d) => double.tryParse(d.number ?? '') != null ? 0 : 1;
  final ra = rank(a), rb = rank(b);
  if (ra != rb) return ra.compareTo(rb);
  if (ra == 0) {
    final cmp = double.parse(a.number!).compareTo(double.parse(b.number!));
    if (cmp != 0) return cmp;
  }
  return a.issueId.compareTo(b.issueId);
}

/// [all] are the copies on this device, [current] among them or not.
NextStep nextFromCopies(HeldIssue current, List<HeldIssue> all) {
  // The copies that follow this one, nearest first.
  List<HeldIssue> after(bool Function(HeldIssue) sameSeries) => all
      .where((d) => sameSeries(d) && compareIssues(d, current) > 0)
      .toList()
    ..sort(compareIssues);

  OfferIssue offer(HeldIssue d) =>
      OfferIssue(d.issueId, d.series, d.number);

  // What follows isn't known: the next copy of the series is the best that can
  // be said.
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
