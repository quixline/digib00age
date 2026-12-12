// The comics on the Local files page: a card in the grid, a row in the list, and a folder as either. Clicking selects (the
// details panel opens); Enter or a double click reads.
import type { LocalFile } from '../../../shared/types.ts';
import { Icon } from '../reader/icons.tsx';
import { FolderIcon } from '../shell/icons.tsx';
import { Heart } from './marks.tsx';
import { cardLine, folderCountWords, placePercent, placeState, sizeWords } from './localfiles.ts';
import type { CardTone, FolderItem } from './localfiles.ts';

interface FileProps {
  file: LocalFile;
  server: boolean;
  selected: boolean;
  onSelect(file: LocalFile): void;
  onRead(file: LocalFile): void;
  /** Shows where the comic is (its folders), as in a search across every folder. */
  showPath?: boolean;
}

function Dot({ tone }: { tone: CardTone }) {
  if (tone === 'problem') {
    return (
      <span class="tone-problem" aria-hidden="true">
        <Icon size={13}><circle cx="12" cy="12" r="9" /><path d="M12 11v5M12 7.5v.01" /></Icon>
      </span>
    );
  }
  if (tone === 'checking') return <span class="spinner tiny" aria-hidden="true" />;
  return <span class={`tone-dot dot-${tone}`} aria-hidden="true" />;
}

function Cover({ file, large, heart }: { file: LocalFile; large?: boolean; heart?: boolean }) {
  const state = placeState(file);
  const percent = placePercent(file);
  return (
    <div class={`cover${large ? ' large' : ''}${file.supported ? '' : ' cannot'}`}>
      {file.cover ? <img src={file.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="no-cover">{file.title}</span>}
      {heart && file.fromServer?.favourite && <span class="heart-mark" title="Favourite" role="img" aria-label="Favourite"><Heart size={12} /></span>}
      {file.supported && state === 'read' && <span class="read-dot done" title="Read" aria-label="Read" />}
      {file.supported && percent > 0 && percent < 100 && (
        <span class="progress" role="img" aria-label={`${percent}% read`}><span style={{ width: `${percent}%` }} /></span>
      )}
    </div>
  );
}

function opening(file: LocalFile, onSelect: (f: LocalFile) => void, onRead: (f: LocalFile) => void) {
  return {
    role: 'button' as const,
    tabIndex: 0,
    onClick: () => onSelect(file),
    onDblClick: () => onRead(file),
    onKeyDown: (event: KeyboardEvent) => {
      if (event.key === 'Enter') {
        event.preventDefault();
        onRead(file);
      } else if (event.key === ' ') {
        event.preventDefault();
        onSelect(file);
      }
    },
  };
}

export function LocalCard({ file, server, selected, onSelect, onRead, showPath }: FileProps) {
  const line = cardLine(file, server);
  return (
    <div class={`card openable local-card${selected ? ' selected' : ''}`} aria-pressed={selected} {...opening(file, onSelect, onRead)}>
      <Cover file={file} heart />
      <div class="card-title" title={file.fileName}>{file.title}</div>
      <div class={`card-status status-${line.tone}`}><Dot tone={line.tone} /><span>{line.text}</span></div>
      {showPath && <div class="card-where" title={file.where}>{file.folder ? file.where.replace(/^On this PC · /, '') : 'Opened on its own'}</div>}
    </div>
  );
}

export function LocalRow({ file, server, selected, onSelect, onRead, showPath }: FileProps) {
  const line = cardLine(file, server);
  const detail = [file.pageCount ? `${file.pageCount} pages` : null, sizeWords(file.size)].filter(Boolean).join(' · ');
  return (
    <div class={`row openable local-row${selected ? ' selected' : ''}${placeState(file) === 'read' ? ' is-read' : ''}`} aria-pressed={selected} {...opening(file, onSelect, onRead)}>
      <span class={`row-stripe${placeState(file) === 'read' ? '' : ' live'}`} />
      <Cover file={file} large />
      <div class="row-body">
        <div class="row-title">
          <span title={file.fileName}>{file.title}</span>
          {file.fromServer?.favourite && <span class="row-heart" title="Favourite" role="img" aria-label="Favourite"><Heart size={13} /></span>}
        </div>
        <div class="row-head">{file.fileName}{detail ? ` · ${detail}` : ''}</div>
        <div class={`card-status status-${line.tone}`}><Dot tone={line.tone} /><span>{line.text}</span></div>
        {showPath && <div class="row-credits" title={file.where}>{file.folder ? file.where.replace(/^On this PC · /, '') : 'Opened on its own'}</div>}
      </div>
    </div>
  );
}

interface FolderProps {
  folder: FolderItem;
  onOpen(folder: FolderItem): void;
}

function openingFolder(folder: FolderItem, onOpen: (f: FolderItem) => void) {
  return {
    role: 'button' as const,
    tabIndex: 0,
    onClick: () => onOpen(folder),
    onKeyDown: (event: KeyboardEvent) => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        onOpen(folder);
      }
    },
  };
}

export function FolderTile({ folder, onOpen }: FolderProps) {
  return (
    <div class="card openable folder-card" {...openingFolder(folder, onOpen)}>
      <div class="cover">
        {folder.cover ? <img src={folder.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="folder-mark"><FolderIcon size={56} /></span>}
      </div>
      <div class="card-title" title={folder.name}>{folder.name}</div>
      <div class={`card-meta${folder.reachable ? '' : ' tone-problem'}`}>{folderCountWords(folder)}</div>
    </div>
  );
}

export function FolderLine({ folder, onOpen }: FolderProps) {
  return (
    <div class="row openable folder-row" {...openingFolder(folder, onOpen)}>
      <span class="row-stripe" />
      <div class="cover large">
        {folder.cover ? <img src={folder.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="folder-mark"><FolderIcon size={28} /></span>}
      </div>
      <div class="row-body">
        <div class="row-title"><span title={folder.name}>{folder.name}</span></div>
        <div class={`row-head${folder.reachable ? '' : ' tone-problem'}`}>{folderCountWords(folder)}</div>
      </div>
    </div>
  );
}
