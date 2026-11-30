// Which server issue each matched device file is, as saved (v2.8 Item 5).
import 'package:digib00age/models/matched_issue.dart';
import 'package:digib00age/services/matched_links.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late MatchedLinks links;

  setUp(() async => links = MatchedLinks((await loadSettings()).prefs));

  test('a link is saved and found by issue and fingerprint', () async {
    links.put(const MatchedIssue(
      issueId: 7,
      fingerprint: 'moons',
      series: 'Paper Moons',
      number: '2',
      volume: 1,
      nextIssueId: 8,
      nextNumber: '3',
      nextChecked: true,
    ));

    final found = links.find(7)!;
    expect((found.fingerprint, found.series, found.number, found.volume),
        ('moons', 'Paper Moons', '2', 1));
    expect((found.nextIssueId, found.nextNumber, found.nextChecked),
        (8, '3', true));
    expect(links.forFingerprint('moons')!.issueId, 7);
    expect(links.all().keys, [7]);
    expect(links.find(8), isNull);
    expect(links.forFingerprint('other'), isNull);
  });

  test('what is not known yet stays unknown', () {
    links.put(const MatchedIssue(
        issueId: 7, fingerprint: 'moons', series: 'Paper Moons'));

    final found = links.find(7)!;
    expect((found.number, found.volume, found.nextIssueId, found.nextChecked),
        (null, null, null, false));
  });

  test('putting an issue again replaces its link', () {
    links.put(const MatchedIssue(issueId: 7, fingerprint: 'a', series: 'A'));
    links.put(const MatchedIssue(issueId: 8, fingerprint: 'b', series: 'B'));
    links.put(const MatchedIssue(issueId: 7, fingerprint: 'c', series: 'C'));

    expect(links.all().keys, unorderedEquals([7, 8]));
    expect(links.find(7)!.fingerprint, 'c');
    links.remove(7);
    expect(links.all().keys, [8]);
  });

  test('a change made elsewhere is seen, and a copy of all is its own',
      () async {
    final prefs = (await loadSettings()).prefs;
    final here = MatchedLinks(prefs), there = MatchedLinks(prefs);
    here.put(const MatchedIssue(issueId: 7, fingerprint: 'a', series: 'A'));
    expect(there.find(7), isNotNull);

    here.all().remove(7);
    expect(there.find(7), isNotNull);

    there.remove(7);
    expect(here.find(7), isNull);
  });

  test('new labels keep the volume and what follows', () {
    const link = MatchedIssue(
      issueId: 7,
      fingerprint: 'moons',
      series: 'Paper Moons',
      volume: 2,
      nextIssueId: 8,
      nextChecked: true,
    );

    final renamed = link.relabelled(series: 'Moons', number: '4');

    expect((renamed.series, renamed.number, renamed.volume), ('Moons', '4', 2));
    expect((renamed.fingerprint, renamed.nextIssueId, renamed.nextChecked),
        ('moons', 8, true));
  });
}
