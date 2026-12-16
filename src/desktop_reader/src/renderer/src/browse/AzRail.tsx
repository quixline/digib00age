// The alphabet down the right of a list sorted A-Z. A letter goes to its first title, which the list rings.
import { useLayoutEffect, useRef, useState } from 'preact/hooks';
import type { RefObject } from 'preact';
import type { RailLetter } from './az.ts';

/**
 * The letter last jumped to. After each jump the ringed card (`.az-target` inside [root]) is scrolled to, once the page
 * holding it has been drawn.
 */
export function useAzJump(root: RefObject<HTMLElement | null>) {
  const [jump, setJump] = useState<{ letter: string } | null>(null);
  useLayoutEffect(() => {
    if (jump) root.current?.querySelector('.az-target')?.scrollIntoView({ block: 'start' });
  }, [jump]);
  return {
    picked: jump?.letter ?? null,
    pick: (letter: string) => setJump({ letter }),
    clear: () => setJump(null),
  };
}

interface Props {
  rail: RailLetter[];
  /** The letters on the page shown. */
  here: ReadonlySet<string>;
  picked: string | null;
  onJump(letter: string): void;
}

export function AzRail({ rail, here, picked, onJump }: Props) {
  const nav = useRef<HTMLElement>(null);
  const [place, setPlace] = useState<{ top: number; height: number; right: number } | null>(null);

  // Fixed beside the scrolling screen, left of its scrollbar, and as tall as it.
  useLayoutEffect(() => {
    const screen = nav.current?.closest('.screen');
    if (!screen) return;
    const measure = () => {
      const box = screen.getBoundingClientRect();
      if (box.height === 0) return;
      setPlace({ top: box.top, height: box.height, right: window.innerWidth - (box.left + screen.clientWidth) });
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(screen);
    return () => observer.disconnect();
  }, []);

  return (
    <nav class="az-rail" ref={nav} aria-label="Jump to a letter" style={place ? { top: `${place.top}px`, height: `${place.height}px`, right: `${place.right + 1}px` } : { visibility: 'hidden' }}>
      {rail.map(({ letter, present }) => (
        <button
          key={letter}
          type="button"
          class={`${here.has(letter) ? 'here' : ''}${picked === letter ? ' picked' : ''}`}
          aria-label={letter === '#' ? 'Jump to numbers and symbols' : `Jump to ${letter}`}
          disabled={!present}
          onClick={() => onJump(letter)}
        >
          {letter}
        </button>
      ))}
    </nav>
  );
}
