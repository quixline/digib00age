// Update notices (v2.14 Item 13): the app asks its own server what the newest version is, and compares it with its own.
// The server answers from the release list it already keeps, so the app never contacts GitHub itself. Shared so the
// Desktop Reader's wording and rules live in one place.

export const RELEASES_PAGE = 'https://github.com/quixline/digib00age/releases';

export interface Told {
  version: string;
  url: string;
}

export interface UpdatesAnswer {
  server: Told | null;
  android: Told | null;
  desktop_reader: Told | null;
}

export type UpdateOutcome =
  | { kind: 'newer'; version: string; url: string }
  | { kind: 'current'; version: string }
  | { kind: 'unknown' };

/** [major, minor, patch] from "1.2.0", or null if it isn't a plain version. */
export function parseVersion(text: string): [number, number, number] | null {
  const m = /^(\d+)\.(\d+)\.(\d+)$/.exec(text.trim());
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
}

/** Negative if a is older than b, 0 if equal, positive if newer. Null if either isn't a version. */
export function compareVersions(a: string, b: string): number | null {
  const x = parseVersion(a);
  const y = parseVersion(b);
  if (!x || !y) return null;
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] - y[i];
  return 0;
}

/** Whether what the server told about [part] is newer than [mine]. Anything unusable is "unknown", never an error. */
export function judge(told: Told | null | undefined, mine: string): UpdateOutcome {
  if (!told || typeof told.version !== 'string' || typeof told.url !== 'string') return { kind: 'unknown' };
  const order = compareVersions(told.version, mine);
  if (order === null) return { kind: 'unknown' };
  return order > 0 ? { kind: 'newer', version: told.version, url: told.url } : { kind: 'current', version: told.version };
}

/** The release page is only ever opened if it is GitHub's: the address came from a server, so it isn't trusted blindly. */
export function safeReleaseUrl(url: string): string {
  return /^https:\/\/github\.com\/quixline\/digib00age\/releases(\/|$)/.test(url) ? url : RELEASES_PAGE;
}
