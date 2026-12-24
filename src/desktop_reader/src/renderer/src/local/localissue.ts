// What the issue page of a comic on this PC says (v2.18 Item 6): its own ComicInfo.xml where it has one, otherwise its file
// name and page count. Plain functions, so they can be tested without a window.
import type { ComicInfo, LocalFile } from '../../../shared/types.ts';
import { sizeWords } from './localfiles.ts';

/** "Judge Dredd: The Cursed Earth #1", or what there is of it; null with no series or title. */
export function comicInfoTitle(info: ComicInfo): string | null {
  const parts = [info.series, info.title !== info.series ? info.title : null].filter((p): p is string => !!p);
  if (parts.length === 0) return null;
  const name = parts.join(': ');
  return info.number ? `${name} #${info.number}` : name;
}

/** The page's heading: what the file says it is, or the card's title. */
export const localIssueTitle = (file: LocalFile): string => (file.comicInfo && comicInfoTitle(file.comicInfo)) || file.title;

/** "English" for "en"; a code the PC has no name for is shown as it is. */
export function languageName(code: string | null): string | null {
  if (!code) return null;
  try {
    return new Intl.DisplayNames(['en-GB'], { type: 'language' }).of(code) ?? code;
  } catch {
    return code;
  }
}

/** "Rebellion · 2016 · English", from the file's ComicInfo. */
export function localIssueLine(info: ComicInfo | null): string {
  if (!info) return '';
  return [info.publisher, info.year === null ? null : String(info.year), languageName(info.language)].filter(Boolean).join(' · ');
}

/** The folder a file is in, as its location says it. */
export function folderOf(location: string): string {
  const at = Math.max(location.lastIndexOf('/'), location.lastIndexOf('\\'));
  return at > 0 ? location.slice(0, at) : location;
}

/** The ON THIS PC box's second line: "D:\Comics\Dredd · 61 MB · Device only". */
export function onThisPcLine(file: LocalFile, server: boolean): string {
  const standing = !server ? null : file.status === 'serverAndDevice' ? 'Server + Device' : file.status === 'deviceOnly' ? 'Device only' : file.status === 'notChecked' ? 'Not checked yet' : null;
  return [folderOf(file.location), sizeWords(file.size), standing].filter(Boolean).join(' · ');
}

/** The grey note under the buttons: favourites, ratings and the queue are the server's, and why they aren't here. */
export function serverOnlyNote(file: LocalFile, server: boolean): string {
  const kept = 'Favourites, ratings and the reading queue are kept on your server.';
  if (!server) return `${kept} No server is connected.`;
  if (file.status === 'serverAndDevice') return `${kept} It can't be reached right now, so this page shows what this PC knows.`;
  if (file.status === 'deviceOnly') return `${kept} This comic isn't in your server library.`;
  return `${kept} This comic hasn't been compared with your server library yet.`;
}

/** "Rated: Teen · 32 pages". */
export function ratedLine(file: LocalFile): string {
  const pages = file.pageCount ?? file.comicInfo?.pageCount ?? null;
  return `Rated: ${file.comicInfo?.ageRating ?? 'Unrated'}${pages ? ` · ${pages} pages` : ''}`;
}

/** What the Read button says, as on a server issue's page. */
export const localReadLabel = (file: LocalFile): string => (file.readState === 'read' ? 'Read Again' : file.readState === 'reading' ? 'Continue Reading' : 'Start Reading');
