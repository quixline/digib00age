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

// Whether a host is this computer or somewhere on the home network, where plain http is the normal way in.
function isHomeHost(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/\.$/, '');
  if (host.startsWith('[')) {
    const v6 = host.slice(1, -1);
    return v6 === '::1' || /^f[cd][0-9a-f]{2}:/.test(v6) || /^fe[89ab][0-9a-f]:/.test(v6);
  }
  const v4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(host);
  if (v4) {
    const [a, b] = [Number(v4[1]), Number(v4[2])];
    return a === 127 || a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 169 && b === 254);
  }
  // A name with no dot is one only a home network answers to; so are .local, .lan and .home.
  return !host.includes('.') || /\.(local|lan|home)$/.test(host);
}

// The host part of an address as typed: no scheme, user, port or path.
function typedHost(typed: string): string {
  const rest = typed.trim().replace(/^[a-z][a-z0-9+.-]*:\/\//i, '');
  const authority = rest.split(/[/?#]/)[0];
  const host = authority.slice(authority.lastIndexOf('@') + 1);
  return host.startsWith('[') ? host : host.split(':')[0];
}

// Only numbers and dots, and not four whole numbers.
function isUnfinishedNumbers(host: string): boolean {
  return /^[\d.]+$/.test(host) && !/^\d{1,3}(\.\d{1,3}){3}$/.test(host);
}

// True when the address would be reached over plain http from outside the home network, so the connection isn't
// encrypted on the way. Only a warning: the address still works.
//
// An address of only numbers and dots that isn't yet four whole numbers ("192.168", "10.") is one still being typed,
// and is never flagged, so the notice doesn't flash on and off on the way to a home address (BUG-2026-12-23-A). It is
// judged as typed: the URL parser would read "192.168" as 192.0.0.168. The tablet has the same rule
// (SettingsService.isUnprotectedServer).
export function isUnprotectedAddress(typed: string): boolean {
  if (isUnfinishedNumbers(typedHost(typed))) return false;
  const parsed = parseServerAddress(typed);
  if (!parsed.ok) return false;
  const url = URL.parse(parsed.origin);
  return url !== null && url.protocol === 'http:' && !isHomeHost(url.hostname);
}
