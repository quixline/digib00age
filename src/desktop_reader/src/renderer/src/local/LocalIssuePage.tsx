// The issue page of a comic on this PC (v2.18 Item 6, board 5 right): what its own ComicInfo.xml says, with its place and
// read state. Favourites, ratings and the reading queue are the server's, so they aren't here. A comic the server has
// opens the server's issue page instead while the server can be reached.
import { useState } from 'preact/hooks';
import type { LocalFile } from '../../../shared/types.ts';
import { Backdrop } from '../browse/Backdrop.tsx';
import { CoverMarks } from '../browse/CoverMarks.tsx';
import { barPercent } from '../browse/organise.ts';
import { FromYourServer } from './DetailsPanel.tsx';
import { placePercent, placeState } from './localfiles.ts';
import { localIssueLine, localIssueTitle, localReadLabel, onThisPcLine, ratedLine, serverOnlyNote } from './localissue.ts';
import '../browse/detail.css';

interface Props {
  /** Null once the comic is no longer on the list. */
  file: LocalFile | null;
  server: boolean;
  onBack(): void;
  onRead(file: LocalFile): void;
  onMark(file: LocalFile, read: boolean): Promise<void>;
}

export function LocalIssuePage({ file, server, onBack, onRead, onMark }: Props) {
  const [busy, setBusy] = useState(false);
  const top = <div class="detail-top"><button type="button" class="pill-btn" onClick={onBack}>← Local files</button></div>;
  if (!file) {
    return (
      <div class="detail">
        {top}
        <div class="browse-state"><h2>Not on the list any more</h2><p>This comic has been taken off the Local files list.</p></div>
      </div>
    );
  }
  const info = file.comicInfo;
  const state = placeState(file);
  const isRead = state === 'read';
  const line = localIssueLine(info);
  const credits = ([['Writer', info?.writer], ['Artist', info?.artist]] as const).filter(([, name]) => !!name);
  const canRead = file.supported && !file.missing;

  async function mark() {
    setBusy(true);
    await onMark(file as LocalFile, !isRead);
    setBusy(false);
  }

  return (
    <div class="detail">
      <Backdrop cover={file.cover} height={440} issue />
      {top}
      {(file.missing || file.unreadable) && (
        <p class="stale bad-note" role="alert">{file.missing ? "Can't find this file. It may have been moved, renamed or deleted." : `${file.unreadable!.short}. ${file.unreadable!.sentence}`}</p>
      )}
      <div class="issue-layout">
        <div class="issue-side">
          <div class="big-cover">
            {file.cover ? <img src={file.cover} alt="" draggable={false} /> : <span class="no-cover">{file.title}</span>}
            <CoverMarks favourite={file.fromServer?.favourite} percent={file.supported ? barPercent(state, placePercent(file)) : null} />
          </div>
          <div class="issue-actions">
            <button type="button" class="pill-action primary" disabled={!canRead} onClick={() => onRead(file)}>{localReadLabel(file)}</button>
            <button type="button" class="pill-action" aria-pressed={isRead} disabled={busy || file.fingerprint === null || !file.supported} onClick={() => void mark()}>{isRead ? '✓ Read' : 'Mark as Read'}</button>
            <div class="server-only-note">{serverOnlyNote(file, server)}</div>
          </div>
        </div>
        <div class="issue-main">
          <h1>{localIssueTitle(file)}</h1>
          {(info?.number || info?.format) && (
            <div class="pills">
              {info.number && <span class="badge neutral">#{info.number}</span>}
              {info.format && <span class="badge outline">{info.format}</span>}
            </div>
          )}
          {line && <div class="head-line">{line}</div>}
          <section class="on-this-pc" aria-label="On this PC">
            <div class="folder-eyebrow">On this PC</div>
            <b>{file.fileName}</b>
            <div>{onThisPcLine(file, server)}</div>
          </section>
          {server && file.fromServer && <div class="from-server-wrap"><FromYourServer from={file.fromServer} /></div>}
          {info && info.genres.length > 0 && <div class="tags">{info.genres.map((g) => <span class="tag" key={g}>{g}</span>)}</div>}
          {info?.summary && (
            <>
              <div class="eyebrow">Summary</div>
              <p class="summary">{info.summary}</p>
            </>
          )}
          {credits.length > 0 && (
            <>
              <div class="eyebrow">Credits</div>
              {credits.map(([label, name]) => (
                <div class="credit" key={label}><span>{label}</span><div>{name}</div></div>
              ))}
            </>
          )}
          <div class="rated">{ratedLine(file)}</div>
        </div>
      </div>
    </div>
  );
}
