// What the Reader Launcher leaves for the reader it hands a comic to. The Launcher writes it and the Desktop Reader reads
// it, so where it is and what it is called are said once.
import { join } from 'node:path';

/** The record beside a download: what the Launcher compares a later Read with, and the server the comic came from. */
export const LAUNCHER_RECORD = '.digib00age.json';

/**
 * Where downloads go. On Linux the temp folder is shared between people and may
 * live in memory, so a per-user cache folder is used there instead.
 */
export function downloadsFolder(where: {
  platform: string;
  temp: string;
  home: string;
  env: Record<string, string | undefined>;
}): string {
  if (where.platform !== 'linux') return join(where.temp, 'digib00age-reader');
  const cache = where.env.XDG_CACHE_HOME || join(where.home, '.cache');
  return join(cache, 'digib00age-reader');
}
