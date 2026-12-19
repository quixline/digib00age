// Talking to a digib00age server. Every error thrown here has a message that can be shown as it is.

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

/** Whether this is a digib00age server that answers. */
export async function pingServer(server: string, ms = 5000): Promise<boolean> {
  try {
    const response = await serverRequest(server, '/api/ping', AbortSignal.timeout(ms));
    return (await response.json())?.status === 'ok';
  } catch {
    return false;
  }
}

/** Whether the server answered, and the version it says it is (an older server says none). */
export async function pingDetails(server: string, ms = 5000): Promise<{ reachable: boolean; version: string | null }> {
  try {
    const response = await serverRequest(server, '/api/ping', AbortSignal.timeout(ms));
    const body = await response.json();
    if (body?.status !== 'ok') return { reachable: false, version: null };
    return { reachable: true, version: typeof body.version === 'string' ? body.version : null };
  } catch {
    return { reachable: false, version: null };
  }
}
