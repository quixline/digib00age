import { useEffect, useState } from 'preact/hooks';
import type { MenuShortcut } from '../../shared/types.ts';
import { READER_GROUPS, type Row } from './shortcuts-data.ts';

// A chord is key caps pressed together, shown joined by "+".
function Chord({ caps }: { caps: string[] }) {
  return (
    <span class="chord">
      {caps.map((cap, i) => (
        <>
          {i > 0 && <span class="plus">+</span>}
          <kbd>{cap}</kbd>
        </>
      ))}
    </span>
  );
}

function Keys({ row }: { row: Row }) {
  const sep = row.join === 'or' ? 'or' : row.join === '/' ? '/' : '';
  return (
    <div class="sc-keys">
      {row.keys.map((caps, i) => (
        <>
          {i > 0 && sep && <span class="or">{sep}</span>}
          <Chord caps={caps} />
        </>
      ))}
      {row.extra && <span class="extra">{row.extra}</span>}
    </div>
  );
}

function RowView({ keys, what, note }: { keys: preact.ComponentChildren; what: string; note?: string }) {
  return (
    <div class="sc-row">
      {keys}
      <div class="sc-what">
        <b>{what}</b>
        {note && <small>{note}</small>}
      </div>
    </div>
  );
}

// The window opened by Help > Keyboard shortcuts (F1); loaded with #shortcuts, like About.
export function Shortcuts() {
  const [menus, setMenus] = useState<MenuShortcut[]>([]);
  useEffect(() => {
    document.title = 'Keyboard shortcuts';
    void window.reader.getMenuShortcuts().then(setMenus);
    const close = (event: KeyboardEvent) => event.key === 'Escape' && window.close();
    window.addEventListener('keydown', close);
    return () => window.removeEventListener('keydown', close);
  }, []);

  return (
    <main class="shortcuts">
      <h1>Keyboard shortcuts</h1>
      <p class="sc-sub">Keys and mouse actions in digib00age Reader. Esc closes this window.</p>
      {READER_GROUPS.map((group) => (
        <section key={group.title}>
          <h2>{group.title}</h2>
          {group.rows.map((row) => (
            <RowView key={row.what} keys={<Keys row={row} />} what={row.what} note={row.note} />
          ))}
        </section>
      ))}
      <section>
        <h2>Menus</h2>
        {menus.map((entry) => (
          <RowView key={entry.what} keys={<div class="sc-keys"><Chord caps={entry.keys} /></div>} what={entry.what} />
        ))}
      </section>
      <p class="sc-foot">Keys that need Ctrl or Alt are read from the menus, so this list always matches them.</p>
    </main>
  );
}
