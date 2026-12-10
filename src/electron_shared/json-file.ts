// A small settings file kept as JSON. Shared by the Reader Launcher and the Desktop Reader,
// so both treat a missing, damaged or unwritable file the same way.
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';

export interface JsonFile<T> {
  /** The saved values, or the defaults if there is no usable file. */
  read(): T;
  /** Saves the values and returns them. Throws an error whose message can be shown as it is. */
  write(value: T): T;
  /** True if the file couldn't be read and was set aside. */
  damaged(): boolean;
}

/**
 * `fromData` gets the parsed object, or null when there is no usable file, and returns the settings with
 * any missing or wrongly typed value replaced by its default.
 */
export function createJsonFile<T>(file: string, fromData: (data: Record<string, unknown> | null) => T): JsonFile<T> {
  let wasDamaged = false;

  // A missing or damaged file gives the defaults, so the app always starts.
  // A damaged one is kept beside the original name so nothing is lost.
  function read(): T {
    let data: Record<string, unknown> | null = null;
    try {
      data = JSON.parse(readFileSync(file, 'utf8'));
    } catch {
      // defaults below
    }
    if ((data === null || typeof data !== 'object' || Array.isArray(data)) && existsSync(file)) {
      wasDamaged = true;
      data = null;
      try {
        renameSync(file, `${file}.damaged`);
      } catch {
        // left where it is; the defaults still apply
      }
    }
    return fromData(data !== null && typeof data === 'object' && !Array.isArray(data) ? data : null);
  }

  // Written beside the file and renamed over it, so it is never half-written.
  function write(value: T): T {
    try {
      mkdirSync(dirname(file), { recursive: true });
      writeFileSync(`${file}.tmp`, JSON.stringify(value, null, 2));
      renameSync(`${file}.tmp`, file);
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      throw new Error(
        `Couldn't save your settings${code ? ` (${code})` : ''}. Check that ${dirname(file)} can be written to.`,
        { cause: error },
      );
    }
    return value;
  }

  return { read, write, damaged: () => wasDamaged };
}
