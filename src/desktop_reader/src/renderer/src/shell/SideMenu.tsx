// The side menu, as drawn in the approved mock-up: Home, All, Singles, Series, then Unread, Reading, Read and Local files,
// then one entry for each of the server's Libraries tabs. It opens under the header, whose button collapses it.
import type { ComponentChildren } from 'preact';
import type { LibraryTab } from '../../../shared/types.ts';
import { BookIcon, FolderIcon, GridIcon, HomeIcon, LayersIcon, ServerIcon } from './icons.tsx';
import { HOME, LOCAL, menuScreen, sameScreen, tabGlyph } from './screens.ts';
import type { BrowseList, Screen } from './screens.ts';

interface Props {
  collapsed: boolean;
  /** The screen the menu marks; null while something that isn't in the menu (the User guide) is over it. */
  active: Screen | null;
  tabs: readonly LibraryTab[];
  /** While false the entries are dimmed and can't be chosen. */
  enabled: boolean;
  /** No server is set: the menu is only Local files, with a way to connect (board 29). */
  noServer?: boolean;
  /** A server is set but doesn't answer: like no server, the menu is only Local files (and no Connect block). */
  offline?: boolean;
  onConnect?(): void;
  onSelect(screen: Screen): void;
}

function Entry(props: { label: string; active: boolean; enabled: boolean; collapsed: boolean; onClick(): void; children: ComponentChildren }) {
  return (
    <button
      type="button"
      class={`side-entry${props.active ? ' active' : ''}${props.children ? '' : ' plain'}`}
      disabled={!props.enabled}
      aria-current={props.active ? 'page' : undefined}
      title={props.collapsed ? props.label : undefined}
      onClick={props.onClick}
    >
      {props.children && <span class="side-glyph">{props.children}</span>}
      {!props.collapsed && <span class="side-label">{props.label}</span>}
    </button>
  );
}

export function SideMenu({ collapsed, active, tabs, enabled, noServer, offline, onConnect, onSelect }: Props) {
  const marked = (screen: Screen) => active !== null && sameScreen(menuScreen(active), screen);
  const entry = (label: string, screen: Screen, glyph: ComponentChildren) => (
    <Entry label={label} active={marked(screen)} enabled={enabled} collapsed={collapsed} onClick={() => onSelect(screen)}>
      {glyph}
    </Entry>
  );
  const list = (label: string, which: BrowseList, glyph: ComponentChildren) => entry(label, { kind: 'browse', list: which }, glyph);

  return (
    <nav class={`side-menu${collapsed ? ' collapsed' : ''}`} aria-label="Library">
      {offline && !noServer ? (
        <Entry label="Local files" active={marked(LOCAL)} enabled collapsed={collapsed} onClick={() => onSelect(LOCAL)}>
          <FolderIcon size={18} />
        </Entry>
      ) : noServer ? (
        <>
          <Entry label="Local files" active={active !== null} enabled collapsed={collapsed} onClick={() => onSelect(LOCAL)}>
            <FolderIcon size={18} />
          </Entry>
          <div class="side-connect">
            {collapsed ? (
              <button type="button" class="side-entry" title="Connect to a server" aria-label="Connect to a server" onClick={onConnect}>
                <span class="side-glyph"><ServerIcon size={18} /></span>
              </button>
            ) : (
              <>
                <div class="side-connect-title"><ServerIcon size={16} />No server</div>
                <p>Connect to bring in your whole library, with your Libraries tabs.</p>
                <button type="button" class="pill outline small" onClick={onConnect}>
                  Connect… <kbd>Ctrl+,</kbd>
                </button>
              </>
            )}
          </div>
        </>
      ) : (
        <>
      {entry('Home', HOME, <HomeIcon />)}
      {list('All', 'all', <GridIcon />)}
      {list('Singles', 'singles', <BookIcon />)}
      {list('Series', 'series', <LayersIcon />)}
      <hr />
      {list('Unread', 'unread', '○')}
      {list('Reading', 'reading', '◐')}
      {list('Read', 'read', '✓')}
      <hr />
      <Entry label="Local files" active={marked(LOCAL)} enabled collapsed={collapsed} onClick={() => onSelect(LOCAL)}>
        <FolderIcon size={18} />
      </Entry>
      {tabs.length > 0 && (
        <>
          <hr />
          {!collapsed && <div class="side-heading">Libraries</div>}
          {tabs.map((tab) => (
            <Entry
              key={tab.id}
              label={tab.name}
              active={marked({ kind: 'library', tab })}
              enabled={enabled}
              collapsed={collapsed}
              onClick={() => onSelect({ kind: 'library', tab })}
            >
              {collapsed && <span class="side-circle">{tabGlyph(tab.name)}</span>}
            </Entry>
          ))}
        </>
      )}
        </>
      )}
    </nav>
  );
}
