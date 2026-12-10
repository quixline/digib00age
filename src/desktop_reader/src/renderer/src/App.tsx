import { useEffect, useState } from 'preact/hooks';
import type { AppInfo } from '../../shared/types.ts';
import { About } from './About.tsx';

declare global {
  interface Window {
    reader: import('../../shared/types.ts').ReaderApi;
  }
}

// The foundation window: it only shows that the app, the bridge and the theme are wired together.
function Foundation() {
  const [info, setInfo] = useState<AppInfo | null>(null);
  useEffect(() => {
    void window.reader.getAppInfo().then(setInfo);
  }, []);

  return (
    <main class="placeholder">
      <h1 class="wordmark">digib00age</h1>
      <p>{info ? `${info.name} · version ${info.version}` : ''}</p>
    </main>
  );
}

// The About window loads this same page with #about.
export function App() {
  return location.hash === '#about' ? <About /> : <Foundation />;
}
