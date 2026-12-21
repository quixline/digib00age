// The pages of a solid RAR5. Its files can only be had by reading from the start, so one run of bsdtar reads the whole comic,
// and each page is written to a folder as it comes out (checked against the list) and read back when the reader asks. The
// folder holds about the comic's unpacked size until the comic is closed. Page requests that arrive meanwhile wait for the run.
import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { unpackAll } from '../archive/rar-unpacker.ts';
import type { Bsdtar, Expected } from '../archive/rar-unpacker.ts';
import { UnpackFailed } from '../archive/rar-unpacker.ts';

export class SolidPages {
  readonly #bsdtar: () => Promise<Bsdtar>;
  readonly #file: string;
  readonly #files: readonly Expected[];
  /** Which file (by place among the files that are not folders) is which page. */
  readonly #pageOfOrdinal: ReadonlyMap<number, number>;
  readonly #folder: string;
  readonly #ready = new Set<number>();
  readonly #failed = new Map<number, UnpackFailed>();
  readonly #waiting = new Map<number, Array<{ resolve: () => void; reject: (error: Error) => void }>>();
  #run: Promise<void> | undefined;
  #abort: AbortController | undefined;
  #closed = false;

  constructor(bsdtar: () => Promise<Bsdtar>, file: string, files: readonly Expected[], pageOfOrdinal: ReadonlyMap<number, number>, folder: string) {
    this.#bsdtar = bsdtar;
    this.#file = file;
    this.#files = files;
    this.#pageOfOrdinal = pageOfOrdinal;
    this.#folder = folder;
  }

  /** The bytes of page [index], once the run has reached it. Throws a [UnpackFailed] (fit to show) if it can't be had. */
  async page(index: number): Promise<Uint8Array> {
    if (this.#closed) throw new UnpackFailed('The comic was closed.');
    const failed = this.#failed.get(index);
    if (failed) throw failed;
    if (!this.#ready.has(index)) {
      const arrived = new Promise<void>((resolve, reject) => {
        const list = this.#waiting.get(index) ?? [];
        list.push({ resolve, reject });
        this.#waiting.set(index, list);
      });
      this.#ensureRunning();
      await arrived;
    }
    try {
      return await readFile(join(this.#folder, String(index)));
    } catch {
      throw new UnpackFailed("This page couldn't be read from the comic.");
    }
  }

  /** Stops the run and deletes what it wrote. */
  async close(): Promise<void> {
    this.#closed = true;
    this.#abort?.abort();
    this.#fail(new UnpackFailed('The comic was closed.'));
    await rm(this.#folder, { recursive: true, force: true }).catch(() => {});
  }

  #ensureRunning(): void {
    if (this.#run || this.#closed) return;
    const abort = new AbortController();
    this.#abort = abort;
    this.#run = this.#unpack(abort.signal).finally(() => {
      this.#run = undefined;
      this.#abort = undefined;
    });
  }

  async #unpack(signal: AbortSignal): Promise<void> {
    try {
      // Only this person may look in, wherever the folder is.
      await mkdir(this.#folder, { recursive: true, mode: 0o700 });
      const bsdtar = await this.#bsdtar();
      const writes: Promise<void>[] = [];
      await unpackAll(
        bsdtar,
        this.#file,
        this.#files,
        (ordinal) => this.#pageOfOrdinal.has(ordinal) && !this.#ready.has(this.#pageOfOrdinal.get(ordinal)!),
        (ordinal, bytes, ok) => {
          const index = this.#pageOfOrdinal.get(ordinal)!;
          if (!ok) return this.#settle(index, new UnpackFailed("This page couldn't be read from the comic."));
          const written = writeFile(join(this.#folder, String(index)), bytes).then(
            () => this.#settle(index),
            () => this.#settle(index, new UnpackFailed("This page couldn't be saved to unpack it. Is the disk full?")),
          );
          writes.push(written);
        },
        signal,
      );
      await Promise.all(writes);
    } catch (error) {
      if (!this.#closed) this.#fail(error instanceof UnpackFailed || (error as Error)?.name === 'UnpackerUnavailable' ? (error as Error) : new UnpackFailed("This comic couldn't be read."));
      return;
    }
    // The run is over: a page it never reached won't come.
    if (!this.#closed) this.#fail(new UnpackFailed("This page couldn't be read from the comic."));
  }

  #settle(index: number, error?: UnpackFailed): void {
    if (error) this.#failed.set(index, error);
    else this.#ready.add(index);
    const waiting = this.#waiting.get(index);
    this.#waiting.delete(index);
    for (const w of waiting ?? []) (error ? w.reject(error) : w.resolve());
  }

  /** Everyone still waiting is told [error]. Their pages aren't remembered as failed, so a later ask starts a new run. */
  #fail(error: Error): void {
    const all = [...this.#waiting.values()].flat();
    this.#waiting.clear();
    for (const w of all) w.reject(error);
  }
}
