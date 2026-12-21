// The app's way of asking the saved server for JSON. Every error thrown here has a message that can be shown as it is.
import { readJson, serverRequest, ShownError } from '../../../../electron_shared/server-request.ts';

export const DEFAULT_TIMEOUT_MS = 10_000;

export interface GetOptions {
  timeoutMs?: number;
  /** What a 404 should say, in the words of whatever was being asked for. */
  notFound?: string;
}

/** The server's JSON answer for a path. */
export async function getJson(server: string, path: string, options: GetOptions = {}): Promise<unknown> {
  const response = await serverRequest(
    server,
    path,
    AbortSignal.timeout(options.timeoutMs ?? DEFAULT_TIMEOUT_MS),
    options.notFound,
  );
  try {
    return await readJson(response);
  } catch {
    throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
  }
}

/**
 * As [getJson], but a route the server doesn't have gives null. An older server may lack a route the app
 * knows (`/match`, `/sync/progress`): that means "not supported", not "broken".
 */
export async function getJsonIfSupported(server: string, path: string, options: GetOptions = {}): Promise<unknown | null> {
  try {
    return await getJson(server, path, options);
  } catch (error) {
    if (error instanceof ShownError && error.status === 404) return null;
    throw error;
  }
}
