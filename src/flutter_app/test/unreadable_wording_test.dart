// What a file that can't be read is told (v2.9 Item 5). The words were approved
// from a mock-up on 2026-12-01; this pins them.
import 'package:digib00age/services/archive_listing.dart';
import 'package:digib00age/services/unreadable_wording.dart';
import 'package:flutter_test/flutter_test.dart';

const _convert = 'Convert it to CBZ on your server with Convert Archives.';

void main() {
  test('every reason has the approved short line, sentence and hint', () {
    final expected = {
      UnreadableReason.passwordProtected: (
        'Password-protected',
        "This comic is locked with a password, which the app can't use.",
        null,
      ),
      UnreadableReason.damaged: (
        'Damaged or incomplete',
        "This file looks damaged or cut short, so the app can't read it.",
        null,
      ),
      UnreadableReason.multiPart: (
        'Part of a split set',
        'This is one part of a comic split across several files. The app '
            "can't read split files.",
        null,
      ),
      UnreadableReason.solidRar4: (
        'Old RAR format',
        "This CBR uses an old kind of RAR (solid RAR4) that can't be opened a "
            'page at a time.',
        _convert,
      ),
      UnreadableReason.noChecksums: (
        'No page checksums',
        'This CBR was made without the page checksums (CRC-32) the app needs '
            'to tell comics apart.',
        _convert,
      ),
      // v2.17 Item 1: not from the mock-up; the desktop's words, for Tez's look.
      UnreadableReason.tooLarge: (
        'Too large',
        'This comic has a page too large to open, or would need more than 4 GB '
            'of space while it is read.',
        null,
      ),
      UnreadableReason.notSupported: (
        "Can't be read",
        "This file isn't a kind of comic archive the app can read.",
        null,
      ),
    };
    expect(expected.keys.toSet(), UnreadableReason.values.toSet());
    for (final MapEntry(key: reason, value: words) in expected.entries) {
      final wording = wordingFor(reason);
      expect((wording.short, wording.sentence, wording.hint), words,
          reason: reason.name);
    }
  });

  test('only the reasons conversion can fix carry the hint', () {
    expect(
        [
          for (final r in UnreadableReason.values)
            if (wordingFor(r).hint != null) r,
        ],
        [UnreadableReason.solidRar4, UnreadableReason.noChecksums]);
  });

  test('no two reasons share a short line, and none says "yet"', () {
    final shorts = [for (final r in UnreadableReason.values) wordingFor(r).short];
    expect(shorts.toSet(), hasLength(shorts.length));
    for (final r in UnreadableReason.values) {
      final w = wordingFor(r);
      for (final words in [w.short, w.sentence, w.hint ?? '']) {
        expect(words.toLowerCase(), isNot(contains('yet')), reason: r.name);
        expect(words.toLowerCase(), isNot(contains('support is coming')));
      }
    }
  });

  test('the sentence and the hint read as one paragraph where there is a hint',
      () {
    expect(wordingFor(UnreadableReason.solidRar4).full,
        "This CBR uses an old kind of RAR (solid RAR4) that can't be opened a "
        'page at a time. $_convert');
    expect(wordingFor(UnreadableReason.passwordProtected).full,
        wordingFor(UnreadableReason.passwordProtected).sentence);
  });

  group('what a failed download says', () {
    test('a file the app can not read says why, and that nothing was kept', () {
      expect(
          downloadFailure(ArchiveUnreadable(UnreadableReason.passwordProtected)),
          "Couldn't download this comic. This comic is locked with a "
          "password, which the app can't use.");
    });

    test('a reason with a hint carries it', () {
      expect(
          downloadFailure(ArchiveUnreadable(UnreadableReason.solidRar4)),
          "Couldn't download this comic. This CBR uses an old kind of RAR "
          "(solid RAR4) that can't be opened a page at a time. $_convert");
    });

    test('anything else is said as it always was', () {
      expect(downloadFailure(Exception('no space')),
          'Download failed: Exception: no space');
    });
  });
}
