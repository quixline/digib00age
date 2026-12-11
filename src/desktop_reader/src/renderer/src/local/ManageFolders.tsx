// Manage folders, as drawn in board 11: the folders digib00age watches, with how many comics each holds and when it was last
// listed, and the buttons to add one, list them again, or take one off the list. Taking a folder off the list touches
// nothing on disk, and the places saved for its comics are kept.
import { useEffect, useRef, useState } from 'preact/hooks';
import { Icon } from '../reader/icons.tsx';
import { FolderIcon } from '../shell/icons.tsx';
import { addFolderMessage, folderLine, plainError } from './folders.ts';
import { useFolders } from './useFolders.ts';
import './local.css';

export function ManageFolders({ onClose }: { onClose(): void }) {
  const { folders, now } = useFolders();
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const dialog = useRef<HTMLDivElement>(null);
  const done = useRef<HTMLButtonElement>(null);
  useEffect(() => done.current?.focus(), []);

  const scanning = folders?.some((f) => f.scanning) ?? false;

  async function add() {
    setBusy(true);
    setProblem(null);
    try {
      setProblem(addFolderMessage(await window.reader.addFolder()));
    } catch (error) {
      setProblem(plainError(error));
    }
    setBusy(false);
  }

  async function remove(tree: string) {
    setProblem(null);
    try {
      await window.reader.removeFolder(tree);
    } catch (error) {
      setProblem(plainError(error));
    }
  }

  async function scan() {
    setProblem(null);
    try {
      await window.reader.scanNow();
    } catch (error) {
      setProblem(plainError(error));
    }
  }

  // Esc leaves, and Tab stays inside the dialog.
  function onKeyDown(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.preventDefault();
      onClose();
    } else if (event.key === 'Tab') {
      const items = Array.from(dialog.current?.querySelectorAll<HTMLElement>('button:not([disabled])') ?? []);
      const first = items[0];
      const last = items[items.length - 1];
      if (event.shiftKey && document.activeElement === first) (event.preventDefault(), last?.focus());
      else if (!event.shiftKey && document.activeElement === last) (event.preventDefault(), first?.focus());
    }
  }

  return (
    <div class="overlay" onKeyDown={onKeyDown}>
      <div class="dialog folders-dialog" role="dialog" aria-modal="true" aria-labelledby="folders-title" ref={dialog}>
        <div>
          <h2 id="folders-title">Manage folders</h2>
          <p class="folders-intro">
            digib00age reads comics where they are, so nothing is copied or moved. Folders are checked again whenever you come back to this window.
          </p>
        </div>

        <ul class="folder-list" aria-label="Watched folders">
          {folders === null && <li class="folder-empty">Looking…</li>}
          {folders?.length === 0 && <li class="folder-empty">No folders yet. Add one and its comics are listed, with covers, as they are found.</li>}
          {folders?.map((folder) => (
            <li key={folder.tree} class={`folder-row${folder.reachable ? '' : ' away'}`}>
              <span class="folder-icon"><FolderIcon /></span>
              <div class="folder-text">
                <div class="folder-name" title={folder.tree}>{folder.tree}</div>
                <div class="folder-line">{folderLine(folder, now)}</div>
              </div>
              {folder.scanning ? (
                <div class="folder-progress" role="progressbar" aria-label={`Scanning ${folder.tree}`}><span /></div>
              ) : (
                <button type="button" class="folder-remove" aria-label={`Remove ${folder.tree}`} onClick={() => void remove(folder.tree)}>
                  Remove
                </button>
              )}
            </li>
          ))}
        </ul>

        {problem && <p class="bad" role="alert">{problem}</p>}

        <div class="folders-actions">
          <button type="button" class="pill outline" disabled={busy} onClick={() => void add()}>
            <Icon size={16}><path d="M12 5v14M5 12h14" /></Icon>
            Add a folder…
          </button>
          <div class="actions">
            <button type="button" class="pill quiet link" disabled={scanning || busy || !folders?.length} onClick={() => void scan()}>
              <Icon size={15}><path d="M21 12a9 9 0 1 1-3-6.7L21 8" /><path d="M21 3v5h-5" /></Icon>
              Scan now
            </button>
            <button type="button" class="pill primary" ref={done} onClick={onClose}>Done</button>
          </div>
        </div>
      </div>
    </div>
  );
}
