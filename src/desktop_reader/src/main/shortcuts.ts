// The menus' keys, for the Keyboard shortcuts window (v2.14 Item 14). Read from the real menu, so a key changed there is
// changed here; only the ones that need a modifier are listed (the plain keys are the reader's own and are in the window's list).
import type { MenuItemConstructorOptions } from 'electron';
import type { MenuShortcut } from '../shared/types.ts';
import { buildMenu } from './menu.ts';

/** "CommandOrControl+Plus" as the key caps a person presses: ["Ctrl", "+"]. */
export function keyCaps(accelerator: string): string[] {
  return accelerator.split('+').map((part) => {
    if (part === 'CommandOrControl' || part === 'Control') return 'Ctrl';
    if (part === 'Plus') return '+';
    return part;
  });
}

// The menu says "Keyboard shortcuts" for F1; in the window that row is the list itself.
const WORDS: Record<string, string> = { 'Keyboard shortcuts': 'This list' };

export function menuShortcuts(platform: string): MenuShortcut[] {
  const menu = buildMenu({ platform, recent: [], enabled: new Set(), run: () => {}, openRecent: () => {} });
  const found: MenuShortcut[] = [];
  const walk = (items: MenuItemConstructorOptions[]) => {
    for (const item of items) {
      if (Array.isArray(item.submenu)) walk(item.submenu);
      const accelerator = typeof item.accelerator === 'string' ? item.accelerator : '';
      if (!accelerator || !item.label) continue;
      const keys = keyCaps(accelerator);
      // Plain keys (1 to 4) are the reader's; F11 is listed with Full screen; a modifier or F1 is the menu's own.
      if (keys.length < 2 && accelerator !== 'F1') continue;
      const label = item.label.replace(/…$/, '');
      found.push({ keys, what: WORDS[label] ?? label });
    }
  };
  walk(menu);
  return found;
}
