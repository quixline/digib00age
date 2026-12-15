// The reader's page placement and keys (v2.12 Item 3, step 2): plain numbers and key names, no window.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { commandFor } from '../src/renderer/src/reader/keys.ts';
import type { KeyPress } from '../src/renderer/src/reader/keys.ts';
import {
  anchorAt,
  baseScale,
  clampZoom,
  drawnSize,
  panBy,
  place,
  roomToMove,
  scrollFor,
  startAt,
  typicalPage,
  DEFAULT_SCROLL_FIT,
  zoneOf,
  zoomAround,
} from '../src/renderer/src/reader/layout.ts';
import { titleOfFile, whereIsFile } from '../src/main/pages/comic-info.ts';

const view = { w: 1000, h: 600 };
const tall = { w: 800, h: 1200 }; // a portrait page
const near = (actual: number, expected: number, message?: string) => assert.ok(Math.abs(actual - expected) < 1e-6, `${message ?? ''} ${actual} vs ${expected}`);

test('each fit scales a page the way its name says', () => {
  near(baseScale('page', view, tall), 0.5, 'whole page in the window'); // height decides
  near(baseScale('width', view, tall), 1.25);
  near(baseScale('height', view, tall), 0.5);
  near(baseScale('actual', view, tall), 1);
  near(baseScale('page', view, { w: 2000, h: 300 }), 0.5, 'a wide page: width decides');
});

test('a window or page with no size yet changes nothing', () => {
  for (const fit of ['page', 'width', 'height', 'actual'] as const) {
    assert.equal(baseScale(fit, { w: 0, h: 0 }, tall), 1);
    assert.equal(baseScale(fit, view, { w: 0, h: 0 }), 1);
  }
});

test('zoom is kept between 1 and 5 times the fit', () => {
  assert.equal(clampZoom(0.2), 1);
  assert.equal(clampZoom(9), 5);
  assert.equal(clampZoom(2.5), 2.5);
  assert.deepEqual(drawnSize('page', 2, view, tall), { w: 800, h: 1200 });
});

test('a page that fits is centred, and one that does not is held against the window edges', () => {
  assert.deepEqual(place(view, { w: 400, h: 600 }, { x: 0, y: 0 }), { x: 300, y: 0 });
  assert.deepEqual(place(view, { w: 1200, h: 1800 }, { x: 50, y: 50 }), { x: 0, y: 0 }, 'no gap on the near sides');
  assert.deepEqual(place(view, { w: 1200, h: 1800 }, { x: -9999, y: -9999 }), { x: -200, y: -1200 }, 'no gap on the far sides');
});

test('a page a pixel too big does not scroll', () => {
  const size = { w: 1000.5, h: 600 };
  assert.deepEqual(roomToMove(view, size, { x: 0, y: 0 }), { up: false, down: false, left: false, right: false });
});

test('a page is turned to at its top, and its left edge if it is wider than the window', () => {
  assert.deepEqual(startAt(view, { w: 1200, h: 1800 }), { x: 0, y: 0 });
  assert.deepEqual(startAt(view, { w: 400, h: 1800 }), { x: 300, y: 0 });
});

test('panning stops at the edges and says where there is more to see', () => {
  const size = { w: 1000, h: 1500 };
  let at = startAt(view, size);
  assert.deepEqual(roomToMove(view, size, at), { up: false, down: true, left: false, right: false });
  at = panBy(view, size, at, 0, -400);
  assert.equal(at.y, -400);
  assert.deepEqual(roomToMove(view, size, at), { up: true, down: true, left: false, right: false });
  at = panBy(view, size, at, 0, -9999);
  assert.equal(at.y, -900);
  assert.deepEqual(roomToMove(view, size, at), { up: true, down: false, left: false, right: false });
  assert.equal(panBy(view, size, at, 0, 99999).y, 0);
  assert.equal(panBy(view, size, at, 500, 0).x, 0, 'a page as wide as the window has no sideways room');
});

test('zooming keeps the spot under the pointer where it is, as far as the edges allow', () => {
  const fit = 'page' as const;
  const from = { zoom: 1, at: place(view, drawnSize(fit, 1, view, tall), { x: 0, y: 0 }) };
  // The page is 400 x 600, centred: left edge at x = 300.
  assert.deepEqual(from.at, { x: 300, y: 0 });
  const focal = { x: 450, y: 150 }; // a share of 0.375 across the page and 0.25 down it
  const result = zoomAround(fit, view, tall, from, 3, focal);
  const size = drawnSize(fit, 3, view, tall); // 1200 x 1800
  assert.equal(result.zoom, 3);
  near((focal.y - result.at.y) / size.h, 0.25, 'the same share down');
  // Across, the left edge would have to go past the window's, so it stops there.
  assert.equal(result.at.x, 0);
  // From the middle, nothing is in the way.
  const middle = zoomAround(fit, view, tall, from, 3, { x: 500, y: 300 });
  near((500 - middle.at.x) / size.w, 0.5, 'the middle stays the middle');
  near((300 - middle.at.y) / size.h, 0.5);
});

test('zooming in and back out returns the page to where it was', () => {
  const from = { zoom: 1, at: { x: 300, y: 0 } };
  const out = zoomAround('page', view, tall, zoomAround('page', view, tall, from, 3, { x: 500, y: 300 }), 1, { x: 500, y: 300 });
  assert.equal(out.zoom, 1);
  assert.deepEqual(out.at, { x: 300, y: 0 });
});

test('zoom asked for beyond the limits stops at them', () => {
  const from = { zoom: 1, at: { x: 300, y: 0 } };
  assert.equal(zoomAround('page', view, tall, from, 50, { x: 500, y: 300 }).zoom, 5);
  assert.equal(zoomAround('page', view, tall, from, 0.1, { x: 500, y: 300 }).zoom, 1);
});

test('a click turns the page in the outer quarters only', () => {
  assert.equal(zoneOf(0, 1000), 'previous');
  assert.equal(zoneOf(249, 1000), 'previous');
  assert.equal(zoneOf(250, 1000), 'middle');
  assert.equal(zoneOf(749, 1000), 'middle');
  assert.equal(zoneOf(750, 1000), 'next');
  assert.equal(zoneOf(999, 1000), 'next');
  assert.equal(zoneOf(5, 0), 'middle');
});

// --- keys ---

const key = (name: string, over: Partial<KeyPress> = {}): KeyPress => ({ key: name, shiftKey: false, ctrlKey: false, altKey: false, metaKey: false, ...over });

test('the keys are the ones in the spec', () => {
  const type = (press: KeyPress) => commandFor(press)?.type;
  assert.equal(type(key('ArrowRight')), 'next');
  assert.equal(type(key('PageDown')), 'next');
  assert.equal(type(key('ArrowLeft')), 'previous');
  assert.equal(type(key('PageUp')), 'previous');
  assert.equal(type(key('ArrowDown')), 'down');
  assert.equal(type(key('ArrowUp')), 'up');
  assert.equal(type(key(' ')), 'screenDown');
  assert.equal(type(key(' ', { shiftKey: true })), 'screenUp');
  assert.equal(type(key('Home')), 'first');
  assert.equal(type(key('End')), 'last');
  assert.equal(type(key('+')), 'zoomIn');
  assert.equal(type(key('=')), 'zoomIn');
  assert.equal(type(key('-')), 'zoomOut');
  assert.equal(type(key('0')), 'zoomReset');
  assert.equal(type(key('f')), 'fullScreen');
  assert.equal(type(key('F')), 'fullScreen');
  assert.equal(type(key('Escape')), 'escape');
});

test('keys 1 to 4 choose the fit, as the menu shows', () => {
  assert.deepEqual(commandFor(key('1')), { type: 'fit', fit: 'page' });
  assert.deepEqual(commandFor(key('2')), { type: 'fit', fit: 'width' });
  assert.deepEqual(commandFor(key('3')), { type: 'fit', fit: 'height' });
  assert.deepEqual(commandFor(key('4')), { type: 'fit', fit: 'actual' });
  assert.equal(commandFor(key('5')), null);
});

test('a key held with Ctrl, Alt or the system key is the menu\'s, and other keys are not used', () => {
  assert.equal(commandFor(key('+', { ctrlKey: true })), null);
  assert.equal(commandFor(key('o', { ctrlKey: true })), null);
  assert.equal(commandFor(key('f', { altKey: true })), null);
  assert.equal(commandFor(key('ArrowRight', { metaKey: true })), null);
  assert.equal(commandFor(key('x')), null);
  assert.equal(commandFor(key('Enter')), null);
});

// --- scroll mode keeps its place as "this page, this far down it" (BUG-082) ---

// Pages stacked from 0 with a 4px gap: tops and heights of a column of three pages.
const column = (heights: number[]) => {
  const tops: number[] = [];
  let y = 0;
  for (const h of heights) {
    tops.push(y);
    y += h + 4;
  }
  return { tops, heights };
};

test('a scroll position is the page at the top of the window and how far down it the window is', () => {
  const { tops, heights } = column([1000, 800, 1200]);
  assert.deepEqual(anchorAt(tops, heights, 0), { page: 0, within: 0 });
  assert.deepEqual(anchorAt(tops, heights, 500), { page: 0, within: 0.5 });
  assert.deepEqual(anchorAt(tops, heights, 1004), { page: 1, within: 0 }); // exactly at the top of page 2
  near(anchorAt(tops, heights, 1404).within, 0.5);
  assert.equal(anchorAt(tops, heights, 1404).page, 1);
  // In the gap between pages the window is at the end of the page above.
  assert.deepEqual(anchorAt(tops, heights, 1002), { page: 0, within: 1 });
});

test('the same place is found again when every page changes height', () => {
  const before = column([1000, 800, 1200]);
  const place = anchorAt(before.tops, before.heights, 1404); // half way down page 2
  // The window got wider: every page is 1.5 times as tall (the pages above change too).
  const after = column([1500, 1200, 1800]);
  const top = scrollFor(place, after.tops[place.page], after.heights[place.page]);
  assert.equal(top, after.tops[1] + 600);
  assert.deepEqual(anchorAt(after.tops, after.heights, top), { page: 1, within: 0.5 });
});

test('a page whose size was guessed keeps the window where it was when the real size arrives', () => {
  // Opened at page 3 while every page was guessed at 1127 tall; the pages then turn out to be 1878 tall.
  const guessed = column([1127, 1127, 1127, 1127]);
  const place = { page: 2, within: 0 };
  assert.equal(scrollFor(place, guessed.tops[2], guessed.heights[2]), guessed.tops[2]);
  const real = column([1878, 1878, 1878, 1878]);
  assert.equal(scrollFor(place, real.tops[2], real.heights[2]), real.tops[2]); // still the top of page 3, not page 2
});

test('an empty column has no place to keep', () => {
  assert.deepEqual(anchorAt([], [], 100), { page: 0, within: 0 });
  assert.equal(scrollFor({ page: 0, within: 0.5 }, 0, 0), 0);
});

// --- scroll mode's fit (v2.13 Item 7) ---

test('in scroll mode every page is sized by the fit and the zoom, whatever its own size', () => {
  const small = { w: 400, h: 600 };
  const big = { w: 2000, h: 3000 };
  for (const page of [small, big]) {
    near(drawnSize('width', 1, view, page).w, 1000, 'fit width: as wide as the window');
    near(drawnSize('height', 1, view, page).h, 600, 'fit height: as tall as the window');
    const whole = drawnSize('page', 1, view, page);
    assert.ok(whole.w <= 1000 + 1e-6 && whole.h <= 600 + 1e-6, 'fit page: the whole page in the window');
    assert.deepEqual(drawnSize('actual', 1, view, page), page);
    near(drawnSize('width', 2, view, page).w, 2000, 'zoom is on top of the fit');
  }
});

test('scroll mode starts on fit width', () => {
  assert.equal(DEFAULT_SCROLL_FIT, 'width');
});

test('a page not seen yet is taken to be the average of those seen, or a portrait page', () => {
  assert.deepEqual(typicalPage([]), { w: 1000, h: 1500 });
  const guess = typicalPage([{ w: 1000, h: 1500 }, { w: 2000, h: 2000 }, { w: 0, h: 0 }]);
  near(guess.w, 1500);
  near(guess.h / guess.w, 1.25, 'average height-to-width');
});

// --- what the title bar says ---

test('the title is the file name without its ending', () => {
  assert.equal(titleOfFile('D:\\Comics\\Hollow Crown\\Hollow Crown #4.cbz'), 'Hollow Crown #4');
  assert.equal(titleOfFile('/home/me/comics/Neon Harbour 3.CBR'), 'Neon Harbour 3');
  assert.equal(titleOfFile('/home/me/a.b.cbz'), 'a.b');
  assert.equal(titleOfFile('/home/me/.cbz'), '.cbz');
  assert.equal(titleOfFile('plain'), 'plain');
});

test('the line under the title says whether the file is here or on the network', () => {
  assert.equal(whereIsFile('D:\\Comics\\Hollow Crown\\Hollow Crown #4.cbz'), 'On this PC · D:\\Comics\\Hollow Crown');
  assert.equal(whereIsFile('\\\\server\\share\\Comics\\One.cbz'), 'On the network · \\\\server\\share\\Comics');
  assert.equal(whereIsFile('/home/me/comics/One.cbz'), 'On this PC · /home/me/comics');
});
