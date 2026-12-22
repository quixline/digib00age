// What a file that can't be read is told, wherever it turns up: the card, the
// side panel, the reader and a failed download (v2.9 Item 5). One place, so the
// same sentence is said everywhere. The words were approved from a mock-up.
import 'archive_listing.dart';

class UnreadableWording {
  const UnreadableWording(this.short, this.sentence, [this.hint]);

  /// For a card, a row and the title of the notice.
  final String short;

  /// The whole reason.
  final String sentence;

  /// What can be done about it, said only where conversion can fix it.
  final String? hint;

  /// The sentence and then the hint, as one piece of text.
  String get full => hint == null ? sentence : '$sentence $hint';
}

const _convert = 'Convert it to CBZ on your server with Convert Archives.';

const _wording = {
  UnreadableReason.notSupported: UnreadableWording(
    "Can't be read",
    "This file isn't a kind of comic archive the app can read.",
  ),
  UnreadableReason.damaged: UnreadableWording(
    'Damaged or incomplete',
    "This file looks damaged or cut short, so the app can't read it.",
  ),
  UnreadableReason.passwordProtected: UnreadableWording(
    'Password-protected',
    "This comic is locked with a password, which the app can't use.",
  ),
  UnreadableReason.multiPart: UnreadableWording(
    'Part of a split set',
    'This is one part of a comic split across several files. The app can\'t '
        'read split files.',
  ),
  UnreadableReason.solidRar4: UnreadableWording(
    'Old RAR format',
    "This CBR uses an old kind of RAR (solid RAR4) that can't be opened a page "
        'at a time.',
    _convert,
  ),
  UnreadableReason.noChecksums: UnreadableWording(
    'No page checksums',
    'This CBR was made without the page checksums (CRC-32) the app needs to '
        'tell comics apart.',
    _convert,
  ),
  UnreadableReason.tooLarge: UnreadableWording(
    'Too large',
    'This comic has a page too large to open, or would need more than 4 GB of '
        'space while it is read.',
  ),
};

UnreadableWording wordingFor(UnreadableReason reason) => _wording[reason]!;

/// What is said when a download fails. A comic the app can't read says why, and
/// that it wasn't kept; any other failure is told as it always was.
String downloadFailure(Object error) => error is ArchiveUnreadable
    ? "Couldn't download this comic. ${wordingFor(error.reason).full}"
    : 'Download failed: $error';
