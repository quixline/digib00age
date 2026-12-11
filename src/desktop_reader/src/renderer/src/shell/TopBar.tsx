// The top bar: the logo, and the search field. The field searches the screen you are on, as the web's does;
// Ctrl+F (handled by the shell) focuses it. What it does to each screen is built with that screen.
import { useEffect, useRef } from 'preact/hooks';
import { CloseIcon, SearchIcon } from './icons.tsx';
import lockupForLight from '../images/lockup-dark.png';
import lockupForDark from '../images/lockup-light.png';

interface Props {
  placeholder: string;
  value: string;
  /** Whether there is anything to search yet (a server that answers). */
  enabled: boolean;
  /** Bumped by the shell each time Ctrl+F is pressed. */
  focusRequest: number;
  onChange(value: string): void;
}

export function TopBar({ placeholder, value, enabled, focusRequest, onChange }: Props) {
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (focusRequest > 0) {
      input.current?.focus();
      input.current?.select();
    }
  }, [focusRequest]);

  return (
    <header class="top-bar">
      <picture>
        <source srcset={lockupForDark} media="(prefers-color-scheme: dark)" />
        <img class="top-logo" src={lockupForLight} alt="digib00age" />
      </picture>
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
    </header>
  );
}
