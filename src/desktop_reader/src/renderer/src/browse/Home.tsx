// Home: the server's strips of covers (Continue Reading, Recently Added, and any the admin added). Each strip scrolls
// sideways, with an arrow that shows when the pointer is over it. A cover opens its issue (a single) or its series.
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { HomeCard, HomeStrip } from '../../../shared/types.ts';
import { ChevronLeft, ChevronRight } from '../reader/icons.tsx';
import { Loading, Trouble } from './States.tsx';
import { stripCount, stripProgress } from './organise.ts';
import { plainProblem } from './problem.ts';
import './home.css';

// The strips last shown for each server, so Home appears at once and then catches up.
const cache = new Map<string, HomeStrip[]>();

function useHomeStrips(server: string, refresh: number) {
  const [strips, setStrips] = useState<HomeStrip[] | null>(() => cache.get(server) ?? null);
  const [problem, setProblem] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    let live = true;
    setProblem(null);
    setStrips((shown) => cache.get(server) ?? shown);
    window.reader.getHomeStrips().then(
      (result) => {
        if (!live) return;
        cache.set(server, result);
        setStrips(result);
      },
      (error: unknown) => {
        if (!live) return;
        setProblem(plainProblem(error));
      },
    );
    return () => {
      live = false;
    };
  }, [server, attempt, refresh]);
  return { strips, problem, reload: useCallback(() => setAttempt((n) => n + 1), []) };
}

interface HomeProps {
  server: string;
  /** Bumped when read states may have changed elsewhere, so the strips are asked for again. */
  refresh: number;
  onOpen(card: HomeCard): void;
  /** A strip's heading was chosen (only a strip with a scope has one that can be): open its full list. */
  onViewAll(strip: HomeStrip): void;
}

export function Home({ server, refresh, onOpen, onViewAll }: HomeProps) {
  const { strips, problem, reload } = useHomeStrips(server, refresh);
  if (!strips) {
    if (problem) return <Trouble server={server} problem={problem} onRetry={reload} />;
    return <Loading what="Loading Home…" />;
  }
  return (
    <div class="home">
      {problem && (
        <p class="stale" role="alert">
          Couldn't update from the server, so this is Home from the last time it answered. <button type="button" class="link" onClick={reload}>Retry</button>
        </p>
      )}
      {strips.length === 0 ? (
        <div class="browse-state">
          <h2>Your library is empty</h2>
          <p>Add comics to your digib00age server, and Home will fill with covers.</p>
        </div>
      ) : (
        strips.map((strip) => <Strip key={strip.id} strip={strip} onOpen={onOpen} onViewAll={onViewAll} />)
      )}
    </div>
  );
}

function Strip({ strip, onOpen, onViewAll }: { strip: HomeStrip; onOpen(card: HomeCard): void; onViewAll(strip: HomeStrip): void }) {
  const row = useRef<HTMLDivElement>(null);
  const [more, setMore] = useState({ left: false, right: false });

  const measure = useCallback(() => {
    const el = row.current;
    if (!el) return;
    setMore({ left: el.scrollLeft > 4, right: el.scrollLeft + el.clientWidth < el.scrollWidth - 4 });
  }, []);
  useEffect(() => {
    measure();
    const el = row.current;
    if (!el) return;
    const watch = new ResizeObserver(measure);
    watch.observe(el);
    return () => watch.disconnect();
  }, [measure, strip]);

  function slide(direction: 1 | -1) {
    const el = row.current;
    if (el) el.scrollBy({ left: direction * el.clientWidth * 0.8, behavior: 'smooth' });
  }

  return (
    <section class="strip">
      <h2 class="strip-title">
        {strip.scope ? (
          <button type="button" class="strip-link" title="View the full list" onClick={() => onViewAll(strip)}>
            {strip.title}
            <span class="view-all" aria-hidden="true">View all ›</span>
          </button>
        ) : (
          strip.title
        )}
      </h2>
      <div class="strip-frame">
        <div class="strip-row" ref={row} onScroll={measure}>
          {strip.items.map((card) => <StripCard key={card.id} card={card} onOpen={onOpen} />)}
        </div>
        {more.left && (
          <button type="button" class="strip-arrow left" aria-label={`Scroll ${strip.title} back`} onClick={() => slide(-1)}>
            <ChevronLeft size={20} />
          </button>
        )}
        {more.right && (
          <button type="button" class="strip-arrow right" aria-label={`Scroll ${strip.title} on`} onClick={() => slide(1)}>
            <ChevronRight size={20} />
          </button>
        )}
      </div>
    </section>
  );
}

function StripCard({ card, onOpen }: { card: HomeCard; onOpen(card: HomeCard): void }) {
  const progress = stripProgress(card);
  const line = [stripCount(card), card.year].filter(Boolean).join(' · ');
  return (
    <div
      class="strip-card openable"
      role="button"
      tabIndex={0}
      onClick={() => onOpen(card)}
      onKeyDown={(event) => {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          onOpen(card);
        }
      }}
    >
      <div class="cover">
        {card.cover ? <img src={card.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="no-cover">{card.name}</span>}
        {card.favourite && <span class="fav-mark" title="Favourite" aria-label="Favourite">★</span>}
        {card.readStatus === 'read' && <span class="read-dot done" title="Read" aria-label="Read" />}
        {card.readStatus === 'unread' && <span class="read-dot" title="Unread" aria-label="Unread" />}
        {card.readStatus === 'reading' && progress > 0 && progress < 100 && (
          <span class="progress" role="img" aria-label={`${progress}% read`}><span style={{ width: `${progress}%` }} /></span>
        )}
      </div>
      <div class="card-title" title={card.name}>{card.name}</div>
      {line && <div class="card-meta">{line}</div>}
    </div>
  );
}
