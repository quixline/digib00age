// digib00age://open?server=<origin>&issue=<id>[&theme=light|dark]
// Any web page can send one of these, so anything unexpected is refused.
import type { LinkResult, Theme } from './types.ts';

const refuse = (reason: string): LinkResult => ({ ok: false, reason });

export function parseLink(raw: string): LinkResult {
  const url = URL.parse(raw);
  if (!url || url.protocol !== 'digib00age:' || url.host !== 'open' || !['', '/'].includes(url.pathname)) {
    return refuse("That isn't a link this app can open.");
  }

  const names = [...url.searchParams.keys()].sort().join();
  if (names !== 'issue,server' && names !== 'issue,server,theme') {
    return refuse('The link has to name one server and one issue.');
  }

  // The server must be a bare origin: no path, query, fragment or password.
  const server = url.searchParams.get('server')!;
  const parsed = URL.parse(server);
  if (!parsed || !['http:', 'https:'].includes(parsed.protocol) || ![parsed.origin, `${parsed.origin}/`].includes(server)) {
    return refuse("The link's server address isn't valid.");
  }

  const issue = url.searchParams.get('issue')!;
  const issueId = Number(issue);
  if (!/^[1-9]\d*$/.test(issue) || !Number.isSafeInteger(issueId)) {
    return refuse("The link's issue number isn't valid.");
  }

  // The page names its theme only when one was chosen; none means it follows the computer's.
  const theme = url.searchParams.get('theme') ?? 'auto';
  if (url.searchParams.has('theme') && theme !== 'light' && theme !== 'dark') return refuse("The link's theme isn't valid.");

  return { ok: true, link: { server: parsed.origin, issueId, theme: theme as Theme } };
}

export function findLinkInArgv(argv: string[]): string | null {
  return argv.find((arg) => arg.toLowerCase().startsWith('digib00age://')) ?? null;
}
