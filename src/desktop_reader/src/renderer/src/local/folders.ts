// The words Manage folders and the drop overlay use, kept apart from the screens so they can be tested.
import type { AddFilesResult, AddFolderResult, DropResult, LocalFolder } from '../../../shared/types.ts';

const count = (n: number, one: string, many: string): string => `${n.toLocaleString('en-GB')} ${n === 1 ? one : many}`;

/** "just now", "2 minutes ago" — when a folder was last listed. */
export function checkedAgo(at: number, now: number): string {
  const seconds = Math.max(0, Math.round((now - at) / 1000));
  if (seconds < 45) return 'just now';
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return minutes <= 1 ? 'a minute ago' : `${minutes} minutes ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return hours === 1 ? 'an hour ago' : `${hours} hours ago`;
  const days = Math.round(hours / 24);
  return days === 1 ? 'a day ago' : `${days} days ago`;
}

/** The second line of a folder's row (board 11). */
export function folderLine(folder: LocalFolder, now: number): string {
  if (folder.scanning) return `Scanning… ${count(folder.found, 'comic', 'comics')} found so far`;
  if (!folder.reachable) return "Can't be reached. Is the drive connected?";
  if (folder.checkedAt === null) return `${count(folder.fileCount, 'comic', 'comics')} · waiting to be checked`;
  return `${count(folder.fileCount, 'comic', 'comics')} · checked ${checkedAgo(folder.checkedAt, now)}`;
}

/** What to tell after choosing a folder, or null when nothing needs saying. */
export function addFolderMessage(result: AddFolderResult): string | null {
  return result.result === 'alreadyIncluded' ? 'That folder is already included, or is inside one that is.' : null;
}

/** What to tell after Add file, or null when the comics just appear and there is nothing to add. */
export function addFilesMessage(result: AddFilesResult): string | null {
  const parts: string[] = [];
  if (result.added > 0) parts.push(`Added ${count(result.added, 'comic', 'comics')}.`);
  if (result.already > 0) parts.push(`${count(result.already, 'comic was', 'comics were')} already on the list.`);
  if (result.refused > 0) parts.push(`${count(result.refused, 'file was', 'files were')} not a comic and left out.`);
  return parts.length > 0 ? parts.join(' ') : null;
}

/** What to tell after a drop, or null when it went as expected. */
export function dropMessage(result: DropResult): string | null {
  if (result.taken === 0) return 'Only .cbz and .cbr comics can be dropped here. Nothing was changed.';
  if (result.refused > 0) return result.refused === 1 ? '1 file was not a comic and was left out.' : `${result.refused.toLocaleString('en-GB')} files were not comics and were left out.`;
  return null;
}

/** An error from the app's side as the plain sentence it was written as, without the wrapping the bridge adds. */
export function plainError(error: unknown): string {
  const text = error instanceof Error ? error.message : String(error);
  return text.replace(/^Error invoking remote method '[^']*': (Error: )?/, '') || "That didn't work.";
}
