// Scroll mode: every page in one column, scrolled with the wheel, the scroll bar or the keys.
// Each page is drawn by the fit (width, page, height or actual size) and the zoom, as in page mode (v2.13 Item 7).
//
// A page's size isn't known until its picture has loaded, so a page not seen yet is drawn as an
// empty box of a guessed size, and only pages near the window have a picture at all: a long comic
// as decoded pictures would not fit in memory. Once a page has been seen its size is remembered.
import { useEffect, useLayoutEffect, useRef, useState } from 'preact/hooks';
import type { OpenComic } from '../../../shared/types.ts';
import { anchorAt, drawnSize, scrollFor, typicalPage } from './layout.ts';
import type { Anchor, Fit, Point } from './layout.ts';
import { pageUrl } from './pageUrl.ts';

/** What the reader can ask of the scrolling column. */
export interface ScrollApi {
  toPage(page: number): void;
  /** Scrolls by [dy] pixels (down is positive). */
  by(dy: number): void;
  toTop(): void;
  toBottom(): void;
  /** Whether the column is scrolled to its very end. */
  atBottom(): boolean;
}

interface Props {
  comic: OpenComic;
  /** How each page is sized to the window; the zoom is on top of it. */
  fit: Fit;
  zoom: number;
  /** The point in the window a zoom is made around, if it isn't the middle. */
  focal: { current: Point | null };
  /** The page to open at. */
  start: number;
  apiRef: { current: ScrollApi | null };
  /** Told which page is being read as the column is scrolled. */
  onPage(page: number): void;
  /** Zooms by this factor, around the focal point; the reader keeps the zoom level and its limits. */
  onZoomBy(factor: number): void;
  /** The window was clicked (not dragged): in scroll mode there are no zones, so a click anywhere is the middle's. */
  onClick(): void;
  /** The window was double-clicked, which zooms (here), so the click before it is not a click of its own. */
  onDoubleClick(): void;
  /** The wheel has been turned further down at the very end of the column, after a rest. */
  onPastEnd(): void;
}

/** Pictures are loaded this far (a share of the window's height) above and below what can be seen. */
const LOAD_MARGIN = '150% 0px';
/** The page being read is the one under this share of the window's height, from the top. */
const READING_LINE = 0.3;
/** Space between pages, in pixels. */
const GAP = 4;
/** A press that moves less than this is not a drag. */
const DRAG_FROM = 4;
/** After one wheel turn, the wheel must rest this long before a turn at the end counts as stepping past it. */
const WHEEL_REST_MS = 250;
/** What a double-click zooms to. */
export const DOUBLE_CLICK_ZOOM = 2;

export function ScrollView({ comic, fit, zoom, focal, start, apiRef, onPage, onZoomBy, onPastEnd, onClick, onDoubleClick: onDouble }: Props) {
  const box = useRef<HTMLDivElement>(null);
  const wraps = useRef<(HTMLDivElement | null)[]>([]);
  const [, redraw] = useState(0);
  const sizes = useRef(new Map<number, { w: number; h: number }>()).current;
  const near = useRef(new Set<number>()).current;
  const broken = useRef(new Set<number>()).current;
  const tries = useRef(new Map<number, number>()).current; // page -> how many times it has been asked again
  const width = useRef(0);
  const height = useRef(0);
  const jumpedTo = useRef<number | null>(null);
  const reported = useRef(-1);
  // Where the window is, as a page and how far down it (not pixels: see `anchorAt`), and the scroll position that was set
  // or seen last, to tell the reader's own scrolling from a change of layout.
  const place = useRef<Anchor>({ page: start, within: 0 });
  const lastTop = useRef(0);
  // The window's width has changed and the pages are about to be redrawn to it.
  const resizing = useRef(false);
  const waitingToStart = useRef<number | null>(start);
  const drag = useRef<{ x: number; y: number; left: number; top: number; moved: boolean } | null>(null);
  const lastZoom = useRef(zoom);
  const lastFit = useRef(fit);
  // The fit changed in this drawing: the zoom's scrolling does not apply, and the window goes back to its page, at the left edge.
  const fitChanged = useRef(false);
  const last = comic.pageCount - 1;
  const lastWheel = useRef(0);
  const props = useRef({ onPage, onZoomBy, onPastEnd, onClick, onDouble });
  props.current = { onPage, onZoomBy, onPastEnd, onClick, onDouble };

  // A page changing fit changes every page's height: the place is noted before they are drawn, and restored after.
  if (lastFit.current !== fit) {
    lastFit.current = fit;
    fitChanged.current = true;
    if (waitingToStart.current === null) {
      capture();
      resizing.current = true;
    }
  }

  // A page not seen yet is drawn as a typical page would be, until its own size arrives.
  const guess = typicalPage([...sizes.values()]);

  function drawn(page: number): { w: number; h: number } {
    return drawnSize(fit, zoom, { w: width.current, h: height.current }, sizes.get(page) ?? guess);
  }

  function report(page: number): void {
    if (page === reported.current) return;
    reported.current = page;
    props.current.onPage(page);
  }

  // Notes where the top of the window is, in the layout as it is now.
  function capture(): void {
    const el = box.current;
    if (!el) return;
    const tops: number[] = [];
    const heights: number[] = [];
    for (const wrap of wraps.current) {
      tops.push(wrap?.offsetTop ?? 0);
      heights.push(wrap?.offsetHeight ?? 0);
    }
    place.current = anchorAt(tops, heights, el.scrollTop);
    lastTop.current = el.scrollTop;
  }

  // Puts the window back at the noted place after the layout changed under it: a page's real size arriving, or a new width.
  function restore(): void {
    const el = box.current;
    const wrap = wraps.current[place.current.page];
    if (!el || !wrap || waitingToStart.current !== null) return;
    if (!resizing.current && Math.abs(el.scrollTop - lastTop.current) > 1) {
      capture(); // the reader scrolled since: that is the place now
      return;
    }
    resizing.current = false;
    const top = scrollFor(place.current, wrap.offsetTop, wrap.offsetHeight);
    if (Math.abs(el.scrollTop - top) > 0.5) el.scrollTop = top;
    lastTop.current = el.scrollTop;
  }

  function toPage(page: number): void {
    const el = box.current;
    const wrap = wraps.current[page];
    if (!el || !wrap) return;
    jumpedTo.current = page;
    resizing.current = false;
    place.current = { page, within: 0 };
    el.scrollTop = wrap.offsetTop;
    lastTop.current = el.scrollTop;
    report(page);
  }

  // The page under the reading line: the last one that starts above it.
  function readingPage(): number {
    const el = box.current!;
    if (el.scrollTop + el.clientHeight >= el.scrollHeight - 2) return last;
    const line = el.scrollTop + el.clientHeight * READING_LINE;
    let low = 0;
    let high = last;
    while (low < high) {
      const mid = (low + high + 1) >> 1;
      if ((wraps.current[mid]?.offsetTop ?? 0) <= line) low = mid;
      else high = mid - 1;
    }
    return low;
  }

  apiRef.current = {
    toPage,
    by(dy) {
      jumpedTo.current = null;
      box.current?.scrollBy(0, dy);
    },
    toTop() {
      toPage(0);
    },
    toBottom() {
      const el = box.current;
      if (!el) return;
      jumpedTo.current = null;
      el.scrollTop = el.scrollHeight;
    },
    atBottom() {
      const el = box.current;
      return !!el && el.scrollTop + el.clientHeight >= el.scrollHeight - 2;
    },
  };

  useEffect(() => {
    const el = box.current!;
    let frame = 0;
    const onScroll = () => {
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        if (!resizing.current) capture();
        // After a jump the page asked for is the one being read, even if it can't reach the reading line.
        if (jumpedTo.current === null) report(readingPage());
      });
    };
    el.addEventListener('scroll', onScroll, { passive: true });
    const resize = new ResizeObserver(() => {
      // The height is the window's own, scroll bar included, so a sideways scroll bar appearing doesn't resize the pages.
      if (Math.abs(el.clientWidth - width.current) < 1 && Math.abs(el.offsetHeight - height.current) < 1) return;
      // Every page changes height with the width: note the place first, and put the window back at it once they are drawn.
      if (!resizing.current && waitingToStart.current === null) capture();
      resizing.current = true;
      width.current = el.clientWidth;
      height.current = el.offsetHeight;
      // Drawn on the next frame, so the change of size is not part of the one being measured.
      requestAnimationFrame(() => redraw((n) => n + 1));
    });
    resize.observe(el);
    // Pictures are loaded for the pages near the window only.
    const seen = new IntersectionObserver(
      (entries) => {
        let changed = false;
        for (const entry of entries) {
          const page = Number((entry.target as HTMLElement).dataset.page);
          if (entry.isIntersecting ? !near.has(page) : near.has(page)) {
            if (entry.isIntersecting) near.add(page);
            else near.delete(page);
            changed = true;
          }
        }
        if (changed) redraw((n) => n + 1);
      },
      { root: el, rootMargin: LOAD_MARGIN },
    );
    for (const wrap of wraps.current) if (wrap) seen.observe(wrap);
    return () => {
      el.removeEventListener('scroll', onScroll);
      cancelAnimationFrame(frame);
      resize.disconnect();
      seen.disconnect();
      apiRef.current = null;
    };
  }, []);

  // Once the window's width is known, the page the comic was opened at can be scrolled to.
  useLayoutEffect(() => {
    if (width.current > 0 && waitingToStart.current !== null) {
      const page = waitingToStart.current;
      waitingToStart.current = null;
      if (page > 0) toPage(page);
      else report(0);
    }
  });

  // A change of zoom keeps the spot under the focal point where it was.
  useLayoutEffect(() => {
    const el = box.current;
    const before = lastZoom.current;
    lastZoom.current = zoom;
    if (!el || before === zoom || fitChanged.current) return;
    const ratio = zoom / before;
    const at = focal.current ?? { x: el.clientWidth / 2, y: el.clientHeight / 2 };
    el.scrollTop = (el.scrollTop + at.y) * ratio - at.y;
    el.scrollLeft = (el.scrollLeft + at.x) * ratio - at.x;
    focal.current = null;
    capture();
  }, [zoom]);

  // After every drawing: if a page's size or the window's width changed the layout, the window goes back to where it was.
  useLayoutEffect(() => {
    restore();
    if (fitChanged.current) {
      fitChanged.current = false;
      if (box.current) box.current.scrollLeft = 0;
    }
  });

  function onPointerDown(event: PointerEvent): void {
    const el = event.currentTarget as HTMLDivElement;
    jumpedTo.current = null;
    // A press on the scroll bar is the scroll bar's.
    const box_ = el.getBoundingClientRect();
    if (event.button !== 0 || event.clientX - box_.left >= el.clientWidth || event.clientY - box_.top >= el.clientHeight) return;
    el.setPointerCapture(event.pointerId);
    drag.current = { x: event.clientX, y: event.clientY, left: el.scrollLeft, top: el.scrollTop, moved: false };
  }

  function onPointerMove(event: PointerEvent): void {
    const from = drag.current;
    if (!from) return;
    const dx = event.clientX - from.x;
    const dy = event.clientY - from.y;
    if (!from.moved && Math.hypot(dx, dy) < DRAG_FROM) return;
    from.moved = true;
    const el = event.currentTarget as HTMLDivElement;
    el.classList.add('is-panning');
    el.scrollLeft = from.left - dx;
    el.scrollTop = from.top - dy;
  }

  function onPointerUp(event: PointerEvent): void {
    const from = drag.current;
    drag.current = null;
    box.current?.classList.remove('is-panning');
    // A press that wasn't dragged, let go of normally (not a cancelled one), is a click.
    if (from && !from.moved && event.type === 'pointerup' && event.button === 0) props.current.onClick();
  }

  function onWheel(event: WheelEvent): void {
    jumpedTo.current = null;
    const rested = performance.now() - lastWheel.current > WHEEL_REST_MS;
    lastWheel.current = performance.now();
    if (!event.ctrlKey) {
      // The wheel scrolls the column itself; a turn after a rest, with nowhere left to go, steps past the end.
      if (rested && event.deltaY > 0 && apiRef.current?.atBottom()) props.current.onPastEnd();
      return;
    }
    event.preventDefault();
    const box_ = (event.currentTarget as HTMLElement).getBoundingClientRect();
    focal.current = { x: event.clientX - box_.left, y: event.clientY - box_.top };
    props.current.onZoomBy(Math.exp(-event.deltaY * 0.002));
  }

  function onDoubleClick(event: MouseEvent): void {
    props.current.onDouble();
    const box_ = (event.currentTarget as HTMLElement).getBoundingClientRect();
    focal.current = { x: event.clientX - box_.left, y: event.clientY - box_.top };
    props.current.onZoomBy(zoom > 1.001 ? 1 / zoom : DOUBLE_CLICK_ZOOM / zoom);
  }

  const pages = Array.from({ length: comic.pageCount }, (_, page) => page);

  return (
    <div
      ref={box}
      class={`rd-scroll${zoom > 1.001 ? ' can-pan' : ''}`}
      onPointerDown={onPointerDown}
      onPointerMove={onPointerMove}
      onPointerUp={onPointerUp}
      onPointerCancel={onPointerUp}
      onWheel={onWheel}
      onDblClick={onDoubleClick}
    >
      <div class="rd-col">
        {pages.map((page) => {
          const size = drawn(page);
          return (
            <div
              key={page}
              ref={(el) => {
                wraps.current[page] = el;
              }}
              class="rd-sp"
              data-page={page}
              style={{ width: `${size.w}px`, height: `${size.h}px`, marginBottom: page === last ? 0 : `${GAP}px` }}
            >
              {near.has(page) && broken.has(page) && (
                <div class="rd-problem" role="alert">
                  <div>Page {page + 1} couldn't be loaded.</div>
                  <button
                    class="rd-back"
                    onClick={() => {
                      broken.delete(page);
                      tries.set(page, (tries.get(page) ?? 0) + 1);
                      redraw((n) => n + 1);
                    }}
                  >
                    Try again
                  </button>
                </div>
              )}
              {near.has(page) && !broken.has(page) && (
                <img
                  key={tries.get(page) ?? 0}
                  src={pageUrl(comic, page)}
                  alt={`Page ${page + 1}`}
                  draggable={false}
                  decoding="async"
                  onLoad={(event) => {
                    const img = event.currentTarget;
                    const before = sizes.get(page);
                    if (before && before.w === img.naturalWidth && before.h === img.naturalHeight) return;
                    sizes.set(page, { w: img.naturalWidth, h: img.naturalHeight });
                    redraw((n) => n + 1);
                  }}
                  onError={() => {
                    broken.add(page);
                    redraw((n) => n + 1);
                  }}
                />
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
}
