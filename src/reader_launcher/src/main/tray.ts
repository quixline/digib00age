// Closing the window leaves the app running in the tray, so the next Read starts at once. Quit is in the tray menu.
import type { Status } from '../shared/types.ts';

interface Hideable {
  on(event: 'close', listener: (event: { preventDefault(): void }) => void): unknown;
  hide(): void;
}

/** Closing the window hides it, unless the app is quitting. */
export function keepInTray(window: Hideable, quitting: () => boolean): void {
  window.on('close', (event) => {
    if (quitting()) return;
    event.preventDefault();
    window.hide();
  });
}

export function trayMenu(open: () => void, quit: () => void) {
  return [
    { label: 'Open', click: open },
    { type: 'separator' as const },
    { label: 'Quit', click: quit },
  ];
}

/** News the person has to see, or act on: the window comes back for it. */
export const comesOutOfTray = (kind: Status['kind']): boolean => kind === 'error' || kind === 'placeholder';
