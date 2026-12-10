// Talking to a digib00age server. Every error thrown here has a message that can be shown as it is.

/** An error whose message is fit to show the person as it is. */
export class ShownError extends Error {}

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
): Promise<Response> {
  let response: Response;
  try {
    response = await send(server + path, { redirect: 'error', signal });
  } catch (error) {
    const cause = String((error as Error).cause ?? error);
    throw new ShownError(
      cause.includes('redirect')
        ? `The server at ${server} tried to redirect the app, which isn't allowed.`
        : `The server at ${server} didn't answer.`,
    );
  }
  if (response.status === 404) throw new ShownError(notFound);
  if (!response.ok) throw new ShownError(`The server answered with an error (${response.status}).`);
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
