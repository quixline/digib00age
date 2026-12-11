// What a comic that can't be read is told, wherever it turns up: a card, the details panel and the dialog that
// opening one shows. One place, so the same sentence is said everywhere. The words are the mobile app's
// (unreadable_wording.dart), which were approved from a mock-up; "the app" stays as it is there.
import type { UnreadableReason } from '../archive/archive-kind.ts';

/** Why a listed file can't be read: a reason the archive reader gives, or a RAR (a `.cbr`) the app can't open yet. */
export type Unreadable = UnreadableReason | 'rarYet';

export interface UnreadableWording {
  /** For a card, a row and the title of a notice. */
  short: string;
  /** The whole reason. */
  sentence: string;
  /** What can be done about it, only where conversion can fix it. */
  hint?: string;
}

const CONVERT = 'Convert it to CBZ on your server with Convert Archives.';

const WORDING: Record<Unreadable, UnreadableWording> = {
  rarYet: {
    short: "Can't be opened yet",
    sentence: '.cbr comics are listed, but reading them is not supported yet. It is kept in your list and will open once support arrives.',
  },
  notSupported: { short: "Can't be read", sentence: "This file isn't a kind of comic archive the app can read." },
  damaged: { short: 'Damaged or incomplete', sentence: "This file looks damaged or cut short, so the app can't read it." },
  passwordProtected: { short: 'Password-protected', sentence: "This comic is locked with a password, which the app can't use." },
  multiPart: {
    short: 'Part of a split set',
    sentence: "This is one part of a comic split across several files. The app can't read split files.",
  },
  solidRar4: {
    short: 'Old RAR format',
    sentence: "This CBR uses an old kind of RAR (solid RAR4) that can't be opened a page at a time.",
    hint: CONVERT,
  },
  noChecksums: {
    short: 'No page checksums',
    sentence: 'This CBR was made without the page checksums (CRC-32) the app needs to tell comics apart.',
    hint: CONVERT,
  },
};

export function wordingFor(reason: Unreadable): UnreadableWording {
  return WORDING[reason];
}

/** The sentence and then the hint, as one piece of text. */
export function fullWording(reason: Unreadable): string {
  const { sentence, hint } = WORDING[reason];
  return hint ? `${sentence} ${hint}` : sentence;
}
