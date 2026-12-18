// A series: its details, and its issues under the same organising bar as Browse (sort by issue number first).
// Opening an issue shows its page; the round mark on a row flips read and unread; Mark all read does what it says.
import { useMemo, useState } from 'preact/hooks';
import type { FieldScope, SeriesDetail, SeriesIssue } from '../../../shared/types.ts';
import { GridCard } from './CoverCard.tsx';
import { CoverMarks } from './CoverMarks.tsx';
import { OrganisingBar } from './OrganisingBar.tsx';
import type { View } from './OrganisingBar.tsx';
import { StatusButton } from './StatusButton.tsx';
import { Loading, Trouble } from './States.tsx';
import { barPercent, clearAll, filterOptions, groupCards, inferMonths, issueAsCard, organise, SERIES_DEFAULT, SERIES_SORTS, sideStyle, stripProgress } from './organise.ts';
import type { Organise } from './organise.ts';
import { plainProblem } from './problem.ts';
import { useRemote } from './useRemote.ts';
import { Backdrop } from './Backdrop.tsx';
import './detail.css';

const VIEW_KEY = 'seriesView';
// Like Browse, the sort holds from page to page while the app is open and starts again next time.
let sortThisRun = { sort: SERIES_DEFAULT.sort, desc: SERIES_DEFAULT.desc };

interface Props {
  server: string;
  anchor: number;
  /** Opened from a "view all" page: list only the issues that match it, as the web does. */
  scope?: FieldScope;
  /** Bumped when something that might have changed on the server has (a comic was read). */
  refresh: number;
  onBack(): void;
  onOpenIssue(id: number): void;
  /** Tell the lists behind this page that a read state changed. */
  onChanged(): void;
  /** A genre was pressed: show everything that has it. */
  onFilter(scope: FieldScope): void;
}

export function SeriesPage({ server, anchor, scope, refresh, onBack, onOpenIssue, onChanged, onFilter }: Props) {
  const remote = useRemote<SeriesDetail>(`${server}|series|${anchor}|${scope ? `${scope.field}=${scope.value ?? ''}` : ''}`, () => window.reader.getSeries(anchor, scope), refresh);
  const [bar, setBar] = useState<Organise>({ ...SERIES_DEFAULT, ...sortThisRun });
  const [view, setViewState] = useState<View>(() => (localStorage.getItem(VIEW_KEY) === 'grid' ? 'grid' : 'list'));
  const [trouble, setTrouble] = useState<string | null>(null);

  const series = remote.data;
  const cards = useMemo(() => {
    if (!series) return [];
    const months = inferMonths(series.issues);
    return series.issues.map((i) => issueAsCard(i, series.name, months));
  }, [series]);
  const byId = useMemo(() => new Map((series?.issues ?? []).map((i) => [i.id, i])), [series]);
  const options = useMemo(() => filterOptions(cards), [cards]);
  const shown = useMemo(() => organise(cards, bar, { tieByNumber: true }), [cards, bar]);
  const groups = useMemo(() => groupCards(shown, bar.groupBy), [shown, bar.groupBy]);

  if (!series) {
    return (
      <div class="detail">
        <div class="detail-top"><button type="button" class="pill-btn" onClick={onBack}>← Back</button></div>
        {remote.problem ? <Trouble server={server} problem={remote.problem} onRetry={remote.reload} /> : <Loading what="Loading the series…" />}
      </div>
    );
  }

  function change(next: Organise) {
    setBar(next);
    sortThisRun = { sort: next.sort, desc: next.desc };
  }
  function setView(next: View) {
    setViewState(next);
    localStorage.setItem(VIEW_KEY, next);
  }

  /** Shows the new state at once, then asks the server; if it says no, the old state comes back with the reason. */
  async function setStatus(ids: number[], read: boolean) {
    if (!series || ids.length === 0) return;
    const before = series;
    const asked = new Set(ids);
    remote.show({ ...series, issues: series.issues.map((i) => (asked.has(i.id) ? { ...i, readStatus: read ? 'read' : 'unread', currentPage: 0 } : i)) });
    setTrouble(null);
    try {
      await window.reader.markRead(ids, read);
      onChanged();
      remote.reload();
    } catch (error) {
      remote.show(before);
      setTrouble(plainProblem(error));
    }
  }

  const unreadIds = series.issues.filter((i) => !i.missing && i.readStatus !== 'read').map((i) => i.id);
  const open = (card: { id: number }) => {
    if (!byId.get(card.id)?.missing) onOpenIssue(card.id);
  };

  return (
    <div class="detail">
      <Backdrop cover={series.cover} height={330} />
      <div class="detail-top">
        <button type="button" class="pill-btn" onClick={onBack}>← Back</button>
        <button type="button" class="pill-btn" disabled={unreadIds.length === 0} onClick={() => void setStatus(unreadIds, true)}>Mark all read</button>
      </div>
      <header class="series-head">
        <h1>{series.name}</h1>
        {(series.publisher || series.year) && <div class="head-line">{[series.publisher, series.year].filter(Boolean).join(' · ')}</div>}
        {series.genres.length > 0 && <div class="tags">{series.genres.map((g) => <button type="button" class="tag" key={g} onClick={() => onFilter({ field: 'genre', value: g })}>{g}</button>)}</div>}
        <div class="head-count">
          {shown.length === cards.length ? `${cards.length} issue${cards.length === 1 ? '' : 's'}` : `${shown.length} of ${cards.length} issues`}
          {remote.loading && <span class="spinner small" role="status" aria-label="Updating" />}
        </div>
      </header>
      {remote.problem && (
        <p class="stale" role="alert">
          Couldn't update from the server, so this is the series from the last time it answered. <button type="button" class="link" onClick={remote.reload}>Retry</button>
        </p>
      )}
      {trouble && <p class="stale bad-note" role="alert">{trouble}</p>}
      <OrganisingBar
        value={bar}
        options={options}
        view={view}
        disabled={cards.length === 0}
        search=""
        sorts={SERIES_SORTS}
        onClearSearch={() => undefined}
        onChange={change}
        onView={setView}
      />
      {cards.length === 0 ? (
        <div class="browse-state"><h2>No issues here</h2><p>The server has no issues in this series.</p></div>
      ) : shown.length === 0 ? (
        <div class="browse-state">
          <h2>No results</h2>
          <p>Nothing matches the filters you have set.</p>
          <button type="button" class="primary" onClick={() => change(clearAll(bar))}>Clear All Filters</button>
        </div>
      ) : (
        groups.map((group) => (
          <section key={group.name || 'all'} class="group">
            {bar.groupBy && <h2 class="group-head">{group.name}<span>{group.cards.length} issue{group.cards.length === 1 ? '' : 's'}</span></h2>}
            {view === 'grid' ? (
              <div class="grid">{group.cards.map((card) => <GridCard key={card.id} card={card} onOpen={byId.get(card.id)?.missing ? undefined : open} />)}</div>
            ) : (
              <div class="issue-rows">
                {group.cards.map((card) => {
                  const issue = byId.get(card.id) as SeriesIssue;
                  return <IssueRow key={issue.id} issue={issue} series={series.name} onOpen={() => open(issue)} onToggle={() => void setStatus([issue.id], issue.readStatus !== 'read')} />;
                })}
              </div>
            )}
          </section>
        ))
      )}
    </div>
  );
}

function IssueRow({ issue, series, onOpen, onToggle }: { issue: SeriesIssue; series: string; onOpen(): void; onToggle(): void }) {
  const meta = [issue.year, issue.pageCount ? `${issue.pageCount} pages` : null].filter(Boolean).join(' · ');
  return (
    <div
      class={`issue-row ${issue.readStatus}${issue.missing ? ' missing' : ' openable'}`}
      {...(issue.missing ? {} : { role: 'button', tabIndex: 0, onClick: onOpen, onKeyDown: (e: KeyboardEvent) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), onOpen()) })}
    >
      <span class="dg-side" style={sideStyle(barPercent(issue.readStatus === 'reading' ? 'progress' : issue.readStatus, stripProgress(issue)))} />
      <div class="cover small">
        {issue.cover ? <img src={issue.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="no-cover">{series}</span>}
        <CoverMarks favourite={issue.favourite} flagged={issue.flagged} percent={barPercent(issue.readStatus === 'reading' ? 'progress' : issue.readStatus, stripProgress(issue))} />
      </div>
      <div class="issue-number">{issue.number ? `#${issue.number}` : ''}</div>
      <div class="issue-body">
        <div class="issue-title">{issue.title ?? series}{issue.missing && <span class="missing-note"> · file missing</span>}</div>
        {meta && <div class="issue-meta">{meta}</div>}
        {issue.summary && <div class="issue-summary">{issue.summary}</div>}
      </div>
      {!issue.missing && <StatusButton status={issue.readStatus} onToggle={onToggle} />}
    </div>
  );
}
