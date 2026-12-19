// What happens when a link arrives: check the server is allowed, then hand the
// comic to the reader program. Links are dealt with one at a time.
import { log } from '../../../electron_shared/error-log.ts';
import { parseLink } from '../shared/link.ts';
import { parseServerAddress } from '../../../electron_shared/server.ts';
import type { AddServerResult, DesktopLink, IssueInfo, Settings, Status, Theme } from '../shared/types.ts';
import type { SettingsStore } from './settings.ts';

export interface HandlerDeps {
  settings: SettingsStore;
  confirmServer(origin: string): Promise<boolean>;
  fetchIssue(server: string, issueId: number): Promise<IssueInfo>;
  /** Gets the comic onto this computer; a copy kept from an earlier Read comes back as it is, with `reused` set. */
  download(
    server: string,
    issueId: number,
    issue: IssueInfo,
    onProgress: (received: number, total: number | null) => void,
  ): Promise<{ file: string; reused: boolean }>;
  openExternal(program: string, file: string): Promise<void>;
  /** Whether the chosen reader program is still there to start. */
  programExists(program: string): boolean;
  /** Removes a comic this Read downloaded that was never opened (never one kept from an earlier Read). */
  discard(file: string): Promise<void>;
  report(status: Status): void;
  /** Shows the window, and its dialogs, in this theme. */
  applyTheme(theme: Theme): void;
  /** The time in milliseconds; only a test sets it. */
  now?(): number;
}

/** A download reports every chunk; the window needs to hear about progress only this often. */
const PROGRESS_EVERY_MS = 100;

/** Makes a settings change; if it can't be saved, says why and leaves the settings as they were. */
export function changeSettings(
  change: () => Settings,
  current: () => Settings,
  report: (status: Status) => void,
): Settings {
  try {
    return change();
  } catch (error) {
    log.warn('settings', "A settings change couldn't be saved", error);
    report({ kind: 'error', text: (error as Error).message });
    return current();
  }
}

/** The Add server box: allows a server before any link has asked. Typing the address is the permission. */
export function addServer(text: string, settings: SettingsStore): AddServerResult {
  const address = parseServerAddress(text);
  if (!address.ok) return { ok: false, message: address.reason };
  if (settings.get().trustedServers.includes(address.origin)) {
    return { ok: false, message: 'That server is already allowed.' };
  }
  try {
    return { ok: true, origin: address.origin, settings: settings.trust(address.origin) };
  } catch (error) {
    return { ok: false, message: (error as Error).message };
  }
}

export function createLinkHandler(deps: HandlerDeps): (raw: string) => Promise<void> {
  const waiting = new Set<string>();
  let queue: Promise<void> = Promise.resolve();

  // Links count up as they arrive. A refusal covers every link already waiting for that server,
  // so a page can't pile up one question after another; a link clicked afterwards asks again.
  let arrived = 0;
  const refused = new Map<string, number>();

  // Only from an allowed server, so a stranger's page changes nothing here.
  function follow(theme: Theme): void {
    deps.applyTheme(theme);
    if (deps.settings.get().theme === theme) return;
    try {
      deps.settings.setTheme(theme);
    } catch (error) {
      // Not worth failing a Read over: it is shown now, and tried again at the next link.
      log.warn('settings', "Couldn't keep the theme the link asked for", error);
    }
  }

  async function open({ server, issueId, theme }: DesktopLink, number: number): Promise<void> {
    if ((refused.get(server) ?? 0) >= number) return;
    if (!deps.settings.get().trustedServers.includes(server)) {
      if (!(await deps.confirmServer(server))) {
        log.info('link', `A link from ${server} was refused`);
        refused.set(server, arrived);
        return deps.report({ kind: 'idle' });
      }
      deps.settings.trust(server);
    }
    follow(theme);

    const issue = await deps.fetchIssue(server, issueId);
    const title = issue.number ? `${issue.series} #${issue.number}` : issue.series;
    const program = deps.settings.get().externalReader;
    if (!program) return deps.report({ kind: 'placeholder', title, page: issue.currentPage + 1 });

    // Better to say so now than after waiting for a large download.
    if (!deps.programExists(program)) {
      throw new Error(`The reader program isn't there any more (${program}). Choose it again.`);
    }

    const text = `Downloading ${title}`;
    // Links behind this one, counted as each report goes out.
    const queued = () => (waiting.size > 1 ? { queued: waiting.size - 1 } : {});
    deps.report({ kind: 'working', text, ...queued() });
    // The first report and the one that completes the file always go out; those between are passed on at most every 100 ms.
    let lastReported = Number.NEGATIVE_INFINITY;
    const { file, reused } = await deps.download(server, issueId, issue, (received, total) => {
      const now = (deps.now ?? Date.now)();
      if (now - lastReported < PROGRESS_EVERY_MS && received !== total) return;
      lastReported = now;
      deps.report({ kind: 'working', text, received, ...(total !== null && { total }), ...queued() });
    });
    try {
      await deps.openExternal(program, file);
    } catch (error) {
      if (!reused) await deps.discard(file).catch(() => {});
      throw error;
    }
    deps.report({ kind: 'done', text: `Opened ${title}` });
  }

  // What the person is told is what is logged too; the cause, where there is one, is logged where it was caught.
  const fail = (text: string) => {
    log.warn('link', text);
    deps.report({ kind: 'error', text });
  };

  return (raw) => {
    const result = parseLink(raw);
    if (!result.ok) {
      return Promise.resolve()
        .then(() => fail(result.reason))
        .catch(() => {});
    }

    // A second click while the first is still going does nothing.
    const key = `${result.link.server} ${result.link.issueId}`;
    if (waiting.has(key)) return queue;
    waiting.add(key);
    const number = ++arrived;

    queue = queue
      .then(() => open(result.link, number))
      .catch((error) => fail((error as Error).message))
      .catch(() => {}) // reporting failed too: carry on with the next link
      .finally(() => waiting.delete(key));
    return queue;
  };
}
