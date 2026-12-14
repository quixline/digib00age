// One issue: its cover, details and credits, with the Read button that opens it in the reader, and the read,
// favourite and star-rating controls. Previous and Next step through the series from here.
import { useState } from 'preact/hooks';
import type { IssueDetail } from '../../../shared/types.ts';
import { Backdrop } from './Backdrop.tsx';
import { CoverMarks } from './CoverMarks.tsx';
import { barPercent, stripProgress } from './organise.ts';
import { plainProblem } from './problem.ts';
import { Loading, Trouble } from './States.tsx';
import { useRemote } from './useRemote.ts';
import './detail.css';

interface Props {
  server: string;
  id: number;
  refresh: number;
  onBack(): void;
  /** Steps to the previous or next issue in this series, in place of this page. */
  onNavigate(id: number): void;
  onChanged(): void;
}

export function readLabel(issue: Pick<IssueDetail, 'readStatus'>): string {
  return issue.readStatus === 'read' ? 'Read Again' : issue.readStatus === 'reading' ? 'Continue Reading' : 'Start Reading';
}

export function IssuePage({ server, id, refresh, onBack, onNavigate, onChanged }: Props) {
  const remote = useRemote<IssueDetail>(`${server}|issue|${id}`, () => window.reader.getIssueDetail(id), refresh);
  const [trouble, setTrouble] = useState<string | null>(null);
  const issue = remote.data;

  if (!issue) {
    return (
      <div class="detail">
        <div class="detail-top"><button type="button" class="pill-btn" onClick={onBack}>← Back</button></div>
        {remote.problem ? <Trouble server={server} problem={remote.problem} onRetry={remote.reload} /> : <Loading what="Loading the comic…" />}
      </div>
    );
  }

  /** Shows a change at once and asks the server; if it says no, the old page comes back with the reason. */
  async function change(next: IssueDetail, send: () => Promise<void>) {
    const before = issue as IssueDetail;
    remote.show(next);
    setTrouble(null);
    try {
      await send();
      onChanged();
    } catch (error) {
      remote.show(before);
      setTrouble(plainProblem(error));
    }
  }

  const isRead = issue.readStatus === 'read';
  const toggleRead = () => change({ ...issue, readStatus: isRead ? 'unread' : 'read', currentPage: 0 }, () => window.reader.markRead([issue.id], !isRead));
  const toggleFavourite = () => change({ ...issue, favourite: !issue.favourite }, () => window.reader.setFavourite(issue.id, !issue.favourite));
  const rate = (star: number) => {
    const next = issue.rating === star ? 0 : star;
    return change({ ...issue, rating: next === 0 ? null : next }, () => window.reader.setRating(issue.id, next));
  };

  const single = issue.formatGroup === 'Singles';
  const percent = barPercent(issue.readStatus === 'reading' ? 'progress' : issue.readStatus, stripProgress(issue));
  const title = issue.title ?? issue.series;
  const lines = [issue.publisher, issue.year, issue.language].filter(Boolean).join(' · ');

  return (
    <div class="detail">
      <Backdrop cover={issue.cover} height={360} />
      <div class="detail-top"><button type="button" class="pill-btn" onClick={onBack}>← Back</button></div>
      {remote.problem && (
        <p class="stale" role="alert">
          Couldn't update from the server, so this is the page from the last time it answered. <button type="button" class="link" onClick={remote.reload}>Retry</button>
        </p>
      )}
      {trouble && <p class="stale bad-note" role="alert">{trouble}</p>}
      <div class="issue-layout">
        <div class="issue-side">
          <div class="big-cover">
            {issue.cover ? <img src={issue.cover} alt="" draggable={false} /> : <span class="no-cover">{issue.series}</span>}
            <CoverMarks favourite={issue.favourite} flagged={issue.flagged} percent={percent} />
          </div>
          <div class="issue-actions">
            <button type="button" class="pill-action primary" disabled={issue.missing} onClick={() => void window.reader.openIssue(issue.id)}>{readLabel(issue)}</button>
            <button type="button" class="pill-action" aria-pressed={isRead} onClick={() => void toggleRead()}>{isRead ? '✓ Read' : 'Mark as Read'}</button>
            <button type="button" class="pill-action favourite" aria-pressed={issue.favourite} onClick={() => void toggleFavourite()}>{issue.favourite ? '★ In Favourites' : '★ Add to Favourites'}</button>
            <div class="star-row" role="group" aria-label="Your rating">
              {[1, 2, 3, 4, 5].map((star) => (
                <button type="button" key={star} class={`star${(issue.rating ?? 0) >= star ? ' on' : ''}`} aria-label={`${star} star${star === 1 ? '' : 's'}`} aria-pressed={issue.rating === star} onClick={() => void rate(star)}>★</button>
              ))}
            </div>
          </div>
        </div>
        <div class="issue-main">
          <h1>{title}</h1>
          <div class="pills">
            {!single && issue.number && <span class="pill neutral">#{issue.number}</span>}
            <span class="pill accent">{issue.format ?? (single ? 'Single' : 'Series')}</span>
          </div>
          {lines && <div class="head-line">{lines}</div>}
          {issue.missing && <p class="stale bad-note">The server can't find this comic's file, so it can't be opened.</p>}
          {issue.genres.length > 0 && <div class="tags">{issue.genres.map((g) => <span class="tag" key={g}>{g}</span>)}</div>}
          {issue.summary && (
            <>
              <div class="eyebrow">Summary</div>
              <p class="summary">{issue.summary}</p>
            </>
          )}
          {(issue.writers.length > 0 || issue.pencillers.length > 0) && (
            <>
              <div class="eyebrow">Credits</div>
              {issue.writers.length > 0 && <div class="credit"><span>Writer</span>{issue.writers.join(', ')}</div>}
              {issue.pencillers.length > 0 && <div class="credit"><span>Penciller</span>{issue.pencillers.join(', ')}</div>}
            </>
          )}
          <div class="rated">Rated: {issue.ageRating ?? 'Unrated'}{issue.pageCount ? ` · ${issue.pageCount} pages` : ''}</div>
        </div>
      </div>
      {!single && (issue.prevIssueId !== null || issue.nextIssueId !== null) && (
        <nav class="prev-next" aria-label="Other issues in this series">
          <button type="button" disabled={issue.prevIssueId === null} onClick={() => issue.prevIssueId !== null && onNavigate(issue.prevIssueId)}>← Previous</button>
          <span>{issue.number ? `${issue.series} #${issue.number}` : issue.series}</span>
          <button type="button" disabled={issue.nextIssueId === null} onClick={() => issue.nextIssueId !== null && onNavigate(issue.nextIssueId)}>Next →</button>
        </nav>
      )}
    </div>
  );
}
