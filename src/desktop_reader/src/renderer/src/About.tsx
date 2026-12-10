import { useEffect, useState } from 'preact/hooks';
import type { AppInfo } from '../../shared/types.ts';
import { NOTICES } from './licences.ts';
// The logo files are named for the background they were drawn for, so the dark theme takes the "light" one.
import lockupForLight from './images/lockup-dark.png';
import lockupForDark from './images/lockup-light.png';

export function About() {
  const [info, setInfo] = useState<AppInfo | null>(null);
  const [missing, setMissing] = useState(false);
  useEffect(() => {
    void window.reader.getAppInfo().then((got) => {
      setInfo(got);
      document.title = `About ${got.name}`;
    });
    const close = (event: KeyboardEvent) => event.key === 'Escape' && window.close();
    window.addEventListener('keydown', close);
    return () => window.removeEventListener('keydown', close);
  }, []);

  return (
    <main class="about">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset={lockupForDark} />
        <img class="about-logo" src={lockupForLight} alt="digib00age" />
      </picture>
      <h1>{info?.name ?? 'digib00age Reader'}</h1>
      <p class="about-version">{info ? `Version ${info.version}` : ''}</p>
      <p>
        Part of digib00age, free software under the GNU General Public Licence, version 3 or later.
        <br />
        <span class="muted">digib00age.cc</span>
      </p>

      <h2>Notices</h2>
      <p class="muted">What this app includes, and the licence each comes under.</p>
      {NOTICES.map((notice) => (
        <details key={notice.name}>
          <summary>
            {notice.name} <span class="muted">· {notice.licence}</span>
          </summary>
          <pre>{notice.text}</pre>
        </details>
      ))}
      <div class="runtime">
        <p>
          Electron {info?.electron} · Chromium {info?.chromium} · Node {info?.node}
        </p>
        <button
          class="secondary"
          onClick={() => void window.reader.openRuntimeLicences().then((ok) => setMissing(!ok))}
        >
          Show Electron and Chromium licences
        </button>
        {missing && <p class="muted">Those licence files couldn't be found next to the app.</p>}
      </div>
      <div class="about-actions">
        <button class="primary" onClick={() => window.close()}>
          Close
        </button>
      </div>
    </main>
  );
}
