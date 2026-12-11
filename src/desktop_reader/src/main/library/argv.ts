// The comic a command line names: `digib00age-reader "D:\Comics\a.cbz"`, which is also how the system hands over a double-clicked
// .cbz or .cbr once the app is the one that opens them.
import { existsSync, statSync } from 'node:fs';
import { resolve } from 'node:path';
import { comicEnding } from './location.ts';

/**
 * The first argument, after the program's own, that names an existing comic file; null if none does. A relative path is
 * taken from [cwd], where the command was typed (a second copy of the app gives it). In development the list also holds
 * the app's own folder, which names no comic.
 */
export function comicInArgv(argv: readonly string[], cwd: string): string | null {
  for (const arg of argv.slice(1)) {
    if (arg.startsWith('-') || !comicEnding(arg)) continue;
    const path = resolve(cwd, arg);
    try {
      if (existsSync(path) && statSync(path).isFile()) return path;
    } catch {
      // Not readable: not ours to open.
    }
  }
  return null;
}
