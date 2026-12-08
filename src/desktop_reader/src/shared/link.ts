// digib00age://open?server=<origin>&issue=<id>
// Any web page can send one of these, so anything unexpected is refused.
import type { LinkResult } from './types.ts';

const refuse = (reason: string): LinkResult => ({ ok: false, reason });

export function parseLink(raw: string): LinkResult {
  const url = URL.parse(raw);
  if (!url || url.protocol !== 'digib00age:' || url.host !== 'open' || !['', '/'].includes(url.pathname)) {
    return refuse("That isn't a link this app can open.");
  }

  const names = [...url.searchParams.keys()].sort();
  if (names.join() !== 'issue,server') {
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

  return { ok: true, link: { server: parsed.origin, issueId } };
}

export function findLinkInArgv(argv: string[]): string | null {
  return argv.find((arg) => arg.toLowerCase().startsWith('digib00age://')) ?? null;
}
