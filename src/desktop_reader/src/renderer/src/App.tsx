import { useEffect, useRef, useState } from 'preact/hooks';
import type { OpenComic } from '../../shared/types.ts';
import { About } from './About.tsx';
import { Shortcuts } from './Shortcuts.tsx';
import { DropZone } from './local/DropZone.tsx';
import { Reader } from './reader/Reader.tsx';
import { closeHelp, startAt, visit } from './shell/history.ts';
import type { History } from './shell/history.ts';
import { HOME } from './shell/screens.ts';
import { Shell } from './shell/Shell.tsx';
import { useMouseNav } from './shell/useMouseNav.ts';
import { useSettings } from './shell/useSettings.ts';

declare global {
  interface Window {
    reader: import('../../shared/types.ts').ReaderApi;
  }
}

// The main window: the reader while a comic is open, and otherwise the library screens. Where you are and where you
// have been is kept here, so that leaving the reader returns to where you were.
function Main() {
  const [comic, setComic] = useState<OpenComic | null>(null);
  const [history, setHistory] = useState<History>(() => startAt({ screen: HOME, detail: [] }));
  // A count that says a comic has been read since the lists were asked for.
  const [refresh, setRefresh] = useState(0);
  const reading = useRef(false);
  reading.current = comic !== null;
  const leaveReader = () => {
    reading.current = false;
    setComic(null);
    setRefresh((n) => n + 1);
  };

  useEffect(() => {
    const stop = window.reader.onComicOpened((opened) => {
      // Welcome and the guide are left behind by the comic that takes over from them.
      setHistory(closeHelp);
      setComic(opened);
    });
    // Help > Welcome, from the library screens or over a comic, which the app has already closed.
    const stopWelcome = window.reader.onShowWelcome(() => {
      if (reading.current) leaveReader();
      setHistory((h) => visit(h, { ...h.now, welcome: true }));
    });
    const stopGuide = window.reader.onShowGuide(() => {
      if (reading.current) leaveReader();
      setHistory((h) => visit(h, { ...h.now, guide: true }));
    });
    // Listening now: a comic named on the command line can be handed over.
    void window.reader.rendererReady();
    return () => {
      stop();
      stopWelcome();
      stopGuide();
    };
  }, []);

  // Another server has other libraries and issues, so there is nothing to go back or on to.
  const settings = useSettings();
  // Going offline (v2.18 Item 5) closes the server's pages too.
  const server = settings === null ? undefined : settings.offline ? `offline:${settings.server}` : settings.server;
  const lastServer = useRef(server);
  useEffect(() => {
    // The guide stays up: it is what says to type the address in.
    if (lastServer.current !== undefined && server !== lastServer.current) setHistory((h) => startAt({ screen: h.now.screen, detail: [], guide: h.now.guide }));
    lastServer.current = server;
  }, [server]);

  const closeReader = () => {
    leaveReader();
    void window.reader.closeComic();
  };

  return (
    <>
      {comic ? (
        <>
          <MouseBack onBack={closeReader} />
          <Reader key={comic.key} comic={comic} onBack={closeReader} />
        </>
      ) : (
        <Shell history={history} onHistory={setHistory} refresh={refresh} />
      )}
      <DropZone />
    </>
  );
}

/** The mouse's Back button over a comic leaves it, as the reader's Back button does. */
function MouseBack({ onBack }: { onBack(): void }) {
  useMouseNav(onBack);
  return null;
}

// The About and Keyboard shortcuts windows load this same page with #about and #shortcuts.
export function App() {
  if (location.hash === '#shortcuts') return <Shortcuts />;
  return location.hash === '#about' ? <About /> : <Main />;
}
