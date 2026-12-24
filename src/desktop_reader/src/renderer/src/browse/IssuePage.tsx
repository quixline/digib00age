// One issue: its cover, details and credits, with the Read button that opens it in the reader, and the read,
// favourite and star-rating controls. Previous and Next step through the series from here.
import { useState } from 'preact/hooks';
import type { FieldScope, IssueDetail } from '../../../shared/types.ts';
import { creditScope, formatTarget } from '../shell/screens.ts';
import { Icon } from '../reader/icons.tsx';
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
  /** A genre, format, writer or artist was pressed: show everything that has it. */
  onFilter(scope: FieldScope): void;
  onOpenSeries(anchor: number): void;
}

export function readLabel(issue: Pick<IssueDetail, 'readStatus'>): string {
  return issue.readStatus === 'read' ? 'Read Again' : issue.readStatus === 'reading' ? 'Continue Reading' : 'Start Reading';
}

export function IssuePage({ server, id, refresh, onBack, onNavigate, onChanged, onFilter, onOpenSeries }: Props) {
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
  const toggleQueued = () => change({ ...issue, queued: !issue.queued }, () => window.reader.setQueued(issue.id, !issue.queued));
  const rate = (star: number) => {
    const next = issue.rating === star ? 0 : star;
    return change({ ...issue, rating: next === 0 ? null : next }, () => window.reader.setRating(issue.id, next));
  };

  const single = issue.formatGroup === 'Singles';
  const percent = barPercent(issue.readStatus === 'reading' ? 'progress' : issue.readStatus, stripProgress(issue));
  const title = issue.title ?? issue.series;
  const lines = [issue.publisher, issue.year, issue.language].filter(Boolean).join(' · ');
  const format = formatTarget(issue);
  const openFormat = () => format && (format.kind === 'series' ? onOpenSeries(format.anchor) : onFilter(format.scope));
  const credits = (
    [
      ['Writer', 'writer', issue.writers],
      ['Artist', 'artist', issue.pencillers],
    ] as const
  ).filter(([, , people]) => people.length > 0);

  return (
    <div class="detail">
      <Backdrop cover={issue.cover} height={440} issue />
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
            <button type="button" class="pill-action queue" aria-pressed={issue.queued} onClick={() => void toggleQueued()}>
              <Icon size={15}><path d="M4 5a2 2 0 0 1 2-2h12v16H6a2 2 0 0 0-2 2z" /><path d="M4 19V5" /></Icon>
              {issue.queued ? 'Queued' : 'Add to Reading Queue'}
            </button>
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
            {!single && issue.number && <span class="badge neutral">#{issue.number}</span>}
            {format ? (
              <button type="button" class="badge accent" title={format.kind === 'series' ? "Go to this issue's series" : 'Browse other issues in this format'} onClick={openFormat}>{issue.format}</button>
            ) : (
              <span class="badge accent">{single ? 'Single' : 'Series'}</span>
            )}
          </div>
          {lines && <div class="head-line">{lines}</div>}
          {issue.missing && <p class="stale bad-note">The server can't find this comic's file, so it can't be opened.</p>}
          {issue.genres.length > 0 && <div class="tags">{issue.genres.map((g) => <button type="button" class="tag" key={g} onClick={() => onFilter({ field: 'genre', value: g })}>{g}</button>)}</div>}
          {issue.summary && (
            <>
              <div class="eyebrow">Summary</div>
              <p class="summary">{issue.summary}</p>
            </>
          )}
          {credits.length > 0 && (
            <>
              <div class="eyebrow">Credits</div>
              {credits.map(([label, field, people]) => (
                <div class="credit" key={field}>
                  <span>{label}</span>
                  <div>
                    {people.map((person, at) => {
                      const scope = creditScope(field, person);
                      return (
                        <span key={person.id ?? person.name}>
                          {at > 0 && ', '}
                          {scope ? <button type="button" class="credit-link" onClick={() => onFilter(scope)}>{person.name}</button> : person.name}
                        </span>
                      );
                    })}
                  </div>
                </div>
              ))}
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
