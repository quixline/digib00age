// What the library screens change on the server: read or unread, favourite, star rating. Each is one request that
// succeeds or fails on the spot; unlike a page turn in the reader nothing is kept to try again, because the screen
// shows the answer straight away and a failure is better told than hidden.
import { serverRequest } from '../../../../electron_shared/server-request.ts';

const TIMEOUT_MS = 15_000;
export const MAX_IDS = 5000;

async function post(server: string, path: string, json?: unknown): Promise<void> {
  await serverRequest(server, path, AbortSignal.timeout(TIMEOUT_MS), "The server couldn't find that comic.", {
    method: 'POST',
    ...(json !== undefined && { json }),
  });
}

/** One issue by its own route; several (Mark all read) by the bulk one. */
export async function markRead(server: string, ids: readonly number[], read: boolean): Promise<void> {
  const action = read ? 'mark-read' : 'mark-unread';
  if (ids.length === 1) await post(server, `/api/progress/${ids[0]}/${action}`);
  else if (ids.length > 1) await post(server, `/api/progress/bulk/${action}`, { issue_ids: ids });
}

export const setFavourite = (server: string, id: number, favourite: boolean): Promise<void> =>
  post(server, `/api/progress/bulk/${favourite ? 'favorite' : 'unfavorite'}`, { issue_ids: [id] });

export const setQueued = (server: string, id: number, queued: boolean): Promise<void> =>
  post(server, `/api/progress/bulk/${queued ? 'queue-reading' : 'unqueue-reading'}`, { issue_ids: [id] });

/** 0 clears the rating. */
export const setRating = (server: string, id: number, rating: number): Promise<void> =>
  post(server, '/api/progress/bulk/rate', { issue_ids: [id], rating });
