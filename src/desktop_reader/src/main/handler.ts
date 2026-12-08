// What happens when a link arrives: check the server is allowed, then hand the
// comic to the reader program. Links are dealt with one at a time.
import { parseLink } from '../shared/link.ts';
import type { DesktopLink, IssueInfo, Status } from '../shared/types.ts';
import type { SettingsStore } from './settings.ts';

export interface HandlerDeps {
  settings: SettingsStore;
  confirmServer(origin: string): Promise<boolean>;
  fetchIssue(server: string, issueId: number): Promise<IssueInfo>;
  download(
    server: string,
    issueId: number,
    issue: IssueInfo,
    onProgress: (received: number, total: number | null) => void,
  ): Promise<string>;
  openExternal(program: string, file: string): Promise<void>;
  report(status: Status): void;
}

export function createLinkHandler(deps: HandlerDeps): (raw: string) => Promise<void> {
  const waiting = new Set<string>();
  let queue: Promise<void> = Promise.resolve();

  async function open({ server, issueId }: DesktopLink): Promise<void> {
    if (!deps.settings.get().trustedServers.includes(server)) {
      if (!(await deps.confirmServer(server))) return deps.report({ kind: 'idle' });
      deps.settings.trust(server);
    }

    const issue = await deps.fetchIssue(server, issueId);
    const title = issue.number ? `${issue.series} #${issue.number}` : issue.series;
    const program = deps.settings.get().externalReader;
    if (!program) return deps.report({ kind: 'placeholder', title, page: issue.currentPage + 1 });

    const text = `Downloading ${title}`;
    deps.report({ kind: 'working', text });
    const file = await deps.download(server, issueId, issue, (received, total) =>
      deps.report({ kind: 'working', text, received, ...(total !== null && { total }) }),
    );
    await deps.openExternal(program, file);
    deps.report({ kind: 'done', text: `Opened ${title}` });
  }

  const fail = (text: string) => deps.report({ kind: 'error', text });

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

    queue = queue
      .then(() => open(result.link))
      .catch((error) => fail((error as Error).message))
      .catch(() => {}) // reporting failed too: carry on with the next link
      .finally(() => waiting.delete(key));
    return queue;
  };
}
