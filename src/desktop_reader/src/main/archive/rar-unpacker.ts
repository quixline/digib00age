// Unpacks the pages of a RAR by running the system's `bsdtar` (libarchive's command). Decided and tried in
// v2.12 Item 9 (`DECISIONS.md` "Desktop Reader: local CBR is unpacked with the system's bsdtar"). The list of
// files, the checksums and the order all come from our own header reader (rar-reader.ts); bsdtar only supplies
// the bytes, and every page is checked against the size and CRC-32 in the list before it is used.
import { execFile, spawn } from 'node:child_process';
import type { ChildProcess } from 'node:child_process';
import { closeSync, openSync } from 'node:fs';
import { join } from 'node:path';
import { crc32 } from 'node:zlib';
import { ShownError } from '../../../../electron_shared/server-request.ts';

/** Reading RAR5 needs libarchive 3.4 (2019) or newer. */
const MIN_LIBARCHIVE = [3, 4, 0] as const;

export type UnpackerProblem = 'missing' | 'notBsdtar' | 'tooOld';

/** There is no usable bsdtar on this computer. The message is fit to show as it is. */
export class UnpackerUnavailable extends ShownError {
  readonly problem: UnpackerProblem;

  constructor(problem: UnpackerProblem, platform: NodeJS.Platform = process.platform) {
    super(unavailableMessage(problem, platform));
    this.name = 'UnpackerUnavailable';
    this.problem = problem;
  }
}

function unavailableMessage(problem: UnpackerProblem, platform: NodeJS.Platform): string {
  if (platform === 'win32') {
    return problem === 'tooOld'
      ? "This computer's tar program is too old to read .cbr files. Updating Windows gives it a newer one."
      : "This computer's tar program (tar.exe in the Windows folder) isn't there or can't read .cbr files. It comes with Windows 10 and 11.";
  }
  return problem === 'tooOld'
    ? 'The bsdtar program here is too old to read .cbr files (it needs libarchive 3.4 or newer). Updating libarchive-tools gives it a newer one.'
    : 'Reading .cbr files needs the bsdtar program. On Debian, Ubuntu and Linux Mint, install it with: sudo apt install libarchive-tools';
}

/** What `bsdtar --version` says: `bsdtar 3.8.9 - libarchive 3.8.9 zlib/...`. Null for anything else (GNU tar says something else). */
export function parseBsdtarVersion(text: string): { bsdtar: string; libarchive: [number, number, number] } | null {
  const found = /^bsdtar (\d+\.\d+\.\d+)\b.*?\blibarchive (\d+)\.(\d+)\.(\d+)/.exec(text.trim());
  return found ? { bsdtar: found[1], libarchive: [Number(found[2]), Number(found[3]), Number(found[4])] } : null;
}

/** Whether a libarchive of this version reads RAR5. */
export function readsRar5(libarchive: readonly [number, number, number]): boolean {
  for (let i = 0; i < 3; i++) {
    if (libarchive[i] !== MIN_LIBARCHIVE[i]) return libarchive[i] > MIN_LIBARCHIVE[i];
  }
  return true;
}

/**
 * The program to run. On Windows the one in the system folder, by its full name: a `tar` found on the path may be
 * GNU tar (Git for Windows brings one), which can't read RAR. Elsewhere `bsdtar`: `tar` on Debian and Ubuntu is GNU tar too.
 */
export function bsdtarCommand(platform: NodeJS.Platform = process.platform, env: NodeJS.ProcessEnv = process.env): string {
  return platform === 'win32' ? join(env.SystemRoot ?? env.windir ?? 'C:\\Windows', 'System32', 'tar.exe') : 'bsdtar';
}

/** A bsdtar that has been found and can read RAR. */
export interface Bsdtar {
  readonly command: string;
  readonly version: string;
}

/** Finds the program and checks it. Throws [UnpackerUnavailable]. */
export function findBsdtar(command: string = bsdtarCommand(), platform: NodeJS.Platform = process.platform): Promise<Bsdtar> {
  return new Promise((resolve, reject) => {
    execFile(command, ['--version'], { timeout: 10000, windowsHide: true, encoding: 'utf8' }, (error, stdout) => {
      if (error && !stdout) return reject(new UnpackerUnavailable('missing', platform));
      const version = parseBsdtarVersion(stdout);
      if (!version) return reject(new UnpackerUnavailable('notBsdtar', platform));
      if (!readsRar5(version.libarchive)) return reject(new UnpackerUnavailable('tooOld', platform));
      resolve({ command, version: version.bsdtar });
    });
  });
}

/** Finds the program once and remembers it. A failure is not remembered: the program may be installed meanwhile. */
export function rememberingFinder(find: () => Promise<Bsdtar> = () => findBsdtar()): () => Promise<Bsdtar> {
  let kept: Promise<Bsdtar> | undefined;
  return () => {
    if (kept) return kept;
    const started = find();
    kept = started;
    started.catch(() => {
      if (kept === started) kept = undefined;
    });
    return started;
  };
}

/** A name as bsdtar's pattern matching wants it: `\ * ? [ ]` would otherwise be wildcards and match other files. */
export function escapePattern(name: string): string {
  return name.replace(/[\\*?[\]]/g, '\\$&');
}

/** A page that couldn't be unpacked. The message is fit to show; [detail] is for a log. */
export class UnpackFailed extends ShownError {
  readonly detail: string;

  constructor(message: string, detail = '') {
    super(message);
    this.name = 'UnpackFailed';
    this.detail = detail;
  }
}

/** What a file in the archive must come to. */
export interface Expected {
  readonly size: number;
  readonly crc32: number;
}

const OPEN_FAILED = /Failed to open|Error opening archive/i;

interface Run {
  readonly child: ChildProcess;
  readonly done: Promise<{ stderr: string }>;
}

/**
 * Starts bsdtar on [file]: `-xOf` prints the files it extracts to its standard output. With [viaStdin] the open file is handed to it
 * as its standard input instead of being named, for a path Windows' tar.exe can't open (one with characters outside the Windows
 * code page). It must be the file itself, not a pipe: bsdtar can seek in a file and reads a RAR from one as fast, but a pipe gives
 * "Bad RAR file".
 */
function start(bsdtar: Bsdtar, file: string, patterns: string[], viaStdin: boolean, onData: (chunk: Buffer) => void, signal?: AbortSignal): Run {
  // Opened here, where Node can name any path, and given to bsdtar already open.
  const input = viaStdin ? openSync(file, 'r') : null;
  let child: ChildProcess;
  try {
    child = spawn(bsdtar.command, ['-xOf', viaStdin ? '-' : file, ...(patterns.length ? ['--', ...patterns] : [])], {
      stdio: [input ?? 'ignore', 'pipe', 'pipe'],
      windowsHide: true,
      signal,
    });
  } catch (error) {
    if (input !== null) closeSync(input);
    throw error;
  }
  let stderr = '';
  child.stdout!.on('data', onData);
  child.stderr!.on('data', (chunk: Buffer) => {
    if (stderr.length < 4000) stderr += chunk.toString('utf8');
  });
  const done = new Promise<{ stderr: string }>((resolve, reject) => {
    child.on('error', (error: NodeJS.ErrnoException) => {
      if (error.name === 'AbortError') return resolve({ stderr });
      reject(new UnpackFailed("The program that reads .cbr files couldn't be started.", error.message));
    });
    child.on('close', () => resolve({ stderr }));
  }).finally(() => {
    if (input !== null) closeSync(input);
  });
  return { child, done };
}

const firstLine = (text: string): string => text.trim().split(/\r?\n/)[0] ?? '';

/**
 * One file of the RAR, by name. Used for a RAR that is not solid: bsdtar skips straight to it, so it takes tens of milliseconds
 * whichever page it is. Checked against [expected]; bsdtar's exit code is ignored, because it says "failed" whenever any
 * other entry's name couldn't be read, and may print other files when the name matches more than one.
 */
export async function unpackFile(bsdtar: Bsdtar, file: string, name: string, expected: Expected, signal?: AbortSignal): Promise<Uint8Array> {
  for (const viaStdin of [false, true]) {
    const chunks: Buffer[] = [];
    let got = 0;
    let tooMuch = false;
    const run = start(
      bsdtar,
      file,
      [escapePattern(name)],
      viaStdin,
      (chunk) => {
        // More than the page can be means a wrong match: stop reading it.
        if (got > expected.size) return;
        got += chunk.length;
        if (got > expected.size) {
          tooMuch = true;
          run.child.kill();
        } else chunks.push(chunk);
      },
      signal,
    );
    const { stderr } = await run.done;
    if (signal?.aborted) throw new UnpackFailed('The page was not read.');
    const bytes = Buffer.concat(chunks);
    if (!tooMuch && bytes.length === expected.size && crc32(bytes) === expected.crc32) return bytes;
    if (!viaStdin && got === 0 && OPEN_FAILED.test(stderr)) continue;
    throw new UnpackFailed(
      "This page couldn't be read from the comic.",
      tooMuch ? 'more than one file matched the name' : `${bytes.length} of ${expected.size} bytes, ${firstLine(stderr)}`,
    );
  }
  throw new UnpackFailed("This page couldn't be read from the comic.");
}

/**
 * Every file of the RAR in stored order, in one run, handing each wanted one to [onFile] as soon as it is whole (checked, and
 * [ok] says whether it passed). Used for a solid RAR, whose files can only be had by reading from the start. [files] is every
 * file that is not a folder, in stored order, as rar-reader.ts's `ordinalsOf` counts. Resolves when bsdtar stops, with how many
 * files came out; a run that stopped short is the caller's to notice.
 */
export async function unpackAll(
  bsdtar: Bsdtar,
  file: string,
  files: readonly Expected[],
  wanted: (ordinal: number) => boolean,
  onFile: (ordinal: number, bytes: Uint8Array, ok: boolean) => void | Promise<void>,
  signal?: AbortSignal,
): Promise<number> {
  for (const viaStdin of [false, true]) {
    let index = 0;
    let have = 0;
    let chunks: Buffer[] = [];
    let received = 0;
    let finished = 0;
    const settle = (): void => {
      // Empty files are over before any byte of them comes.
      while (index < files.length && have === files[index].size) {
        const expected = files[index];
        if (wanted(index)) {
          const bytes = Buffer.concat(chunks);
          void onFile(index, bytes, bytes.length === expected.size && crc32(bytes) === expected.crc32);
        }
        chunks = [];
        have = 0;
        index++;
        finished++;
      }
    };
    const run = start(
      bsdtar,
      file,
      [],
      viaStdin,
      (chunk) => {
        received += chunk.length;
        let rest: Buffer = chunk;
        settle();
        while (rest.length && index < files.length) {
          const take = rest.subarray(0, Math.min(files[index].size - have, rest.length));
          if (wanted(index)) chunks.push(take);
          have += take.length;
          rest = rest.subarray(take.length);
          settle();
        }
      },
      signal,
    );
    const { stderr } = await run.done;
    if (!viaStdin && received === 0 && !signal?.aborted && OPEN_FAILED.test(stderr)) continue;
    settle(); // empty files at the very end
    return finished;
  }
  return 0;
}
