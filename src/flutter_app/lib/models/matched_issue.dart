// A file on this device that is a server issue (v2.8 Item 5), told by its page
// fingerprint. While this is held, the issue's sync record is the file's place.
import 'held_issue.dart';

class MatchedIssue implements HeldIssue {
  const MatchedIssue({
    required this.issueId,
    required this.fingerprint,
    required this.series,
    this.number,
    this.volume,
    this.nextIssueId,
    this.nextNumber,
    this.nextChecked = false,
  });

  @override
  final int issueId;

  /// See LocalCbzService.fingerprint.
  final String fingerprint;
  @override
  final String series;
  @override
  final String? number;
  @override
  final int? volume;
  @override
  final int? nextIssueId;
  @override
  final String? nextNumber;
  @override
  final bool nextChecked;

  /// This link with the server's present labels. A [volume] not given is kept.
  MatchedIssue relabelled(
          {required String series, String? number, int? volume}) =>
      MatchedIssue(
        issueId: issueId,
        fingerprint: fingerprint,
        series: series,
        number: number,
        volume: volume ?? this.volume,
        nextIssueId: nextIssueId,
        nextNumber: nextNumber,
        nextChecked: nextChecked,
      );

  @override
  MatchedIssue withNext(int? id, String? number, {bool checked = true}) =>
      MatchedIssue(
        issueId: issueId,
        fingerprint: fingerprint,
        series: series,
        number: this.number,
        volume: volume,
        nextIssueId: id,
        nextNumber: number,
        nextChecked: checked,
      );

  Map<String, dynamic> toJson() => {
        'issueId': issueId,
        'fingerprint': fingerprint,
        'series': series,
        'number': ?number,
        'volume': ?volume,
        'nextIssueId': ?nextIssueId,
        'nextNumber': ?nextNumber,
        if (nextChecked) 'nextChecked': true,
      };

  factory MatchedIssue.fromJson(Map<String, dynamic> j) => MatchedIssue(
        issueId: j['issueId'] as int,
        fingerprint: j['fingerprint'] as String,
        series: j['series'] as String,
        number: j['number'] as String?,
        volume: j['volume'] as int?,
        nextIssueId: j['nextIssueId'] as int?,
        nextNumber: j['nextNumber'] as String?,
        nextChecked: j['nextChecked'] as bool? ?? false,
      );
}
