// Talking to a digib00age server. Every error thrown here has a message that can be shown as it is.
import type { UpdatesAnswer } from './updates.ts';

/** An error whose message is fit to show the person as it is. `status` is the server's HTTP status, when it answered with one. */
export class ShownError extends Error {
  status?: number;

  constructor(message: string, options?: ErrorOptions & { status?: number }) {
    super(message, options);
    this.status = options?.status;
  }
}

/** What to send besides asking: a method and a body of JSON. Without it, a plain GET. */
export interface RequestOptions {
  method?: 'GET' | 'POST';
  json?: unknown;
}

// The app passes in Electron's own, which trusts the certificates the system does.
let send: typeof fetch = fetch;
export function useFetch(replacement: typeof fetch): void {
  send = replacement;
}

/**
 * Asks the server for a path. A redirect is refused: it could send the request somewhere never allowed.
 * `notFound` is what a 404 should say, in the words of whatever was being asked for.
 */
export async function serverRequest(
  server: string,
  path: string,
  signal: AbortSignal,
  notFound = "The server couldn't find that.",
  options: RequestOptions = {},
): Promise<Response> {
  let response: Response;
  try {
    response = await send(server + path, {
      redirect: 'error',
      signal,
      method: options.method ?? 'GET',
      ...(options.json !== undefined && { headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(options.json) }),
    });
  } catch (error) {
    const cause = String((error as Error).cause ?? error);
    throw new ShownError(
      cause.includes('redirect')
        ? `The server at ${server} tried to redirect the app, which isn't allowed.`
        : `The server at ${server} didn't answer.`,
    );
  }
  if (response.status === 404) throw new ShownError(notFound, { status: 404 });
  if (!response.ok) throw new ShownError(`The server answered with an error (${response.status}).`, { status: response.status });
  return response;
}

/** The largest JSON answer read: far more than a library of a hundred thousand comics lists. */
export const MAX_JSON_BYTES = 64 * 1024 * 1024;

/**
 * The body of [response], read as it arrives and given up with a [ShownError] saying [tooLarge] as soon as it passes [max]
 * bytes, so a server (or anyone between it and the app) can't fill memory by sending for ever (security review, 21 December
 * 2026, finding 5). A body the server says is too large isn't read at all.
 */
export async function readBody(response: Response, max: number, tooLarge: string): Promise<Uint8Array> {
  const declared = Number(response.headers.get('content-length'));
  if (declared > max) {
    await response.body?.cancel().catch(() => {});
    throw new ShownError(tooLarge);
  }
  if (!response.body) return new Uint8Array(0);
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > max) {
      await reader.cancel().catch(() => {});
      throw new ShownError(tooLarge);
    }
    chunks.push(value);
  }
  if (chunks.length === 1) return chunks[0];
  const body = new Uint8Array(total);
  let at = 0;
  for (const chunk of chunks) {
    body.set(chunk, at);
    at += chunk.length;
  }
  return body;
}

/** The JSON in [response], at most [max] bytes of it. Throws as `response.json()` does for an answer that isn't JSON. */
export async function readJson(response: Response, max = MAX_JSON_BYTES): Promise<any> {
  const bytes = await readBody(response, max, 'The server sent an answer too large to read.');
  return JSON.parse(new TextDecoder().decode(bytes));
}

/** Whether this is a digib00age server that answers. */
export async function pingServer(server: string, ms = 5000): Promise<boolean> {
  try {
    const response = await serverRequest(server, '/api/ping', AbortSignal.timeout(ms));
    return (await readJson(response))?.status === 'ok';
  } catch {
    return false;
  }
}

/** Whether the server answered, and the version it says it is (an older server says none). */
export async function pingDetails(server: string, ms = 5000): Promise<{ reachable: boolean; version: string | null }> {
  try {
    const response = await serverRequest(server, '/api/ping', AbortSignal.timeout(ms));
    const body = await readJson(response);
    if (body?.status !== 'ok') return { reachable: false, version: null };
    return { reachable: true, version: typeof body.version === 'string' ? body.version : null };
  } catch {
    return { reachable: false, version: null };
  }
}

/**
 * What the server says the newest version of each part is (v2.14 Item 13). Null if it didn't answer. A server too old to
 * have the question (a 404) answers "nothing known", which the caller treats like a server that hasn't checked yet.
 */
export async function fetchUpdates(server: string, ms = 5000): Promise<UpdatesAnswer | null> {
  try {
    const response = await serverRequest(server, '/api/updates', AbortSignal.timeout(ms));
    const body = await readJson(response);
    if (typeof body !== 'object' || body === null) return null;
    return { server: body.server ?? null, android: body.android ?? null, desktop_reader: body.desktop_reader ?? null };
  } catch (error) {
    if (error instanceof ShownError && error.status === 404) return { server: null, android: null, desktop_reader: null };
    return null;
  }
}
