import { useEffect, useState } from 'preact/hooks';
import type { OpenComic } from '../../shared/types.ts';
import { About } from './About.tsx';
import { DropZone } from './local/DropZone.tsx';
import { Reader } from './reader/Reader.tsx';
import { HOME } from './shell/screens.ts';
import type { Detail, Screen } from './shell/screens.ts';
import { Shell } from './shell/Shell.tsx';

declare global {
  interface Window {
    reader: import('../../shared/types.ts').ReaderApi;
  }
}

// The main window: the reader while a comic is open, and otherwise the library screens. The screen is kept here
// so that leaving the reader returns to where you were.
function Main() {
  const [comic, setComic] = useState<OpenComic | null>(null);
  const [screen, setScreen] = useState<Screen>(HOME);
  // The series or issue pages open over the screen, and a count that says a comic has been read since.
  const [detail, setDetail] = useState<Detail[]>([]);
  const [refresh, setRefresh] = useState(0);
  useEffect(() => {
    const stop = window.reader.onComicOpened(setComic);
    // Listening now: a comic named on the command line can be handed over.
    void window.reader.rendererReady();
    return stop;
  }, []);
  return (
    <>
      {comic ? (
        <Reader
          key={comic.key}
          comic={comic}
          onBack={() => {
            setComic(null);
            setRefresh((n) => n + 1);
            void window.reader.closeComic();
          }}
        />
      ) : (
        <Shell screen={screen} onScreen={setScreen} detail={detail} onDetail={setDetail} refresh={refresh} />
      )}
      <DropZone />
    </>
  );
}

// The About window loads this same page with #about.
export function App() {
  return location.hash === '#about' ? <About /> : <Main />;
}
