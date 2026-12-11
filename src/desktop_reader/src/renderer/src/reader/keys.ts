// What each key does in the reader. Only the key is looked at here; what a command does
// depends on the page (a page that is zoomed in scrolls before it turns), which the reader decides.
import type { Fit } from './layout.ts';

export type Command =
  | { type: 'next' }
  | { type: 'previous' }
  | { type: 'first' }
  | { type: 'last' }
  | { type: 'down' }
  | { type: 'up' }
  | { type: 'screenDown' }
  | { type: 'screenUp' }
  | { type: 'zoomIn' }
  | { type: 'zoomOut' }
  | { type: 'zoomReset' }
  | { type: 'fit'; fit: Fit }
  | { type: 'fullScreen' }
  | { type: 'escape' };

export interface KeyPress {
  key: string;
  shiftKey: boolean;
  ctrlKey: boolean;
  altKey: boolean;
  metaKey: boolean;
}

const FITS: Record<string, Fit> = { '1': 'page', '2': 'width', '3': 'height', '4': 'actual' };

/** The command for a key, or null if the reader doesn't use it. A key held with Ctrl, Alt or the system key belongs to the menu. */
export function commandFor(press: KeyPress): Command | null {
  if (press.ctrlKey || press.altKey || press.metaKey) return null;
  switch (press.key) {
    case 'ArrowRight':
    case 'PageDown':
      return { type: 'next' };
    case 'ArrowLeft':
    case 'PageUp':
      return { type: 'previous' };
    case 'ArrowDown':
      return { type: 'down' };
    case 'ArrowUp':
      return { type: 'up' };
    case ' ':
      return { type: press.shiftKey ? 'screenUp' : 'screenDown' };
    case 'Home':
      return { type: 'first' };
    case 'End':
      return { type: 'last' };
    case '+':
    case '=':
      return { type: 'zoomIn' };
    case '-':
    case '_':
      return { type: 'zoomOut' };
    case '0':
      return { type: 'zoomReset' };
    case 'f':
    case 'F':
      return { type: 'fullScreen' };
    case 'Escape':
      return { type: 'escape' };
    default:
      return press.key in FITS ? { type: 'fit', fit: FITS[press.key] } : null;
  }
}
