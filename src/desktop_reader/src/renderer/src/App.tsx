import { useEffect, useState } from 'preact/hooks';
import type { AppInfo, OpenComic } from '../../shared/types.ts';
import { About } from './About.tsx';
import { Reader } from './reader/Reader.tsx';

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
      <button class="primary" onClick={() => void window.reader.openFile()}>Open a comic…</button>
    </main>
  );
}

// The main window: the reader while a comic is open, and until the library screens exist, the start page.
function Main() {
  const [comic, setComic] = useState<OpenComic | null>(null);
  useEffect(() => window.reader.onComicOpened(setComic), []);
  if (!comic) return <Foundation />;
  return (
    <Reader
      key={comic.key}
      comic={comic}
      onBack={() => {
        setComic(null);
        void window.reader.closeComic();
      }}
    />
  );
}

// The About window loads this same page with #about.
export function App() {
  return location.hash === '#about' ? <About /> : <Main />;
}
