// The welcome screen, as drawn in boards 03 and 25: what the app can do before there is a server. When a digib00age
// library answers on this PC (asked once, by the app), it is offered as "Use it"; nothing is connected until it is chosen.
import { useEffect, useState } from 'preact/hooks';
import type { ComponentChildren } from 'preact';
import type { LocalServer } from '../../../shared/types.ts';
import { plainError } from '../local/folders.ts';
import { ChevronDown } from '../reader/icons.tsx';
import { FileIcon, FolderIcon, ServerIcon } from './icons.tsx';
import lockupForLight from '../images/lockup-dark.png';
import lockupForDark from '../images/lockup-light.png';

interface Props {
  /** Set when the screen was asked for while there is a server: goes back to where you were. */
  onBack?(): void;
  /** Opens Settings, where the server's address is typed. */
  onConnect(): void;
  /** A folder was added, so Local files should take over even if the welcome screen was asked for. */
  onFolderAdded(): void;
}

export function Welcome({ onBack, onConnect, onFolderAdded }: Props) {
  const [found, setFound] = useState<LocalServer | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    void window.reader.findLocalServer().then((server) => live && setFound(server));
    return () => {
      live = false;
    };
  }, []);

  async function useFound() {
    if (!found) return;
    const result = await window.reader.updateSettings({ server: found.address });
    if (!result.ok) setProblem(result.message);
  }

  async function addFolder() {
    setProblem(null);
    try {
      // Once a folder is added there is something on this PC, so the shell shows Local files, with its comics as they are found.
      const { result } = await window.reader.addFolder();
      if (result === 'added') onFolderAdded();
    } catch (error) {
      setProblem(plainError(error));
    }
  }

  return (
    <div class="welcome">
      {onBack && <button type="button" class="pill-btn welcome-back" onClick={onBack}>← Back</button>}
      <div class="welcome-inner">
        <picture>
          <source srcset={lockupForDark} media="(prefers-color-scheme: dark)" />
          <img class="welcome-logo" src={lockupForLight} alt="digib00age" />
        </picture>
        <div class="welcome-title">
          <h1>Read your comics on this PC.</h1>
          <p>Open a comic, point digib00age at a folder, or connect to your digib00age server to bring in your whole library.</p>
        </div>
        {found && (
          <div class="found" role="status">
            <span class="found-icon"><ServerIcon size={18} /></span>
            <div class="found-text">
              <strong>Found a digib00age server on this PC</strong>
              <span>
                {found.address} · {found.tabs} Libraries tab{found.tabs === 1 ? '' : 's'}. Nothing is connected until you choose.
              </span>
            </div>
            <button type="button" class="primary pill" onClick={() => void useFound()}>Use it</button>
          </div>
        )}
        {problem && <p class="found-problem" role="alert">{problem}</p>}
        <div class="welcome-cards">
          <Card icon={<FileIcon />} title="Open a comic" text="Choose a comic file to start reading straight away. Your place is remembered.">
            <button type="button" class="primary pill" onClick={() => void window.reader.openFile()}>
              Open a comic… <kbd>Ctrl+O</kbd>
            </button>
          </Card>
          <Card icon={<FolderIcon />} title="Add a folder" text="digib00age reads comics where they are and keeps a list. Nothing is copied or moved.">
            <button type="button" class="pill" onClick={() => void addFolder()}>
              Add a folder…
            </button>
          </Card>
          <Card icon={<ServerIcon />} title="Connect to a server" text="Bring in your whole library, with your Libraries tabs and reading progress kept in step.">
            <button type="button" class="pill" onClick={onConnect}>
              Connect… <kbd>Ctrl+,</kbd>
            </button>
          </Card>
        </div>
        <div class="welcome-drop"><ChevronDown size={16} />Or drop a .cbz or .cbr comic anywhere in this window</div>
        <p class="welcome-foot">Everything here is also in the File and Options menus.</p>
      </div>
    </div>
  );
}

function Card({ icon, title, text, children }: { icon: ComponentChildren; title: string; text: string; children: ComponentChildren }) {
  return (
    <div class="welcome-card">
      <span class="welcome-card-icon">{icon}</span>
      <h2>{title}</h2>
      <p>{text}</p>
      {children}
    </div>
  );
}
