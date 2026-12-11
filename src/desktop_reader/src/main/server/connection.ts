// Settings' "Test connection": is there a digib00age library at the address typed? Nothing is saved.
import { parseServerAddress } from '../../../../electron_shared/server.ts';
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { ConnectionResult } from '../../shared/types.ts';
import { getJson } from './api.ts';
import { fetchTabs } from './navigation.ts';

const TIMEOUT_MS = 5000;

export async function testConnection(typed: unknown, timeoutMs = TIMEOUT_MS): Promise<ConnectionResult> {
  if (typeof typed !== 'string') return { ok: false, message: "Type the server's address." };
  const address = parseServerAddress(typed);
  if (!address.ok) return { ok: false, message: address.reason };
  const server = address.origin;
  try {
    // /api/ping answers `{"status":"ok"}` for any digib00age server but doesn't say it is one, so the Libraries
    // tabs are asked for as well: they are what the app needs, and only a digib00age library gives them.
    const notLibrary = `The server at ${server} answered, but it doesn't look like a digib00age library.`;
    const ping = await getJson(server, '/api/ping', { timeoutMs, notFound: notLibrary });
    if ((ping as { status?: unknown } | null)?.status !== 'ok') return { ok: false, message: notLibrary };
    const tabs = await fetchTabs(server, timeoutMs);
    return { ok: true, address: server, tabs: tabs.length };
  } catch (error) {
    return { ok: false, message: error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.` };
  }
}
