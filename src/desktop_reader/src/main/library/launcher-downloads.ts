// The comics the Reader Launcher downloads to hand to a reader. They are removed about a day after their last use, so the
// Desktop Reader keeps the place in one but never lists it (BUG-085). The record beside each says which server it came
// from, so a reader that isn't connected to that server can offer to (BUG-086).
import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { LAUNCHER_RECORD } from '../../../../electron_shared/launcher-downloads.ts';
import { parseServerAddress } from '../../../../electron_shared/server.ts';
import { canonicalPath, samePath } from './location.ts';

// `digib00age-reader/comic-…/<file>`: the Launcher's downloads folder (in the temp folder on Windows, the cache folder on
// Linux) and the folder it gives each comic. `reader_launcher/src/main/download.ts` decides both; the test builds its
// paths with that code.
const DOWNLOAD = /[\\/]digib00age-reader[\\/]comic-[^\\/]+[\\/][^\\/]+$/i;

export function isLauncherDownload(path: string): boolean {
  return DOWNLOAD.test(path);
}

/**
 * The server a Launcher download came from, or null. Only a file in the Launcher's own downloads folder, [root], counts:
 * the same layout unpacked from somewhere else must not be able to suggest a server.
 */
export async function launcherServer(path: string, root: string): Promise<string | null> {
  if (!isLauncherDownload(path)) return null;
  try {
    const folder = await canonicalPath(dirname(path));
    if (!samePath(dirname(folder), await canonicalPath(root))) return null;
    const { server } = JSON.parse(await readFile(join(folder, LAUNCHER_RECORD), 'utf8')) as { server?: unknown };
    if (typeof server !== 'string') return null;
    const address = parseServerAddress(server);
    return address.ok && address.origin === server ? server : null;
  } catch {
    return null;
  }
}

/**
 * The server to offer to connect to for a comic that came from [from], or null for none. [connected] is the reader's saved
 * server and [answer] what it said the comic is: an issue number, null for not in its library, undefined for not asked. A
 * connected server that has the comic keeps its place, even if it is the same library reached by another address.
 */
export function serverToOffer(from: string | null, connected: string | null, answer: number | null | undefined): string | null {
  if (from === null || from === connected) return null;
  return connected === null || answer === null ? from : null;
}
