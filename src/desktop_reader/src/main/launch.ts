import { spawn } from 'node:child_process';

/** Starts the reader program on the file. Resolves once it has started. */
export function openExternal(program: string, file: string): Promise<void> {
  return new Promise((resolve, reject) => {
    const fail = () => reject(new Error(`Couldn't start ${program}. Check the reader program is still there.`));
    try {
      // No shell, so nothing in the file name is read as a command.
      const child = spawn(program, [file], { detached: true, stdio: 'ignore', shell: false });
      child.once('error', fail);
      child.once('spawn', () => {
        child.unref(); // the reader stays open when this app closes
        resolve();
      });
    } catch {
      fail(); // some failures are thrown rather than reported
    }
  });
}
