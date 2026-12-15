// The reader: one page at a time (page mode) or every page in one column (scroll mode), with the bars
// of the approved mock-up (v2.12 Item 0). A server comic opens at its saved page, tells the app each page turn (which keeps
// the server's place) and offers the next issue when the last page is deliberately passed.
import { useEffect, useRef, useState } from 'preact/hooks';
import type { NextOffer, OpenComic, ReaderAction, ReadingMode } from '../../../shared/types.ts';
import { ArrowLeft, Check, ChevronDown, ChevronLeft, ChevronRight, FullScreen, Minus, PageMode, Plus, ScrollMode } from './icons.tsx';
import { readerHost } from './host.ts';
import { commandFor } from './keys.ts';
import type { Command } from './keys.ts';
import { clampZoom, DEFAULT_SCROLL_FIT, drawnSize, panBy, place, roomToMove, startAt, zoneOf, zoomAround, ZOOM_STEP } from './layout.ts';
import type { Fit, Point, Size } from './layout.ts';
import { pageUrl } from './pageUrl.ts';
import { NextPrompt } from './NextPrompt.tsx';
import { ServerPrompt } from './ServerPrompt.tsx';
import { ScrollView } from './ScrollView.tsx';
import type { ScrollApi } from './ScrollView.tsx';
import './reader.css';

/** How long the bars stay once the mouse is still. */
const BARS_STAY_MS = 2500;
/** How far the arrow keys move a page that is bigger than the window. */
const ARROW_STEP = 100;
/** A press that moves less than this is a click, not a drag. */
const DRAG_FROM = 4;
/** After one wheel turn of the page, the wheel must rest this long before it turns another. */
const WHEEL_REST_MS = 250;
/** What a double-click zooms to. */
const DOUBLE_CLICK_ZOOM = 2;
/** With the bars hidden by a click, the pointer goes once the mouse has been still this long, and comes back when it moves. */
const CURSOR_HIDE_MS = 1500;
/** A click in the middle waits this long for a second click before it shows or hides the bars, so a double-click only zooms. */
const DOUBLE_CLICK_MS = 300;

const FITS: { fit: Fit; name: string; key: string }[] = [
  { fit: 'page', name: 'Fit page', key: '1' },
  { fit: 'width', name: 'Fit width', key: '2' },
  { fit: 'height', name: 'Fit height', key: '3' },
  { fit: 'actual', name: 'Actual size', key: '4' },
];

interface State {
  /** How pages are shown. Null until the saved setting has been read. */
  mode: ReadingMode | null;
  /** The page asked for, counting from 0. */
  page: number;
  /** The page on show and its own size: a page asked for is shown once it has loaded. */
  shown: { page: number; w: number; h: number } | null;
  /** The fit in page mode. Scroll mode has its own, below: each mode remembers the one it was left on. */
  fit: Fit;
  scrollFit: Fit;
  zoom: number;
  /** Where the page was put in the window; see `place`. */
  at: Point;
  view: Size;
  /** The bars have faded because the mouse is still; moving it brings them back. */
  idle: boolean;
  /** The bars were hidden by a click in the middle: they stay hidden, whatever the mouse or keys do, until the next such click. */
  hidden: boolean;
  /** The mouse has been still for a moment while the bars are hidden by a click: the pointer is hidden too. */
  still: boolean;
  fitOpen: boolean;
  fullScreen: boolean;
  failed: boolean;
  /** Counts retries, so a page that failed is asked for again. */
  attempt: number;
  panning: boolean;
  /** The last thing done was a key press: the page-turn indicators go until the mouse moves again. */
  byKey: boolean;
  /** The "Issue complete" prompt is up. */
  asking: boolean;
  /** What the prompt offers. */
  offer: NextOffer | null;
  /** The server is being asked what comes next (a comic read from this PC). */
  looking: boolean;
  /** The next issue is being opened. */
  opening: boolean;
  /** The offer to connect to the server the comic came from is up. */
  offering: boolean;
  /** The reader is connecting and opening the comic again. */
  connecting: boolean;
}

export function Reader({ comic, onBack }: { comic: OpenComic; onBack: () => void }) {
  const last = comic.pageCount - 1;
  const [, redraw] = useState(0);
  // Something to say about this comic, shown for a few seconds (its saved place couldn't be loaded, say).
  const [notice, setNotice] = useState<string | null>(comic.notice ?? null);
  useEffect(() => {
    if (!notice) return;
    const hide = setTimeout(() => setNotice(null), 7000);
    return () => clearTimeout(hide);
  }, [notice]);
  // The state lives in one object so a key or a wheel turn always sees the latest of it.
  const state = useRef<State>({
    mode: null,
    page: comic.startPage,
    shown: null,
    fit: 'page',
    scrollFit: DEFAULT_SCROLL_FIT,
    zoom: 1,
    at: { x: 0, y: 0 },
    view: { w: 0, h: 0 },
    idle: false,
    hidden: false,
    still: false,
    fitOpen: false,
    fullScreen: false,
    failed: false,
    attempt: 0,
    panning: false,
    byKey: false,
    asking: false,
    offer: comic.nextIssue === null ? null : { source: 'server', issue: comic.nextIssue, label: null },
    looking: false,
    opening: false,
    offering: Boolean(comic.offerServer),
    connecting: false,
  }).current;
  const update = (patch: Partial<State>) => {
    Object.assign(state, patch);
    redraw((n) => n + 1);
  };
  const view = useRef<HTMLDivElement>(null);
  const overBars = useRef(false);
  const hideTimer = useRef<number>(0);
  const lastWheel = useRef(0);
  const drag = useRef<{ x: number; y: number; at: Point; moved: boolean; menu: boolean } | null>(null);
  const pendingToggle = useRef(0);
  const cursorTimer = useRef(0);
  const lastMiddle = useRef(-Infinity);
  const ahead = useRef<HTMLImageElement | null>(null);
  const scroll = useRef<ScrollApi | null>(null);
  const scrollFocal = useRef<Point | null>(null);
  // A held key repeats; that never counts as stepping past the end.
  const repeating = useRef(false);
  const lastSent = useRef(comic.startPage);
  // Set once this reader is closed, so an answer that comes late is dropped.
  const gone = useRef(false);
  useEffect(() => () => void (gone.current = true), []);
  // Whether the end of the comic can lead on to another, so the next-page controls stay live on the last page.
  const mayContinue = state.offer !== null || comic.askNext === true;

  const pageSize = (): Size => (state.shown ? { w: state.shown.w, h: state.shown.h } : { w: 0, h: 0 });
  const sizeNow = (): Size => drawnSize(state.fit, state.zoom, state.view, pageSize());
  const centre = (): Point => ({ x: state.view.w / 2, y: state.view.h / 2 });

  function goTo(page: number): void {
    const target = Math.min(last, Math.max(0, page));
    if (state.mode === 'scroll') scroll.current?.toPage(target);
    else if (target !== state.page) update({ page: target, failed: false });
  }

  // Stepping past the last page offers the next issue, if there is one. A comic read from this PC asks the app: the server's
  // next issue if it answers in time, otherwise the next copy here.
  function askNext(): void {
    if (state.asking || state.looking || repeating.current) return;
    if (state.offer !== null) return update({ asking: true });
    if (!comic.askNext) return;
    update({ looking: true });
    void readerHost().findNextIssue().then((offer) => {
      // Back out of this comic while the server was asked: nothing to show.
      if (gone.current) return;
      update({ looking: false, offer, asking: offer !== null });
    });
  }

  function advance(): void {
    if (state.page < last) goTo(state.page + 1);
    else askNext();
  }

  async function openNext(): Promise<void> {
    const { offer } = state;
    if (offer === null || state.opening) return;
    update({ opening: true });
    if (offer.source === 'server') await readerHost().openIssue(offer.issue);
    else await readerHost().readLocalFile(offer.location);
    // If it opened, this reader is gone; if it couldn't, the app has said why and the prompt stays.
    update({ opening: false });
  }

  async function connect(): Promise<void> {
    if (state.connecting) return;
    update({ connecting: true });
    await readerHost().connectOffered();
    // If the comic opened again, this reader is gone; if it couldn't, the app has said why and the offer stays.
    update({ connecting: false });
  }

  function setMode(mode: ReadingMode, save = true): void {
    if (mode === state.mode) return;
    // The page being read stays; the zoom starts again, and the page view waits for its picture.
    update({ mode, zoom: 1, shown: null, fitOpen: false, failed: false });
    if (save) void readerHost().updateSettings({ readingMode: mode });
  }

  function zoomTo(zoom: number, focal?: Point): void {
    if (state.mode === 'scroll') {
      scrollFocal.current = focal ?? null; // the middle of the window, if none
      update({ zoom: clampZoom(zoom) });
      return;
    }
    const next = zoomAround(state.fit, state.view, pageSize(), { zoom: state.zoom, at: state.at }, zoom, focal ?? centre());
    update({ zoom: next.zoom, at: next.at });
  }

  function setFit(fit: Fit): void {
    if (state.mode === 'scroll') {
      update({ scrollFit: fit, zoom: 1, fitOpen: false });
      return;
    }
    update({ fit, zoom: 1, fitOpen: false, at: startAt(state.view, drawnSize(fit, 1, state.view, pageSize())) });
  }

  function pan(dx: number, dy: number): void {
    update({ at: panBy(state.view, sizeNow(), state.at, dx, dy) });
  }

  function setFullScreen(on: boolean): void {
    void readerHost().setFullScreen(on);
  }

  function run(command: Command): void {
    const room = roomToMove(state.view, sizeNow(), state.at);
    const scrolling = state.mode === 'scroll';
    switch (command.type) {
      case 'next':
        return advance();
      case 'previous':
        return goTo(state.page - 1);
      case 'first':
        return goTo(0);
      case 'last':
        return scrolling ? scroll.current?.toBottom() : goTo(last);
      // A page bigger than the window scrolls before it turns.
      case 'down':
        if (scrolling) return scroll.current?.atBottom() ? askNext() : scroll.current?.by(ARROW_STEP);
        return room.down ? pan(0, -ARROW_STEP) : advance();
      case 'up':
        if (scrolling) return scroll.current?.by(-ARROW_STEP);
        return room.up ? pan(0, ARROW_STEP) : goTo(state.page - 1);
      case 'screenDown':
        if (scrolling) return scroll.current?.atBottom() ? askNext() : scroll.current?.by(innerHeight * 0.9);
        return room.down ? pan(0, -state.view.h * 0.9) : advance();
      case 'screenUp':
        if (scrolling) return scroll.current?.by(-innerHeight * 0.9);
        return room.up ? pan(0, state.view.h * 0.9) : goTo(state.page - 1);
      case 'zoomIn':
        return zoomTo(state.zoom * ZOOM_STEP);
      case 'zoomOut':
        return zoomTo(state.zoom / ZOOM_STEP);
      case 'zoomReset':
        return zoomTo(1);
      case 'fit':
        return setFit(command.fit);
      case 'fullScreen':
        return setFullScreen(!state.fullScreen);
      case 'escape':
        if (state.fitOpen) update({ fitOpen: false });
        else if (state.fullScreen) setFullScreen(false);
        else onBack();
    }
  }

  function showBars(): void {
    clearTimeout(hideTimer.current);
    if (state.hidden) return;
    if (state.idle) update({ idle: false });
    hideTimer.current = window.setTimeout(() => {
      if (!overBars.current && !state.fitOpen) update({ idle: true });
    }, BARS_STAY_MS);
  }

  // The mouse moved (or was clicked): the pointer is shown, and goes again after a moment if the bars are hidden by a click.
  function mouseActive(): void {
    clearTimeout(cursorTimer.current);
    if (state.still) update({ still: false });
    cursorTimer.current = window.setTimeout(() => {
      if (state.hidden) update({ still: true });
    }, CURSOR_HIDE_MS);
  }

  // A click in the middle: bars showing go and stay gone; bars hidden or faded come back (and fade again once the mouse is still).
  function toggleBars(): void {
    clearTimeout(hideTimer.current);
    if (state.fitOpen) return void update({ fitOpen: false });
    if (state.hidden || state.idle) {
      update({ hidden: false, idle: false, still: false });
      showBars();
    } else {
      update({ hidden: true });
      mouseActive();
    }
  }

  // The click waits a moment in case it is the first of a double-click, which zooms and leaves the bars as they are.
  function middleClicked(): void {
    const now = performance.now();
    const second = now - lastMiddle.current < DOUBLE_CLICK_MS;
    lastMiddle.current = now;
    clearTimeout(pendingToggle.current);
    if (!second) pendingToggle.current = window.setTimeout(toggleBars, DOUBLE_CLICK_MS);
  }

  // The latest of these, for the listeners set up once below.

  const live = useRef({ run, showBars, setFit, setMode, openNext, connect });
  live.current = { run, showBars, setFit, setMode, openNext, connect };

  useEffect(() => {
    const keys = (event: KeyboardEvent) => {
      // A focused button or slider keeps the keys that work it.
      const on = event.target instanceof HTMLElement ? event.target.tagName : '';
      if (event.key === ' ' && (on === 'BUTTON' || on === 'INPUT')) return;
      // While the offer to connect is up the keys are its own too: Enter connects, Esc leaves it.
      if (state.offering) {
        if (event.key === 'Enter' || event.key === 'Escape') {
          event.preventDefault();
          if (event.repeat) return;
          if (event.key === 'Enter') void live.current.connect();
          else if (!state.connecting) update({ offering: false });
        } else if (commandFor(event)) event.preventDefault(); // no page turns until it is answered
        return;
      }
      // While the prompt is up the keys are its own: Enter takes the next issue, Esc stays.
      if (state.asking) {
        if (event.key === 'Enter' || event.key === 'Escape') {
          event.preventDefault();
          if (event.repeat) return;
          if (event.key === 'Enter') void live.current.openNext();
          else if (!state.opening) update({ asking: false });
        }
        return;
      }
      const command = commandFor(event);
      if (!command) return;
      event.preventDefault();
      repeating.current = event.repeat;
      if (event.repeat && (command.type === 'fullScreen' || command.type === 'escape')) return;
      if (!state.byKey) update({ byKey: true });
      live.current.showBars();
      live.current.run(command);
    };
    // After a click, nothing in the bars keeps the keyboard.
    const release = (event: PointerEvent) => {
      if (event.pointerType === 'mouse' && document.activeElement instanceof HTMLElement && document.activeElement !== document.body) {
        document.activeElement.blur();
      }
    };
    const keyUp = () => (repeating.current = false);
    window.addEventListener('keydown', keys);
    window.addEventListener('keyup', keyUp);
    window.addEventListener('pointerup', release);
    const stopMenu = readerHost().onMenuAction((action: ReaderAction) => {
      const { run, setFit, setMode } = live.current;
      if (action === 'readingScroll') setMode('scroll');
      else if (action === 'readingPage') setMode('page');
      else if (action === 'zoomIn') run({ type: 'zoomIn' });
      else if (action === 'zoomOut') run({ type: 'zoomOut' });
      else if (action === 'actualSize') run({ type: 'zoomReset' });
      else setFit(action === 'fitPage' ? 'page' : action === 'fitWidth' ? 'width' : action === 'fitHeight' ? 'height' : 'actual');
    });
    const stopFull = readerHost().onFullScreen((on) => update({ fullScreen: on }));
    void readerHost().isFullScreen().then((on) => update({ fullScreen: on }));
    // The way pages are shown is the saved setting, and follows it if it changes elsewhere.
    void readerHost().getSettings().then(({ settings }) => live.current.setMode(settings.readingMode, false));
    const stopSettings = readerHost().onSettings((settings) => live.current.setMode(settings.readingMode, false));
    live.current.showBars();
    return () => {
      window.removeEventListener('keydown', keys);
      window.removeEventListener('keyup', keyUp);
      window.removeEventListener('pointerup', release);
      stopMenu();
      stopFull();
      stopSettings();
      clearTimeout(hideTimer.current);
      clearTimeout(pendingToggle.current);
      clearTimeout(cursorTimer.current);
    };
  }, []);

  // In scroll mode the window is the scrolling column's, which measures itself.
  useEffect(() => {
    if (state.mode !== 'page') return;
    const watch = new ResizeObserver(() => {
      const box = view.current?.getBoundingClientRect();
      if (!box) return;
      const next = { w: box.width, h: box.height };
      // The page stays where it is relative to the window's centre.
      const size = drawnSize(state.fit, state.zoom, next, state.shown ? { w: state.shown.w, h: state.shown.h } : { w: 0, h: 0 });
      update({ view: next, at: place(next, size, state.at) });
    });
    if (view.current) watch.observe(view.current);
    return () => watch.disconnect();
  }, [state.mode]);

  // The app keeps the server's place: each page turn is told to it (a one-page comic counts as read on opening).
  useEffect(() => {
    if (state.page === lastSent.current && comic.pageCount > 1) return;
    lastSent.current = state.page;
    void readerHost().pageChanged(state.page);
  }, [state.page]);

  // The next page is asked for before it is turned to.
  useEffect(() => {
    if (state.mode === 'page' && state.page < last) {
      ahead.current = new Image();
      ahead.current.src = pageUrl(comic, state.page + 1);
    }
  }, [state.mode, state.page, comic.key]);

  function onLoad(event: Event): void {
    const img = event.currentTarget as HTMLImageElement;
    const shownPage = Number(img.currentSrc.slice(img.currentSrc.lastIndexOf('/') + 1));
    const natural = { w: img.naturalWidth, h: img.naturalHeight };
    // A new page starts at its top, at the zoom the last one had.
    update({
      shown: { page: shownPage, ...natural },
      failed: false,
      at: startAt(state.view, drawnSize(state.fit, state.zoom, state.view, natural)),
    });
  }

  function onPointerDown(event: PointerEvent): void {
    if (event.button !== 0) return;
    // A press that closes the Fit menu is only that: its click doesn't also hide the bars.
    const menu = state.fitOpen;
    if (menu) update({ fitOpen: false });
    (event.currentTarget as HTMLElement).setPointerCapture(event.pointerId);
    drag.current = { x: event.clientX, y: event.clientY, at: place(state.view, sizeNow(), state.at), moved: false, menu };
  }

  function onPointerMove(event: PointerEvent): void {
    const from = drag.current;
    if (!from) return;
    const dx = event.clientX - from.x;
    const dy = event.clientY - from.y;
    if (!from.moved && Math.hypot(dx, dy) < DRAG_FROM) return;
    from.moved = true;
    update({ panning: true, at: place(state.view, sizeNow(), { x: from.at.x + dx, y: from.at.y + dy }) });
  }

  function onPointerUp(event: PointerEvent): void {
    const from = drag.current;
    drag.current = null;
    if (state.panning) update({ panning: false });
    if (!from || from.moved || event.button !== 0) return;
    const box = (event.currentTarget as HTMLElement).getBoundingClientRect();
    const zone = zoneOf(event.clientX - box.left, box.width);
    if (zone === 'previous') goTo(state.page - 1);
    else if (zone === 'next') advance();
    else if (!from.menu) middleClicked();
  }

  // A double-click in the middle zooms in on that spot, or back out.
  function onDoubleClick(event: MouseEvent): void {
    clearTimeout(pendingToggle.current);
    const box = (event.currentTarget as HTMLElement).getBoundingClientRect();
    if (zoneOf(event.clientX - box.left, box.width) !== 'middle') return;
    zoomTo(state.zoom > 1.001 ? 1 : DOUBLE_CLICK_ZOOM, { x: event.clientX - box.left, y: event.clientY - box.top });
  }

  function onWheel(event: WheelEvent): void {
    event.preventDefault();
    const box = (event.currentTarget as HTMLElement).getBoundingClientRect();
    if (event.ctrlKey) {
      zoomTo(clampZoom(state.zoom * Math.exp(-event.deltaY * 0.002)), { x: event.clientX - box.left, y: event.clientY - box.top });
      return;
    }
    const unit = event.deltaMode === 1 ? 40 : event.deltaMode === 2 ? state.view.h : 1;
    const dx = event.deltaX * unit;
    const dy = event.deltaY * unit;
    const rested = performance.now() - lastWheel.current > WHEEL_REST_MS;
    lastWheel.current = performance.now();
    const room = roomToMove(state.view, sizeNow(), state.at);
    // A page bigger than the window scrolls; once the wheel has rested at its end, the next turn changes page.
    if ((dy > 0 && room.down) || (dy < 0 && room.up) || (dx > 0 && room.right) || (dx < 0 && room.left)) pan(-dx, -dy);
    else if (rested && dy > 0) advance();
    else if (rested && dy < 0) goTo(state.page - 1);
  }

  const shown = state.shown;
  const size = sizeNow();
  const at = place(state.view, size, state.at);
  const room = roomToMove(state.view, size, state.at);
  const canPan = room.up || room.down || room.left || room.right;
  const share = last > 0 ? (state.page / last) * 100 : 100;
  const fitNow = state.mode === 'scroll' ? state.scrollFit : state.fit;
  const fitName = FITS.find((f) => f.fit === fitNow)!.name;

  return (
    <div
      class={`rd${state.idle || state.hidden ? ' is-idle' : ''}${state.idle || state.still ? ' is-still' : ''}${state.byKey ? ' by-key' : ''}`}
      onMouseMove={() => {
        if (state.byKey) update({ byKey: false });
        showBars();
        mouseActive();
      }}
    >
      {state.mode === 'scroll' && (
        <ScrollView
          key={comic.key}
          comic={comic}
          fit={state.scrollFit}
          zoom={state.zoom}
          focal={scrollFocal}
          start={state.page}
          apiRef={scroll}
          onPastEnd={askNext}
          onPage={(page) => update({ page })}
          onZoomBy={(factor) => zoomTo(state.zoom * factor, scrollFocal.current ?? undefined)}
          onClick={middleClicked}
          onDoubleClick={() => clearTimeout(pendingToggle.current)}
        />
      )}
      {state.mode === 'page' && (
        <div
          ref={view}
          class={`rd-view${canPan ? ' can-pan' : ''}${state.panning ? ' is-panning' : ''}`}
          onPointerDown={onPointerDown}
          onPointerMove={onPointerMove}
          onPointerUp={onPointerUp}
          onDblClick={onDoubleClick}
          onWheel={onWheel}
        >
          <img
            key={state.attempt}
            class={`rd-page${shown && !state.failed ? '' : ' is-unplaced'}`}
            src={pageUrl(comic, state.page)}
            alt={`Page ${state.page + 1}`}
            draggable={false}
            style={{ left: `${at.x}px`, top: `${at.y}px`, width: `${size.w}px`, height: `${size.h}px` }}
            onLoad={onLoad}
            onError={() => update({ failed: true })}
          />
          <div class={`rd-zone previous${state.page === 0 ? ' is-end' : ''}`}>
            <span><ChevronLeft size={22} /></span>
          </div>
          <div class={`rd-zone next${state.page === last && !mayContinue ? ' is-end' : ''}`}>
            <span><ChevronRight size={22} /></span>
          </div>
        </div>
      )}

      {state.mode === 'page' && state.failed && (
        <div class="rd-problem" role="alert">
          <div>Page {state.page + 1} couldn't be loaded.</div>
          <button class="rd-back" onClick={() => update({ failed: false, attempt: state.attempt + 1 })}>Try again</button>
        </div>
      )}

      <div class="rd-top" onPointerEnter={() => (overBars.current = true)} onPointerLeave={() => (overBars.current = false)}>
        <button class="rd-back" onClick={onBack}>
          <ArrowLeft />
          Back
          <kbd>Esc</kbd>
        </button>
        <div class="rd-title">
          <h1>{comic.title}</h1>
          <p>{comic.where}</p>
        </div>
      </div>

      <div class="rd-bottom">
        <div class="rd-bar" onPointerEnter={() => (overBars.current = true)} onPointerLeave={() => (overBars.current = false)}>
          <button class="rd-icon" style={{ width: '36px' }} aria-label="Previous page" disabled={state.page === 0} onClick={() => goTo(state.page - 1)}>
            <ChevronLeft />
          </button>
          <button class="rd-icon" style={{ width: '36px' }} aria-label="Next page" disabled={state.page === last && !mayContinue} onClick={advance}>
            <ChevronRight />
          </button>
          <input
            class="rd-slider"
            type="range"
            min={1}
            max={Math.max(1, comic.pageCount)}
            value={state.page + 1}
            disabled={comic.pageCount < 2}
            aria-label="Page"
            style={{ '--share': `${share}%` } as Record<string, string>}
            onInput={(event) => goTo(Number(event.currentTarget.value) - 1)}
          />
          <div class="rd-count">{state.page + 1} / {comic.pageCount}</div>
          <div class="rd-sep" />
          <div class="rd-modes">
            <button class={state.mode === 'scroll' ? 'is-on' : ''} aria-pressed={state.mode === 'scroll'} onClick={() => setMode('scroll')}>
              <ScrollMode />
              Scroll
            </button>
            <button class={state.mode === 'page' ? 'is-on' : ''} aria-pressed={state.mode === 'page'} onClick={() => setMode('page')}>
              <PageMode />
              Page
            </button>
          </div>
          <div class="rd-sep" />
          <div class="rd-fit">
            <button
              class={state.fitOpen ? 'is-open' : ''}
              aria-label="Fit"
              aria-haspopup="menu"
              aria-expanded={state.fitOpen}
              onClick={() => update({ fitOpen: !state.fitOpen })}
            >
              <span>{fitName}</span>
              <ChevronDown />
            </button>
            {state.fitOpen && (
              <div class="rd-menu" role="menu">
                {FITS.map(({ fit, name, key }) => (
                  <button key={fit} role="menuitemradio" aria-checked={fit === fitNow} class={fit === fitNow ? 'is-on' : ''} onClick={() => setFit(fit)}>
                    <span class="tick">{fit === fitNow && <Check />}</span>
                    <span class="name">{name}</span>
                    <span class="rd-key">{key}</span>
                  </button>
                ))}
              </div>
            )}
          </div>
          <div class="rd-sep" />
          <button class="rd-icon" style={{ width: '32px' }} aria-label="Zoom out" disabled={state.zoom <= 1} onClick={() => run({ type: 'zoomOut' })}>
            <Minus />
          </button>
          <div class="rd-zoom">{Math.round(state.zoom * 100)}%</div>
          <button class="rd-icon" style={{ width: '32px' }} aria-label="Zoom in" disabled={state.zoom >= 5} onClick={() => run({ type: 'zoomIn' })}>
            <Plus />
          </button>
          <div class="rd-sep" />
          <button class="rd-icon" style={{ width: '36px' }} aria-label="Full screen" title="Full screen (F11)" onClick={() => setFullScreen(!state.fullScreen)}>
            <FullScreen />
          </button>
        </div>
      </div>

      {notice && (
        <div class="rd-notice" role="status">
          {notice}
        </div>
      )}

      {state.offering && comic.offerServer && (
        <ServerPrompt
          from={comic.offerServer}
          connected={comic.connectedServer ?? null}
          busy={state.connecting}
          onLater={() => update({ offering: false })}
          onConnect={() => void connect()}
        />
      )}

      {state.asking && state.offer !== null && (
        <NextPrompt offer={state.offer} busy={state.opening} onStay={() => update({ asking: false })} onNext={() => void openNext()} />
      )}

      <div class="rd-progress" style={{ width: `${((state.page + 1) / comic.pageCount) * 100}%` }} />
    </div>
  );
}
