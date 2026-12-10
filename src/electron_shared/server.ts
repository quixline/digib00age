// A server address as a person types it into the Add server box.
// Typed the way they open their library in a browser, with or without a scheme.
export type ServerAddress = { ok: true; origin: string } | { ok: false; reason: string };

const DEFAULT_PORT = '9800';

const NOT_AN_ADDRESS =
  "That doesn't look like a server address. Type it the way you open your library in the browser, such as localhost:9800.";
const TOO_MUCH = "Use just the server's address, such as localhost:9800, with nothing after the port.";

export function parseServerAddress(typed: string): ServerAddress {
  const text = typed.trim();
  if (!text) return { ok: false, reason: "Type the server's address." };

  // No scheme means http: a library on your own network is reached that way. https is only used if typed.
  const hasScheme = /^[a-z][a-z0-9+.-]*:\/\//i.test(text);
  const url = URL.parse(hasScheme ? text : `http://${text}`);
  if (!url || !['http:', 'https:'].includes(url.protocol) || !url.hostname || url.username || url.password) {
    return { ok: false, reason: NOT_AN_ADDRESS };
  }
  if (!['', '/'].includes(url.pathname) || url.search || url.hash) return { ok: false, reason: TOO_MUCH };

  // No scheme and no port typed means the port digib00age itself uses. A typed scheme keeps its standard port,
  // so a server behind a reverse proxy still works. Typing :80 or :443 counts as typing a port.
  if (!hasScheme && !url.port && !URL.parse(`https://${text}`)?.port) url.port = DEFAULT_PORT;

  // The same form a link from that server names, so the two always match.
  return { ok: true, origin: url.origin };
}
