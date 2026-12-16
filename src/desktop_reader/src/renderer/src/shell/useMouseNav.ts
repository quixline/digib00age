// The mouse's two side buttons, Back and Forward (v2.14 Item 2). Listened for while the screen that uses it is shown.
import { useEffect, useRef } from 'preact/hooks';

const BACK = 3;
const FORWARD = 4;

export function useMouseNav(onBack: () => void, onForward?: () => void): void {
  const latest = useRef({ onBack, onForward });
  latest.current = { onBack, onForward };
  useEffect(() => {
    // The browser's own use of these buttons is stopped on the press as well as the release.
    const press = (event: MouseEvent) => {
      if (event.button === BACK || event.button === FORWARD) event.preventDefault();
    };
    const release = (event: MouseEvent) => {
      if (event.button !== BACK && event.button !== FORWARD) return;
      event.preventDefault();
      if (event.button === BACK) latest.current.onBack();
      else latest.current.onForward?.();
    };
    window.addEventListener('mousedown', press);
    window.addEventListener('mouseup', release);
    return () => {
      window.removeEventListener('mousedown', press);
      window.removeEventListener('mouseup', release);
    };
  }, []);
}
