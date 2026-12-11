// The one look at this PC on first run: is there a digib00age library at localhost:9800? It is asked once while the app
// is running, only when no server has been chosen, and nothing else on the network is ever probed. The window offers
// what is found as "Use it"; nothing is connected until it is chosen.
import type { ConnectionResult, LocalServer } from '../../shared/types.ts';
import { testConnection } from './connection.ts';

export const LOCAL_ADDRESS = 'localhost:9800';
const LOOK_MS = 1500;

export function createLocalServerFinder(
  getServer: () => string | null,
  check: (address: string, timeoutMs: number) => Promise<ConnectionResult> = testConnection,
): () => Promise<LocalServer | null> {
  let asked: Promise<LocalServer | null> | null = null;
  return () => {
    if (getServer() !== null) return Promise.resolve(null);
    asked ??= check(LOCAL_ADDRESS, LOOK_MS).then(
      (result) => (result.ok ? { address: result.address, tabs: result.tabs } : null),
      () => null,
    );
    return asked;
  };
}
