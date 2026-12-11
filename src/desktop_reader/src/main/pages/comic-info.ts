// What the reader says about a comic file: its name for the title, and where it is from.
import { dirname, basename, extname } from 'node:path';

/** A file's name without its ending: "D:\Comics\Hollow Crown #4.cbz" is "Hollow Crown #4". */
export function titleOfFile(path: string): string {
  // The path may be a Windows one even when this runs elsewhere (tests), so both separators count.
  const name = basename(path.replace(/\\/g, '/'));
  const ending = extname(name);
  return ending && ending !== name ? name.slice(0, -ending.length) : name;
}

/** The line under the title: "On this PC · D:\Comics", or "On the network · \\server\share" for a share. */
export function whereIsFile(path: string): string {
  const folder = path.includes('\\') ? path.slice(0, path.lastIndexOf('\\')) : dirname(path);
  return `${folder.startsWith('\\\\') ? 'On the network' : 'On this PC'} · ${folder}`;
}
