// The side menu, as drawn in the approved mock-up: Home, All, Singles, Series, then Unread, Reading, Read, then
// one entry for each of the server's Libraries tabs. There is no Local files entry here: that is in the File menu.
import type { ComponentChildren } from 'preact';
import type { LibraryTab } from '../../../shared/types.ts';
import { BookIcon, GridIcon, HomeIcon, LayersIcon, SidebarIcon } from './icons.tsx';
import { HOME, menuScreen, sameScreen, tabGlyph } from './screens.ts';
import type { BrowseList, Screen } from './screens.ts';

interface Props {
  collapsed: boolean;
  active: Screen;
  tabs: readonly LibraryTab[];
  /** While false the entries are dimmed and can't be chosen. */
  enabled: boolean;
  onToggle(): void;
  onSelect(screen: Screen): void;
}

function Entry(props: { label: string; active: boolean; enabled: boolean; collapsed: boolean; onClick(): void; children: ComponentChildren }) {
  return (
    <button
      type="button"
      class={`side-entry${props.active ? ' active' : ''}`}
      disabled={!props.enabled}
      aria-current={props.active ? 'page' : undefined}
      title={props.collapsed ? props.label : undefined}
      onClick={props.onClick}
    >
      <span class="side-glyph">{props.children}</span>
      {!props.collapsed && <span class="side-label">{props.label}</span>}
    </button>
  );
}

export function SideMenu({ collapsed, active, tabs, enabled, onToggle, onSelect }: Props) {
  const entry = (label: string, screen: Screen, glyph: ComponentChildren) => (
    <Entry label={label} active={sameScreen(menuScreen(active), screen)} enabled={enabled} collapsed={collapsed} onClick={() => onSelect(screen)}>
      {glyph}
    </Entry>
  );
  const list = (label: string, which: BrowseList, glyph: ComponentChildren) => entry(label, { kind: 'browse', list: which }, glyph);

  return (
    <nav class={`side-menu${collapsed ? ' collapsed' : ''}`} aria-label="Library">
      <button
        type="button"
        class="side-toggle"
        aria-label={collapsed ? 'Expand the side menu' : 'Collapse the side menu'}
        aria-expanded={!collapsed}
        onClick={onToggle}
      >
        <SidebarIcon />
      </button>
      {entry('Home', HOME, <HomeIcon />)}
      {list('All', 'all', <GridIcon />)}
      {list('Singles', 'singles', <BookIcon />)}
      {list('Series', 'series', <LayersIcon />)}
      <hr />
      {list('Unread', 'unread', '○')}
      {list('Reading', 'reading', '◐')}
      {list('Read', 'read', '✓')}
      {tabs.length > 0 && (
        <>
          <hr />
          {!collapsed && <div class="side-heading">Libraries</div>}
          {tabs.map((tab) => (
            <Entry
              key={tab.id}
              label={tab.name}
              active={sameScreen(menuScreen(active), { kind: 'library', tab })}
              enabled={enabled}
              collapsed={collapsed}
              onClick={() => onSelect({ kind: 'library', tab })}
            >
              <span class="side-circle">{tabGlyph(tab.name)}</span>
            </Entry>
          ))}
        </>
      )}
    </nav>
  );
}
