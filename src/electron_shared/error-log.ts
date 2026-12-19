// A small always-on error log for an Electron app (v2.14 Item 9). Warnings and errors, plus a few lifecycle lines, in one file
// that is kept to 1 MB with one older copy beside it. A fault that can't be repeated on request has then already left its
// details behind, and the person can send what was captured.
//
// Until startLog() is called, logging does nothing, so a module can log without being given a logger and its tests need no file.
// Nothing here sends anything anywhere.
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, statSync } from 'node:fs';
import { dirname } from 'node:path';

export type Level = 'info' | 'warn' | 'error';

export const MAX_BYTES = 1024 * 1024;
/** The same line again within this long is written once, then counted. */
export const REPEAT_WINDOW_MS = 60_000;
export const REPORT_LINES = 200;

const LEVELS: Record<Level, string> = { info: 'INFO ', warn: 'WARN ', error: 'ERROR' };

// `name=value` in an address or a form, and `user:password@` in an address.
const PARAM = /(?<![A-Za-z0-9])(api[_-]?key|apikey|password|passwd|token|secret|session)=([^&\s"';]+)/gi;
const CREDENTIALS = /(\/\/)[^\s/@:]+:[^\s/@]+@/g;

const escape = (text: string) => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** Takes out what must never reach a log or a report: secret-looking values, and the home folder (shown as ~). */
export function scrub(text: string, home?: string, hidden: (string | null | undefined)[] = []): string {
  let out = text;
  for (const secret of hidden) if (secret && secret.length >= 4) out = out.replaceAll(secret, '<server>');
  out = out.replace(PARAM, (_all, name: string) => `${name}=<hidden>`).replace(CREDENTIALS, '$1<hidden>@');
  if (home && home.length >= 4) {
    // Both slashes, and the doubled backslashes of a path inside JSON.
    for (const form of new Set([home, home.replaceAll('\\', '/'), home.replaceAll('\\', '\\\\')])) {
      out = out.replace(new RegExp(escape(form), process.platform === 'win32' ? 'gi' : 'g'), '~');
    }
  }
  return out;
}

/** What went wrong, in one place: the error's name, message and (for an error, not a warning) where it came from. */
export function describeError(error: unknown, withStack = false): string {
  if (error instanceof Error) {
    const code = (error as NodeJS.ErrnoException).code;
    const head = `${error.name}${code ? ` (${code})` : ''}: ${error.message}`;
    return withStack && error.stack ? error.stack : head;
  }
  return String(error);
}

export interface LogOptions {
  /** The user's home folder, shown as ~ in everything written. */
  home?: string;
  /** Text to replace with <server> wherever it appears (the server's address, which is kept out of logs and reports). */
  hidden?: () => (string | null | undefined)[];
  maxBytes?: number;
  now?: () => number;
}

export interface Log {
  readonly file: string;
  line(level: Level, area: string, message: string, error?: unknown): void;
  /** Writes the count of a line that was being repeated, if there is one. */
  flush(): void;
  /** The last [count] lines written (the older copy is read too). */
  recent(count?: number): string[];
}

export function createLog(file: string, options: LogOptions = {}): Log {
  const now = options.now ?? Date.now;
  const maxBytes = options.maxBytes ?? MAX_BYTES;
  let last: { key: string; at: number; repeats: number } | null = null;

  const stamp = (): string => {
    const d = new Date(now());
    const p = (n: number) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
  };

  // A log that can't be written is not a reason to stop the app.
  const write = (text: string): void => {
    try {
      mkdirSync(dirname(file), { recursive: true });
      if (existsSync(file) && statSync(file).size > maxBytes) renameSync(file, `${file}.1`);
      appendFileSync(file, scrub(text, options.home, options.hidden?.()).replace(/\r?\n$/, '') + '\n', 'utf8');
    } catch {
      // nowhere to say so
    }
  };

  const flush = (): void => {
    if (last && last.repeats > 0) write(`${stamp()} ${LEVELS.info} log: the line above repeated ${last.repeats} more time${last.repeats === 1 ? '' : 's'}`);
    if (last) last.repeats = 0;
  };

  return {
    file,
    flush,
    line(level, area, message, error) {
      const key = `${level}|${area}|${message}`;
      if (last && last.key === key && now() - last.at < REPEAT_WINDOW_MS) {
        last.repeats++;
        return;
      }
      flush();
      last = { key, at: now(), repeats: 0 };
      const detail = error === undefined ? '' : ` — ${describeError(error, level === 'error')}`;
      write(`${stamp()} ${LEVELS[level]} ${area}: ${message}${detail}`);
    },
    recent(count = REPORT_LINES) {
      flush();
      const lines: string[] = [];
      for (const path of [`${file}.1`, file]) {
        try {
          lines.push(...readFileSync(path, 'utf8').split(/\r?\n/).filter(Boolean));
        } catch {
          // no such file yet
        }
      }
      return lines.slice(-count);
    },
  };
}

// --- the app's own log, started once ---
let current: Log | null = null;

/** Starts the log in [file]. Safe to call again. */
export function startLog(file: string, options?: LogOptions): Log {
  current = createLog(file, options);
  return current;
}

/** The running log, or null before startLog. */
export const runningLog = (): Log | null => current;

export const log = {
  info: (area: string, message: string): void => current?.line('info', area, message),
  warn: (area: string, message: string, error?: unknown): void => current?.line('warn', area, message, error),
  error: (area: string, message: string, error?: unknown): void => current?.line('error', area, message, error),
};
