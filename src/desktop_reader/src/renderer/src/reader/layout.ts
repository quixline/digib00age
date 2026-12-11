// Where a page sits in the reader's window, as plain numbers so it can be tested without a window.
// Zoom is relative to the fit: 1 is the page as the fit shows it, up to 5 times that.

export type Fit = 'page' | 'width' | 'height' | 'actual';

export const MIN_ZOOM = 1;
export const MAX_ZOOM = 5;
/** One step of the + and - keys and buttons. */
export const ZOOM_STEP = 1.25;

export interface Size {
  w: number;
  h: number;
}

export interface Point {
  x: number;
  y: number;
}

/** How much a page is scaled by the fit alone. A window or page with no size yet is left as it is. */
export function baseScale(fit: Fit, view: Size, page: Size): number {
  if (view.w <= 0 || view.h <= 0 || page.w <= 0 || page.h <= 0) return 1;
  switch (fit) {
    case 'page':
      return Math.min(view.w / page.w, view.h / page.h);
    case 'width':
      return view.w / page.w;
    case 'height':
      return view.h / page.h;
    case 'actual':
      return 1;
  }
}

export function clampZoom(zoom: number): number {
  return Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, zoom));
}

/** The size the page is drawn at. */
export function drawnSize(fit: Fit, zoom: number, view: Size, page: Size): Size {
  const scale = baseScale(fit, view, page) * zoom;
  return { w: page.w * scale, h: page.h * scale };
}

// A page that is a pixel or so too big is not worth scrolling.
const SLACK = 1;

function placeAxis(view: number, size: number, at: number): number {
  return size <= view + SLACK ? (view - size) / 2 : Math.min(0, Math.max(view - size, at));
}

/** Where the page's top-left corner is, given where it was put: centred along an axis it fits in, never leaving a gap along one it doesn't. */
export function place(view: Size, size: Size, at: Point): Point {
  return { x: placeAxis(view.w, size.w, at.x), y: placeAxis(view.h, size.h, at.y) };
}

/** Where a page starts when it is turned to: its top, and its left edge if it is wider than the window. */
export function startAt(view: Size, size: Size): Point {
  return place(view, size, { x: 0, y: 0 });
}

/** Moves the page by [dx] and [dy], stopping at its edges. */
export function panBy(view: Size, size: Size, at: Point, dx: number, dy: number): Point {
  const here = place(view, size, at);
  return place(view, size, { x: here.x + dx, y: here.y + dy });
}

/** Whether there is more of the page to see in each direction. */
export function roomToMove(view: Size, size: Size, at: Point): { up: boolean; down: boolean; left: boolean; right: boolean } {
  const here = place(view, size, at);
  return {
    up: here.y < -SLACK,
    down: here.y + size.h > view.h + SLACK,
    left: here.x < -SLACK,
    right: here.x + size.w > view.w + SLACK,
  };
}

/** Zooms to [zoom] keeping the part of the page under [focal] (a point in the window) where it is. */
export function zoomAround(
  fit: Fit,
  view: Size,
  page: Size,
  from: { zoom: number; at: Point },
  zoom: number,
  focal: Point,
): { zoom: number; at: Point } {
  const next = clampZoom(zoom);
  const before = drawnSize(fit, from.zoom, view, page);
  const here = place(view, before, from.at);
  const after = drawnSize(fit, next, view, page);
  // The point of the page under the focal point, as a share of the page.
  const share = { x: before.w > 0 ? (focal.x - here.x) / before.w : 0.5, y: before.h > 0 ? (focal.y - here.y) / before.h : 0.5 };
  const at = place(view, after, { x: focal.x - share.x * after.w, y: focal.y - share.y * after.h });
  return { zoom: next, at };
}

/** Which zone of the window a click was in: the left quarter turns back, the right quarter forward, the middle half neither. */
export function zoneOf(x: number, width: number): 'previous' | 'middle' | 'next' {
  if (width <= 0) return 'middle';
  const share = x / width;
  return share < 0.25 ? 'previous' : share >= 0.75 ? 'next' : 'middle';
}
