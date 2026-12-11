import { useEffect, useRef, useState } from 'preact/hooks';
import { Check, ChevronDown } from '../reader/icons.tsx';

export interface Choice {
  value: string;
  label: string;
}

interface Props {
  label: string;
  choices: Choice[];
  value: string;
  /** Lit up like a filter that is in use. */
  active?: boolean;
  disabled?: boolean;
  onChoose(value: string): void;
}

/** A button that opens a short list to choose from, with a tick on the current choice. Arrow keys, Enter and Esc work. */
export function Dropdown({ label, choices, value, active, disabled, onChoose }: Props) {
  const [open, setOpen] = useState(false);
  const [focus, setFocus] = useState(0);
  const root = useRef<HTMLDivElement>(null);
  const button = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!open) return;
    const away = (event: MouseEvent) => {
      if (!root.current?.contains(event.target as Node)) setOpen(false);
    };
    window.addEventListener('mousedown', away);
    return () => window.removeEventListener('mousedown', away);
  }, [open]);

  function show() {
    setFocus(Math.max(0, choices.findIndex((c) => c.value === value)));
    setOpen(true);
  }
  function choose(index: number) {
    setOpen(false);
    button.current?.focus();
    onChoose(choices[index].value);
  }
  function onKey(event: KeyboardEvent) {
    if (!open) {
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        show();
      }
      return;
    }
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      setOpen(false);
    } else if (event.key === 'ArrowDown') {
      event.preventDefault();
      setFocus((focus + 1) % choices.length);
    } else if (event.key === 'ArrowUp') {
      event.preventDefault();
      setFocus((focus - 1 + choices.length) % choices.length);
    } else if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault();
      choose(focus);
    } else if (event.key === 'Tab') {
      setOpen(false);
    }
  }

  return (
    <div class="dropdown" ref={root} onKeyDown={onKey}>
      <button
        type="button"
        ref={button}
        class={`bar-item${active ? ' active' : ''}`}
        aria-haspopup="listbox"
        aria-expanded={open}
        disabled={disabled}
        onClick={() => (open ? setOpen(false) : show())}
      >
        {label}
        <ChevronDown size={13} />
      </button>
      {open && (
        <ul class="dropdown-panel" role="listbox" aria-label={label}>
          {choices.map((choice, i) => (
            <li
              key={choice.value}
              role="option"
              aria-selected={choice.value === value}
              class={`${i === focus ? 'focus' : ''}${choice.value === value ? ' chosen' : ''}`}
              onMouseEnter={() => setFocus(i)}
              onClick={() => choose(i)}
            >
              <span class="tick">{choice.value === value && <Check size={14} />}</span>
              {choice.label}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
