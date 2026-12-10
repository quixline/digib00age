import { spawn } from 'node:child_process';
import { accessSync, constants, statSync } from 'node:fs';

/** Whether the program is still there, and on Linux and macOS whether it can be run. */
export function programExists(program: string): boolean {
  try {
    if (!statSync(program).isFile()) return false;
    if (process.platform !== 'win32') accessSync(program, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

/** What to tell the person when the reader program wouldn't start, by the kind of failure. */
export function startFailureText(program: string, code: string | undefined): string {
  const start = `Couldn't start ${program}.`;
  if (code === 'ENOENT') return `${start} It wasn't found. Choose the reader program again.`;
  if (code && ['EACCES', 'EPERM', 'EINVAL', 'EFTYPE', 'UNKNOWN'].includes(code)) {
    return `${start} It isn't a program this app can start. Choose another.`;
  }
  return code ? `${start} (${code}) Choose the reader program again.` : `${start} Choose the reader program again.`;
}

/** Starts the reader program on the file. Resolves once it has started. */
export function openExternal(program: string, file: string): Promise<void> {
  return new Promise((resolve, reject) => {
    const fail = (error?: unknown) => reject(new Error(startFailureText(program, (error as NodeJS.ErrnoException)?.code)));
    try {
      // No shell, so nothing in the file name is read as a command.
      const child = spawn(program, [file], { detached: true, stdio: 'ignore', shell: false });
      child.once('error', fail);
      child.once('spawn', () => {
        child.unref(); // the reader stays open when this app closes
        resolve();
      });
    } catch (error) {
      fail(error); // some failures are thrown rather than reported
    }
  });
}
