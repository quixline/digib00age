'use strict';
// Marks and progress drawn on a cover (dev/docs/STYLE_SPEC.md): favourite star, review
// flag, and the progress bar at its foot. Styles are in css/components.css; DG_ICONS
// comes from shared/icons.js. `box` is the positioned, clipping element round a cover.

/** Percentage for a cover's progress bar, or null for no bar. */
function coverPercent(state, done, total) {
  if (state === 'state-read') return 100;
  if (state !== 'state-part-read') return null;
  if (!(total > 0)) return 0;
  return Math.min(100, Math.round(((done || 0) / total) * 100));
}

/** A library card's bar. `linksToIssue` cards stand for one issue and go by its pages; a
    series uses the server's figure, or its finished issues if the server has none. */
function cardPercent(card, state, linksToIssue) {
  if (state !== 'state-part-read') return coverPercent(state);
  if (linksToIssue && card.page_count > 0) return coverPercent(state, card.current_page, card.page_count);
  if (!linksToIssue && card.progress_percent != null) return card.progress_percent;
  return coverPercent(state, card.read_count, card.issue_count);
}

const COVER_MARKS = {
  fav:  { icon: 'star', label: 'Favourite' },
  flag: { icon: 'flag', label: 'Flagged for review' },
};

function buildCoverMark(kind) {
  const mark = document.createElement('span');
  mark.className = `dg-mark dg-${kind}`;
  mark.setAttribute('role', 'img');
  mark.setAttribute('aria-label', COVER_MARKS[kind].label);
  mark.innerHTML = DG_ICONS[COVER_MARKS[kind].icon];
  return mark;
}

function setCoverMark(box, kind, on) {
  const existing = box.querySelector(`:scope > .dg-${kind}`);
  if (on && !existing) box.appendChild(buildCoverMark(kind));
  else if (!on && existing) existing.remove();
}

/** The bar down a list row's left edge, in the card or row round `box`: the same figure as the bar at
    the foot of the cover. A card in a grid carries it too, hidden by CSS. */
function setSideBar(box, percent) {
  const card = box.closest('.cover-card, .issue-row');
  if (!card) return;
  let side = card.querySelector(':scope > .dg-side');
  if (!side) {
    side = document.createElement('span');
    side.className = 'dg-side';
    side.setAttribute('aria-hidden', 'true');
    card.prepend(side);
  }
  side.style.setProperty('--dg-pct', `${percent ?? 0}%`);
}

function setCoverBar(box, percent) {
  setSideBar(box, percent);
  let bar = box.querySelector(':scope > .dg-bar');
  if (percent === null) {
    if (bar) bar.remove();
    return;
  }
  if (!bar) {
    bar = document.createElement('div');
    bar.className = 'dg-bar';
    bar.appendChild(document.createElement('span'));
    box.appendChild(bar);
  }
  bar.firstChild.style.width = `${percent}%`;
}

/** Everything a card's cover carries when it is first drawn. */
function addCoverMarks(box, { favourite, flagged, percent }) {
  setCoverMark(box, 'fav', !!favourite);
  setCoverMark(box, 'flag', !!flagged);
  setCoverBar(box, percent);
  // The cover is not in its card yet, as the caller appends it next: draw the side bar once it is.
  queueMicrotask(() => setSideBar(box, percent));
}

if (typeof module !== 'undefined') module.exports = { cardPercent, coverPercent, setCoverBar };
