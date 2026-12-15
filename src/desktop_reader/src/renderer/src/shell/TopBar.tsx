// The header, as the web's: it runs the full width of the window and stays put, with the side menu opening under it.
// The sidebar button is over the menu's own column, then the logo (which goes Home), the search field and Settings.
// The field searches the screen you are on, as the web's does; Ctrl+F (handled by the shell) focuses it. What it does
// to each screen is built with that screen.
import { useEffect, useRef } from 'preact/hooks';
import { CloseIcon, GearIcon, SearchIcon, SidebarIcon } from './icons.tsx';
import lockupForLight from '../images/lockup-dark.png';
import lockupForDark from '../images/lockup-light.png';

interface Props {
  placeholder: string;
  value: string;
  /** Whether there is anything to search yet (a server that answers). */
  enabled: boolean;
  /** Bumped by the shell each time Ctrl+F is pressed. */
  focusRequest: number;
  /** The side menu is narrow, so the logo moves up to meet it. */
  collapsed: boolean;
  /** Whether the logo can go Home (there is a server to show Home from). */
  homeEnabled: boolean;
  onToggle(): void;
  onHome(): void;
  onSettings(): void;
  onChange(value: string): void;
}

export function TopBar({ placeholder, value, enabled, focusRequest, collapsed, homeEnabled, onToggle, onHome, onSettings, onChange }: Props) {
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (focusRequest > 0) {
      input.current?.focus();
      input.current?.select();
    }
  }, [focusRequest]);

  return (
    <header class="top-bar">
      <div class="top-toggle-col">
        <button
          type="button"
          class="top-icon-btn"
          aria-label={collapsed ? 'Expand the side menu' : 'Collapse the side menu'}
          aria-expanded={!collapsed}
          title={collapsed ? 'Expand the side menu' : 'Collapse the side menu'}
          onClick={onToggle}
        >
          <SidebarIcon size={20} />
        </button>
      </div>
      <div class={`top-spacer${collapsed ? ' collapsed' : ''}`} />
      <button type="button" class="top-logo-btn" aria-label="Home" title="Home" disabled={!homeEnabled} onClick={onHome}>
        <picture>
          <source srcset={lockupForDark} media="(prefers-color-scheme: dark)" />
          <img class="top-logo" src={lockupForLight} alt="digib00age" />
        </picture>
      </button>
      <label class={`search${enabled ? '' : ' disabled'}`}>
        <span class="search-icon"><SearchIcon /></span>
        <input
          ref={input}
          type="text"
          role="searchbox"
          spellcheck={false}
          autocomplete="off"
          aria-label={placeholder}
          placeholder={placeholder}
          value={value}
          disabled={!enabled}
          onInput={(event) => onChange(event.currentTarget.value)}
          onKeyDown={(event) => {
            if (event.key !== 'Escape') return;
            // Esc clears what was typed; with nothing typed it leaves the field.
            if (value) onChange('');
            else event.currentTarget.blur();
          }}
        />
        {value ? (
          <button type="button" class="search-clear" aria-label="Clear the search" onClick={() => { onChange(''); input.current?.focus(); }}>
            <CloseIcon />
          </button>
        ) : (
          <kbd class="search-hint">Ctrl+F</kbd>
        )}
      </label>
      <button type="button" class="top-icon-btn top-gear" aria-label="Settings" title="Settings (Ctrl+,)" onClick={onSettings}>
        <GearIcon size={20} />
      </button>
    </header>
  );
}
