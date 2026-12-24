// The panel beside the list for the comic you chose (boards 09 and 28): what is known about it, how it stands, and what can
// be done. A comic in a watched folder can't be taken off the list one by one: its folder owns it.
import { useState } from 'preact/hooks';
import type { LocalFile } from '../../../shared/types.ts';
import { Icon } from '../reader/icons.tsx';
import { asOfWords, placePercent, placeState, placeWords, serverRows, sizeWords, statusNote } from './localfiles.ts';
import { ServerIcon, Stars } from './marks.tsx';
import { CoverMarks } from '../browse/CoverMarks.tsx';
import { barPercent } from '../browse/organise.ts';
import { StarIcon } from '../shell/icons.tsx';

interface Props {
  file: LocalFile;
  server: boolean;
  onRead(file: LocalFile): void;
  /** Opens the comic's issue page (v2.18 Item 6). */
  onIssuePage(file: LocalFile): void;
  onMark(file: LocalFile, read: boolean): Promise<void>;
  onShowInFolder(file: LocalFile): void;
  onRemove(file: LocalFile): void;
  onCheck(): void;
  onManageFolders(): void;
  onClose(): void;
}

/** What the server last said about this comic (board 31). Read-only: favourite, rating and queue are changed on the server, the web or the tablet. */
export function FromYourServer({ from }: { from: NonNullable<LocalFile['fromServer']> }) {
  const asOf = asOfWords(from.checkedAt);
  return (
    <section class="server-box" aria-label="From your server">
      <h3><ServerIcon /><span>From your server</span></h3>
      <dl>
        {serverRows(from).map((row) => (
          <div key={row.label}>
            <dt>{row.label}</dt>
            <dd class={row.kind === 'muted' ? 'muted' : undefined}>
              {row.kind === 'favourite' && <span class="row-star"><StarIcon size={14} /></span>}
              {row.kind === 'stars' ? <Stars rating={Number(row.value)} /> : row.value}
            </dd>
          </div>
        ))}
      </dl>
      {asOf && <div class="as-of">{asOf}</div>}
      {from.stale && (
        <div class="stale" role="status">
          <Icon size={14}><circle cx="12" cy="12" r="9" /><path d="M12 11v5M12 7.5v.01" /></Icon>
          <span>The server can’t be reached, so this may be out of date.</span>
        </div>
      )}
    </section>
  );
}

export function DetailsPanel({ file, server, onRead, onIssuePage, onMark, onShowInFolder, onRemove, onCheck, onManageFolders, onClose }: Props) {
  const [busy, setBusy] = useState(false);
  const note = statusNote(file, server);
  const state = placeState(file);
  const percent = placePercent(file);
  const rows: [string, string][] = [];
  const size = sizeWords(file.size);
  if (size) rows.push(['Size', size]);
  if (file.pageCount) rows.push(['Pages', String(file.pageCount)]);
  if (file.supported && file.pageCount) rows.push(['Your place', placeWords(file)]);

  async function mark() {
    setBusy(true);
    await onMark(file, state !== 'read');
    setBusy(false);
  }

  return (
    <aside class="local-panel" aria-label={`About ${file.title}`}>
      <button type="button" class="panel-close" aria-label="Close the panel" onClick={onClose}>
        <Icon size={14}><path d="M6 6l12 12M18 6L6 18" /></Icon>
      </button>
      <div class="panel-head">
        <div class={`cover${file.supported ? '' : ' cannot'}`}>
          {file.cover ? <img src={file.cover} alt="" draggable={false} /> : <span class="no-cover">{file.title}</span>}
          <CoverMarks favourite={file.fromServer?.favourite} percent={file.supported ? barPercent(state, percent) : null} />
        </div>
        <div class="panel-name">
          <h2>{file.title}</h2>
          <div class="panel-path">{file.location}</div>
        </div>
      </div>
      {rows.length > 0 && (
        <dl class="panel-rows">
          {rows.map(([name, value]) => (
            <div key={name}><dt>{name}</dt><dd>{value}</dd></div>
          ))}
        </dl>
      )}
      <div class={`panel-note ${note.tone}`}>
        <b>{note.title}</b> {note.text}
      </div>
      {server && file.fromServer && <FromYourServer from={file.fromServer} />}
      <button type="button" class="pill primary wide" disabled={!file.supported || file.missing} onClick={() => onRead(file)}>Read</button>
      <button type="button" class="pill outline wide" onClick={() => onIssuePage(file)}>
        Issue page
        <Icon size={15}><path d="M9 6l6 6-6 6" /></Icon>
      </button>
      <button type="button" class="pill outline wide" disabled={busy || file.fingerprint === null || !file.supported} onClick={() => void mark()}>
        {state === 'read' ? 'Mark as unread' : 'Mark as read'}
      </button>
      {file.missing && file.folder !== null && (
        <button type="button" class="pill outline wide" onClick={onCheck}>Check folders now</button>
      )}
      {!file.missing && (
        <button type="button" class="pill outline wide" onClick={() => onShowInFolder(file)}>
          <Icon size={15}><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" /><path d="M12 11v5M9.5 13.5L12 11l2.5 2.5" /></Icon>
          Show in folder
        </button>
      )}
      <div class="panel-foot">
        {file.folder === null ? (
          <>
            <button type="button" class="link-quiet" onClick={() => onRemove(file)}>Remove from list</button>
            <div>The file itself is kept. Its place is kept too, and comes back if you open it again.</div>
          </>
        ) : (
          <div>
            This file is in a folder you added. To take it off the list, remove that folder in{' '}
            <span class="no-break"><button type="button" class="link" onClick={onManageFolders}>Manage folders</button>.</span>
          </div>
        )}
      </div>
    </aside>
  );
}
