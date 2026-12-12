// digib00age — app.js
// Library home (index.html), series detail (series.html), issue detail (issue.html)

// ── Utilities ────────────────────────────────────────────────────────────────

function el(tag, cls, text) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text != null) node.textContent = text;
  return node;
}

// Scanner falls back to series as the issue title whenever a comic has no
// distinct <Title> in its ComicInfo.xml (backend/scanner.py), so most issues'
// title === series. Returns the real distinct title, or null to suppress —
// used to auto-hide the "show issue title on cards" second line rather than
// duplicating the series title on nearly every card.
function distinctIssueTitle(item) {
  const t = (item && item.title || '').trim();
  const s = (item && item.series || '').trim();
  return t && t.toLowerCase() !== s.toLowerCase() ? t : null;
}

// Cascading hover preview for star-rating widgets: hovering star N highlights
// stars 1..N (not just the one under the cursor), so the rightmost star shows
// the whole row gold. CSS :hover alone can't do this (no "preceding sibling"
// selector), so it's done via mouseover/mouseleave delegation on the
// container instead. Only elements with a data-value (the 1-5 stars) take
// part — the selection toolbar's clear (✕) button shares the .rating-star
// class but has no data-value, so it's naturally excluded.
function attachRatingHoverPreview(container) {
  const stars = () => Array.from(container.querySelectorAll('.rating-star[data-value]'));
  container.addEventListener('mouseover', e => {
    const star = e.target.closest('.rating-star[data-value]');
    if (!star) return;
    const value = Number(star.dataset.value);
    stars().forEach(s => s.classList.toggle('is-hover', Number(s.dataset.value) <= value));
  });
  container.addEventListener('mouseleave', () => {
    stars().forEach(s => s.classList.remove('is-hover'));
  });
}

// Horizontal rating row — sits in the info block's count row (alongside
// issue/page count), not overlaid on the cover.
function buildRatingRow(rating) {
  const row = el('div', 'card-rating-row');
  for (let i = 0; i < rating; i++) row.appendChild(el('span', 'rating-star', '★'));
  return row;
}

// Genre ribbon on grid cards — a real link into the fieldview genre filter,
// same pattern as the Series/Issue Detail genre tags and list-genre-tag. The
// card itself is an <a>, so guard clicks with stopPropagation — otherwise
// the card's own navigation would also fire.
function buildGenreRibbon(genres) {
  if (!genres || !genres.length) return null;
  const ribbon = el('a', 'card-genre-ribbon', genres[0]);
  ribbon.href = `/?surface=fieldview&field=genre&value=${encodeURIComponent(genres[0])}`;
  ribbon.addEventListener('click', (e) => e.stopPropagation());
  return ribbon;
}

// Flag-for-review badge (redesigned CoverCard only) — real SVG flag icon,
// same stroke-icon style as the sidebar nav (index.html's .app-sidebar-icon
// SVGs), replacing the emoji-tag pseudo-element the base .cover-card rule
// still uses for Folder View/Series rows.
function buildFlagBadge() {
  const badge = el('span', 'card-flag-badge');
  badge.innerHTML = '<svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z"/><line x1="4" y1="22" x2="4" y2="15" fill="none"/></svg>';
  return badge;
}

// Read-state badge (redesigned CoverCard only) — always-visible dot, top-right
// corner (the corner the old top-right unread-count pill used to own before
// the redesign dropped it — see buildCoverCard). Reuses the select-dot's
// circle shape/size for a consistent card vocabulary, filled with the same
// green used elsewhere for the read state (progress bar, genre-ribbon
// border). Grid, list view, and Home strips all share this markup — only
// list-view's own CSS decides whether the badge is visible there.
function buildReadBadge() {
  return el('span', 'card-read-badge');
}

function debounce(fn, ms) {
  let timer;
  return (...args) => { clearTimeout(timer); timer = setTimeout(() => fn(...args), ms); };
}

// ══════════════════════════════════════════════════════════════════════════════
//  MULTI-SELECT — long-press to select, short tap to add more
//  Attached to single-issue elements (Singles cards, series-detail issue
//  rows, Folder View flat file cards) and, as of DECISIONS.md's 2026-06-23
//  scope correction, Series-aggregate cards too. A selection entry's kind
//  ('issue' | 'series') is tracked in selectedIds so a bulk action can
//  expand a selected series into all its issue ids server-side, while still
//  patching just the one series card's own DOM node + cached counts
//  afterward — see resolveBulkIssueIds().
// ══════════════════════════════════════════════════════════════════════════════

const LONG_PRESS_MS         = 500;
const PRESS_MOVE_TOLERANCE  = 10;  // px — a drag/scroll cancels the long-press

let selectionActive = false;
const selectedIds   = new Map();   // id -> 'issue' | 'series'

// Anchor for shift-click range select — the most recently individually
// selected card. Shift+click on a later card selects every card between
// the anchor and that card (inclusive), same as file-explorer range select.
let selectionAnchorId = null;

// Set true for the duration of a pointerup→click pair handled by the
// selection gesture below, so the delegated click-suppression listener
// (further down) can tell a synthetic post-toggle click was ours even if
// the toggle just exited selection mode (selectionActive would otherwise
// have already flipped false by the time the click event arrives).
let suppressNextClick = false;

// Shared by the long-press gesture (makeSelectable()) and the CoverCard
// select-dot's click handler — either enters selection mode (first pick)
// or toggles this id within an already-active selection.
function selectOrToggle(id, kind = 'issue') {
  if (!selectionActive) enterSelectionMode(id, kind);
  else toggleSelected(id, kind);
}

// Hover-reveal selection circle (grid view only, hidden via CSS in list
// view) — a discoverable, single-click alternative to the long-press
// gesture above. Appended into a card's .cover-img-wrap, same parent as
// the unread-badge/card-progress-bar.
function buildSelectDot(id, kind = 'issue') {
  const dot = el('span', 'select-dot');
  dot.setAttribute('role', 'checkbox');
  dot.setAttribute('aria-label', 'Select');
  dot.dataset.tooltip = 'Select this item';
  dot.addEventListener('click', (e) => {
    e.preventDefault();
    e.stopPropagation();
    selectOrToggle(id, kind);
  });
  return dot;
}

function makeSelectable(element, issueId, kind = 'issue') {
  element.dataset.issueId = issueId;
  // Kept as the original (non-stringified) values — dataset coerces to
  // string, but selectedIds keys on whatever type the caller passed in
  // (numeric ids in practice), so range-select must match that identity.
  element.__selectId   = issueId;
  element.__selectKind = kind;

  let pressTimer     = null;
  let longPressFired = false;
  let startX = 0, startY = 0;

  const clearPress = () => { clearTimeout(pressTimer); pressTimer = null; };

  element.addEventListener('pointerdown', (e) => {
    if (e.pointerType === 'mouse' && e.button !== 0) return;  // ignore right/middle click
    longPressFired = false;
    startX = e.clientX; startY = e.clientY;
    clearPress();
    pressTimer = setTimeout(() => {
      longPressFired = true;
      selectOrToggle(issueId, kind);
    }, LONG_PRESS_MS);
  });

  element.addEventListener('pointermove', (e) => {
    if (!pressTimer) return;
    if (Math.abs(e.clientX - startX) > PRESS_MOVE_TOLERANCE ||
        Math.abs(e.clientY - startY) > PRESS_MOVE_TOLERANCE) {
      clearPress();
    }
  });

  element.addEventListener('pointerup', (e) => {
    const firedLongPress = longPressFired;
    clearPress();
    if (selectionActive) {
      e.preventDefault();
      suppressNextClick = true;
      setTimeout(() => { suppressNextClick = false; }, 0);  // safety net if click never fires
      if (!firedLongPress) {
        if (e.shiftKey && selectionAnchorId !== null && selectionAnchorId !== issueId) {
          selectRange(selectionAnchorId, issueId);  // short shift-tap while already selecting
        } else {
          toggleSelected(issueId, kind);  // short tap while already selecting
        }
      }
    }
    // else: plain short tap, no long-press — let the <a href> navigate normally
  });

  element.addEventListener('pointercancel', clearPress);
}

// Suppress navigation for any click landing on a selectable element while
// selection mode is active. A delegated capture-phase listener is more
// reliable than preventDefault() in the pointerup handler alone, since some
// browsers still dispatch a synthetic click afterward.
document.addEventListener('click', (e) => {
  if (suppressNextClick) {
    suppressNextClick = false;
    e.preventDefault();
    e.stopPropagation();
    return;
  }
  if (selectionActive && e.target.closest('[data-issue-id]')) {
    e.preventDefault();
    e.stopPropagation();
  }
}, true);

function enterSelectionMode(firstId, kind) {
  selectionActive = true;
  selectionAnchorId = firstId;
  showSelectionToolbar();
  toggleSelected(firstId, kind);
}

function exitSelectionMode() {
  if (!selectionActive && selectedIds.size === 0) return;
  selectionActive = false;
  selectionAnchorId = null;
  for (const id of selectedIds.keys()) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) node.classList.remove('selected');
  }
  selectedIds.clear();
  hideSelectionToolbar();
}

// Deselect toolbar button: clears the current selection but leaves selection
// mode (and the toolbar) active, unlike exitSelectionMode()/Done which close it.
function clearSelection() {
  selectionAnchorId = null;
  for (const id of selectedIds.keys()) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) node.classList.remove('selected');
  }
  selectedIds.clear();
  updateSelectionToolbar();
}

function toggleSelected(id, kind = 'issue') {
  if (selectedIds.has(id)) selectedIds.delete(id);
  else selectedIds.set(id, kind);

  const node = document.querySelector(`[data-issue-id="${id}"]`);
  if (node) node.classList.toggle('selected', selectedIds.has(id));

  // Track the most recent card an explicit (non-range) pick landed on, so
  // a later shift-click has a reference point to range from.
  if (selectedIds.has(id)) selectionAnchorId = id;

  if (selectedIds.size === 0) exitSelectionMode();
  else updateSelectionToolbar();
}

// Shift-click range select: selects every selectable card between anchorId
// and targetId (inclusive), in current DOM order, without disturbing cards
// already selected outside that range. Purely additive — mirrors typical
// file-explorer shift-click, doesn't toggle cards already selected off.
function selectRange(anchorId, targetId) {
  const nodes = Array.from(document.querySelectorAll('[data-issue-id]'))
    .filter(n => n.__selectId !== undefined);
  const anchorIdx = nodes.findIndex(n => n.__selectId === anchorId);
  const targetIdx = nodes.findIndex(n => n.__selectId === targetId);
  if (anchorIdx === -1 || targetIdx === -1) return;

  const [lo, hi] = anchorIdx <= targetIdx ? [anchorIdx, targetIdx] : [targetIdx, anchorIdx];
  for (let i = lo; i <= hi; i++) {
    const node = nodes[i];
    if (!selectedIds.has(node.__selectId)) {
      selectedIds.set(node.__selectId, node.__selectKind);
      node.classList.add('selected');
    }
  }
  updateSelectionToolbar();
}

function ensureSelectionToolbar() {
  let bar = document.getElementById('selectionToolbar');
  if (bar) return bar;

  bar = el('div', 'selection-toolbar');
  bar.id = 'selectionToolbar';
  bar.hidden = true;

  const count = el('span', 'selection-count');
  count.id = 'selectionCount';
  bar.appendChild(count);

  const actions = el('div', 'selection-actions');
  const mkBtn = (id, label, handler, tooltip) => {
    const b = el('button', 'selection-action-btn', label);
    b.id   = id;
    b.type = 'button';
    if (tooltip) b.dataset.tooltip = tooltip;
    b.addEventListener('click', handler);
    actions.appendChild(b);
    return b;
  };
  mkBtn('selMarkRead',   'Mark Read',
    () => runBulkAction('/progress/bulk/mark-read',   {}, ids => applyReadStateToDom(ids, 'read')));
  mkBtn('selMarkUnread', 'Mark Unread',
    () => runBulkAction('/progress/bulk/mark-unread', {}, ids => applyReadStateToDom(ids, 'unread')));
  mkBtn('selFavorite',   '★ Favourite', () => {
    const ids = Array.from(selectedIds.keys());
    const allFavorited = ids.length > 0 && ids.every(id => {
      const node = document.querySelector(`[data-issue-id="${id}"]`);
      return node && node.classList.contains('is-favorite');
    });
    const path = allFavorited ? '/progress/bulk/unfavorite' : '/progress/bulk/favorite';
    runBulkAction(path, {}, idsApplied => applyFavoriteToDom(idsApplied, !allFavorited));
  }, 'Favourite selected items, or un-favourite if all already are');
  mkBtn('selQueueReading', '📖 Queue Reading', () => {
    const ids = Array.from(selectedIds.keys());
    const allQueued = ids.length > 0 && ids.every(id => {
      const node = document.querySelector(`[data-issue-id="${id}"]`);
      return node && node.classList.contains('is-queued-reading');
    });
    const path = allQueued ? '/progress/bulk/unqueue-reading' : '/progress/bulk/queue-reading';
    runBulkAction(path, {}, idsApplied => applyQueueReadingToDom(idsApplied, !allQueued));
  }, 'Add selected to Reading Queue, or remove if already queued');
  mkBtn('selFlagReview', '🏷 Flag for Review', () => {
    const ids = Array.from(selectedIds.keys());
    const allFlagged = ids.length > 0 && ids.every(id => {
      const node = document.querySelector(`[data-issue-id="${id}"]`);
      return node && node.classList.contains('is-flagged-review');
    });
    const path = allFlagged ? '/progress/bulk/unflag-review' : '/progress/bulk/flag-review';
    runBulkAction(path, {}, idsApplied => applyFlagReviewToDom(idsApplied, !allFlagged));
  }, 'Flag selected for review, or unflag if already flagged');
  mkBtn('selSendToFullEditor', '→ Send to Full Editor', async () => {
    const originalIds = Array.from(selectedIds.keys());
    if (!originalIds.length) return;

    // Stays in the same tab (PWA-contained navigation, matches the rest of
    // the nav) — find_xml_in_archive per file can take a moment for a large
    // selection, so wait for the add to finish before navigating rather
    // than opening a separate tab to reload once ready.
    showLibraryToast('Sending files to Full Editor…');

    try {
      const issueIds = await resolveBulkIssueIds();
      await apiFetch('/editor/full/files/add-by-issues', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ issue_ids: issueIds }),
      });
      window.location.href = '/editor';
    } catch (_) {
      showLibraryToast('Failed to send files to Full Editor', true);
    }
  }, 'Open selected issues in Full Editor for XML editing');

  const rateWrap = el('div', 'selection-rate');
  const clearStar = el('button', 'rating-star rating-clear', '✕');
  clearStar.type  = 'button';
  clearStar.dataset.tooltip = 'Clear rating for all selected items';
  clearStar.addEventListener('click', () =>
    runBulkAction('/progress/bulk/rate', { rating: 0 }, ids => applyRatingToDom(ids, 0)));
  rateWrap.appendChild(clearStar);
  for (let i = 1; i <= 5; i++) {
    const star = el('button', 'rating-star', '★');
    star.type  = 'button';
    star.dataset.value = i;
    star.dataset.tooltip = 'Set rating for selected items; click again to clear';
    star.addEventListener('click', () => {
      // Clicking a star that already matches every selected card's rating
      // clears it instead — mirrors the issue-page rating control's
      // click-again-to-clear behaviour (BUG-009).
      const ids = Array.from(selectedIds.keys());
      const allAlreadyAtI = ids.length > 0 && ids.every(id => {
        const node = document.querySelector(`[data-issue-id="${id}"]`);
        const row  = node && node.querySelector('.cover-count-row .card-rating-row');
        return (row ? row.children.length : 0) === i;
      });
      const newRating = allAlreadyAtI ? 0 : i;
      runBulkAction('/progress/bulk/rate', { rating: newRating }, idsApplied => applyRatingToDom(idsApplied, newRating));
    });
    rateWrap.appendChild(star);
  }
  attachRatingHoverPreview(rateWrap);
  actions.appendChild(rateWrap);
  bar.appendChild(actions);

  const endWrap    = el('div', 'selection-toolbar-end');
  const deleteBtn  = el('button', 'selection-action-btn selection-action-btn--danger', '🗑 Delete');
  deleteBtn.id     = 'selDelete';
  deleteBtn.type   = 'button';
  deleteBtn.dataset.tooltip = 'Permanently deletes selected files and their data — no going back';
  deleteBtn.addEventListener('click', () => openDeleteConfirmModal());
  endWrap.appendChild(deleteBtn);
  const deselectBtn = el('button', 'selection-action-btn', 'Deselect');
  deselectBtn.id     = 'selDeselect';
  deselectBtn.type   = 'button';
  deselectBtn.dataset.tooltip = 'Clear selection but stay in selection mode';
  deselectBtn.addEventListener('click', () => clearSelection());
  const doneBtn    = el('button', 'selection-done-btn', 'Done');
  doneBtn.id       = 'selDone';
  doneBtn.type     = 'button';
  doneBtn.dataset.tooltip = 'Exit selection mode';
  doneBtn.addEventListener('click', () => exitSelectionMode());
  endWrap.append(deselectBtn, doneBtn);
  bar.appendChild(endWrap);

  document.body.appendChild(bar);
  return bar;
}

function showSelectionToolbar() {
  ensureSelectionToolbar().hidden = false;
  updateSelectionToolbar();
}

function hideSelectionToolbar() {
  const bar = document.getElementById('selectionToolbar');
  if (bar) bar.hidden = true;
}

function updateSelectionToolbar() {
  const countEl = document.getElementById('selectionCount');
  if (countEl) countEl.textContent = `${selectedIds.size} selected`;
}

// Permanent delete confirmation — the app's first custom-modal destructive
// confirmation (Admin's Danger Zone actions all use native confirm()
// instead). Built once and appended to document.body, same pattern as
// ensureSelectionToolbar() above, since none of this page's templates carry
// static .editor-overlay markup to hook into.
function ensureDeleteConfirmModal() {
  let overlay = document.getElementById('deleteConfirmOverlay');
  if (overlay) return overlay;

  overlay = el('div', 'editor-overlay');
  overlay.id = 'deleteConfirmOverlay';
  overlay.hidden = true;

  const modal = el('div', 'editor-modal login-modal');

  const header = el('div', 'editor-modal-header');
  header.appendChild(el('span', 'editor-modal-title', 'Delete'));
  const closeBtn = el('button', 'editor-close-btn', '×');
  closeBtn.type = 'button';
  closeBtn.addEventListener('click', () => { overlay.hidden = true; });
  header.appendChild(closeBtn);
  modal.appendChild(header);

  const msg = el('p', 'editor-field',
    'Are you sure you want to proceed, all data and the files will be deleted, no going back.');
  modal.appendChild(msg);

  const actions = el('div', 'editor-actions');
  const cancelBtn = el('button', 'btn-status-toggle', 'Cancel');
  cancelBtn.type = 'button';
  cancelBtn.addEventListener('click', () => { overlay.hidden = true; });
  const okBtn = el('button', 'btn-danger', 'OK');
  okBtn.type = 'button';
  okBtn.addEventListener('click', async () => {
    overlay.hidden = true;
    await runBulkDelete();
  });
  actions.append(cancelBtn, okBtn);
  modal.appendChild(actions);

  overlay.appendChild(modal);
  overlay.addEventListener('click', (e) => {
    if (e.target === overlay) overlay.hidden = true;
  });

  document.body.appendChild(overlay);
  return overlay;
}

function openDeleteConfirmModal() {
  if (selectedIds.size === 0) return;
  ensureDeleteConfirmModal().hidden = false;
}

// Expands any selected series-aggregate entries into every issue id under
// that series (via the same /series/{id} endpoint the series-detail page
// already uses), so the server-side bulk action actually applies to the
// whole series — not just its cover issue. Plain issue selections pass
// through unchanged.
async function resolveBulkIssueIds() {
  const ids = new Set();
  await Promise.all(Array.from(selectedIds.entries()).map(async ([id, kind]) => {
    if (kind === 'series') {
      const data = await apiFetch(`/series/${id}`);
      for (const issue of data.issues) ids.add(issue.id);
    } else {
      ids.add(id);
    }
  }));
  return Array.from(ids);
}

// Mirrors editor_basic.js's showEditorToast() — same .admin-toast/
// .admin-toast--show/.admin-toast--error CSS (style.css is loaded globally),
// own element id since this page doesn't load editor_basic.js.
function showLibraryToast(msg, isError = false) {
  let toast = document.getElementById('libraryToast');
  if (!toast) {
    toast = document.createElement('div');
    toast.id = 'libraryToast';
    toast.className = 'admin-toast';
    document.body.appendChild(toast);
  }
  toast.textContent = msg;
  toast.classList.toggle('admin-toast--error', isError);
  toast.classList.add('admin-toast--show');
  setTimeout(() => toast.classList.remove('admin-toast--show'), 3500);
}

async function runBulkAction(path, extraBody, applyFn) {
  const originalIds = Array.from(selectedIds.keys());
  if (!originalIds.length) return;
  try {
    const issueIds = await resolveBulkIssueIds();
    await apiFetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ issue_ids: issueIds, ...extraBody }),
    });
    // Patch DOM/cache using the originally selected ids (series cards and
    // their cached aggregate counts), not the expanded per-issue ids —
    // there's no individual DOM node for issues inside an unopened series.
    if (applyFn) applyFn(originalIds);
  } catch (_) {
    // Best-effort — a reload reflects true server state if this failed silently.
  }
}

// Delete is destructive and permanent, so unlike runBulkAction() above this
// doesn't swallow failures silently — a failed request must not be reported
// to the user as a successful delete, and a partial on-disk failure
// (file_errors) needs its own toast rather than a plain success message.
async function runBulkDelete() {
  const originalIds = Array.from(selectedIds.keys());
  if (!originalIds.length) return;
  try {
    const issueIds = await resolveBulkIssueIds();
    const data = await apiFetch('/progress/bulk/delete', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ issue_ids: issueIds }),
    });
    removeIssuesFromDom(originalIds);
    exitSelectionMode();
    if (data.file_errors && data.file_errors.length) {
      showLibraryToast(`Deleted, but ${data.file_errors.length} file(s) could not be removed from disk`, true);
    } else {
      showLibraryToast('Deleted');
    }
  } catch (_) {
    showLibraryToast('Delete failed', true);
  }
}

// Targeted DOM + cache updates so the grid doesn't need a full refetch after
// a bulk action — mirrors the existing single-issue buildStatusButton pattern.
function applyReadStateToDom(ids, status) {
  // Only Singles aggregates are patched below; a series' reading_count /
  // up_next_issue_id can change too, so let the next navigation re-fetch.
  libraryFetchedAt = 0;
  for (const id of ids) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) {
      node.classList.remove('state-read', 'state-reading', 'state-unread', 'state-part-read');
      node.classList.add(status === 'read' ? 'state-read' : 'state-unread');
      // The redesigned cover-card's read badge is a real DOM node
      // (buildReadBadge()), only built into the card at initial render —
      // unlike the class toggle above, it won't appear/disappear on its own,
      // so mirror the class change onto the badge element itself (same
      // pattern as applyFlagReviewToDom's card-flag-badge).
      const wrap = node.querySelector('.cover-img-wrap');
      if (wrap) {
        const existingBadge = wrap.querySelector('.card-read-badge');
        if (status === 'read' && !existingBadge) wrap.appendChild(buildReadBadge());
        else if (status !== 'read' && existingBadge) existingBadge.remove();
      }
    }
    // Singles cards in the browse grid: series_anchor_id IS the issue id —
    // patch the cached aggregate counts so the status-pill filter stays correct.
    const lib = allLibrary.find(s => s.series_anchor_id === id);
    if (lib) {
      if (status === 'read') { lib.read_count = lib.issue_count; lib.unread_count = 0; lib.reading_count = 0; }
      else                   { lib.read_count = 0; lib.unread_count = lib.issue_count; lib.reading_count = 0; }
      // A Singles card has one issue, so no up-next: its list membership
      // follows directly from the new status (mirrors series_status_flags).
      lib.match_read    = status === 'read';
      lib.match_unread  = status !== 'read';
      lib.match_reading = false;
    }
  }
}

function applyFavoriteToDom(ids, value) {
  for (const id of ids) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) node.classList.toggle('is-favorite', value);
    _patchFavoritesInCaches(id, value);
  }

  // CUSTOM_TABS_SPEC.md §10.5 — un-favouriting while viewing the Favourites
  // tab (or with the All-tab Favourites filter active) must remove the card
  // live, not just toggle its star. Fixed once here so both surfaces benefit.
  if (!value) {
    // A favourites-tab's cached pool was already scoped server-side at fetch
    // time (§10.3) — patching the flag alone doesn't re-exclude an entry the
    // way the client-side activeFavorites filter below does on every render,
    // so drop it from the cache outright (best-effort, same tolerance the
    // rest of this bulk-patch family already accepts — a reload reflects
    // true server state, e.g. if another issue in the same series is still
    // favourited).
    for (const tabId of Object.keys(tabLibraryCache)) {
      if (tabBasisTypes[tabId] !== 'favorites') continue;
      tabLibraryCache[tabId] = tabLibraryCache[tabId].filter(s => !ids.includes(s.series_anchor_id));
    }
  }

  if (!value && (activeFavorites || isFavoritesTab(activeSurface))) {
    renderBrowse();
  }
}

// Every cache getFilteredLibrary() might read favorites from — a bulk
// favourite/unfavourite only has a DOM node for series-aggregate cards
// (series_anchor_id), so this patches every pool that could contain one.
function _patchFavoritesInCaches(id, value) {
  const pools = [allLibrary, ...Object.values(tabLibraryCache),
    ...Object.values(viewLibraryCache), ...Object.values(searchLibraryCache)];
  for (const pool of pools) {
    const lib = (pool || []).find(s => s.series_anchor_id === id);
    if (lib) lib.favorites = value;
  }
}

// Reading Queue flag — mirrors applyFavoriteToDom/_patchFavoritesInCaches,
// including CUSTOM_TABS_SPEC.md §10.5's live-removal-on-clear behaviour
// (§10.10 reuses the same principle for the Reading Queue tab).
function applyQueueReadingToDom(ids, value) {
  for (const id of ids) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) node.classList.toggle('is-queued-reading', value);
    _patchQueueReadingInCaches(id, value);
  }

  if (!value) {
    for (const tabId of Object.keys(tabLibraryCache)) {
      if (tabBasisTypes[tabId] !== 'reading_queue') continue;
      tabLibraryCache[tabId] = tabLibraryCache[tabId].filter(s => !ids.includes(s.series_anchor_id));
    }
  }

  if (!value && isReadingQueueTab(activeSurface)) {
    renderBrowse();
  }
}

function _patchQueueReadingInCaches(id, value) {
  const pools = [allLibrary, ...Object.values(tabLibraryCache),
    ...Object.values(viewLibraryCache), ...Object.values(searchLibraryCache)];
  for (const pool of pools) {
    const lib = (pool || []).find(s => s.series_anchor_id === id);
    if (lib) lib.queued_for_reading = value;
  }
}

// Review-queue flag — mirrors applyFavoriteToDom/_patchFavoritesInCaches.
// No dedicated-tab basis type for this flag (unlike favorites' §10.3 case,
// digib00age's call was a filter toggle only), so just re-render when the current
// view is filtered to flagged-only and an item stops matching.
function applyFlagReviewToDom(ids, value) {
  for (const id of ids) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) {
      node.classList.toggle('is-flagged-review', value);
      // The redesigned cover-card's flag icon is a real DOM node
      // (buildFlagBadge()), only built into the card at initial render —
      // unlike the class toggle above, it won't appear/disappear on its own,
      // so mirror the class change onto the badge element itself.
      const wrap = node.querySelector('.cover-img-wrap');
      if (wrap) {
        const existingBadge = wrap.querySelector('.card-flag-badge');
        if (value && !existingBadge) wrap.appendChild(buildFlagBadge());
        else if (!value && existingBadge) existingBadge.remove();
      }
    }
    _patchFlagReviewInCaches(id, value);
  }
  if (!value && activeFlaggedReview) renderBrowse();
}

function _patchFlagReviewInCaches(id, value) {
  const pools = [allLibrary, ...Object.values(tabLibraryCache),
    ...Object.values(viewLibraryCache), ...Object.values(searchLibraryCache)];
  for (const pool of pools) {
    const lib = (pool || []).find(s => s.series_anchor_id === id);
    if (lib) lib.flagged_for_review = value;
  }
}

// Bulk star rating — mirrors applyFavoriteToDom/_patchFavoritesInCaches.
// Swaps the .card-rating-row in place (in the info block's count row, same
// place buildCoverCard()/buildFolderFileCard() render it) so the change is
// visible immediately, without depending on a full reload.
function applyRatingToDom(ids, rating) {
  for (const id of ids) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    const row  = node && node.querySelector('.cover-count-row');
    if (row) {
      const existing = row.querySelector('.card-rating-row');
      if (existing) existing.remove();
      if (rating > 0) row.appendChild(buildRatingRow(rating));
    }
    _patchRatingInCaches(id, rating);
  }
}

function _patchRatingInCaches(id, rating) {
  const pools = [allLibrary, ...Object.values(tabLibraryCache),
    ...Object.values(viewLibraryCache), ...Object.values(searchLibraryCache)];
  for (const pool of pools) {
    const lib = (pool || []).find(s => s.series_anchor_id === id);
    if (lib) lib.personal_rating = rating;
  }
}

// Bulk delete — unlike the patch functions above, the card/row is gone for
// good, so this removes the DOM node and cache entries outright rather than
// flipping a field.
function removeIssuesFromDom(ids) {
  for (const id of ids) {
    const node = document.querySelector(`[data-issue-id="${id}"]`);
    if (node) node.remove();
  }
  const pools = [allLibrary, ...Object.values(tabLibraryCache),
    ...Object.values(viewLibraryCache), ...Object.values(searchLibraryCache)];
  for (const pool of pools) {
    if (!pool) continue;
    for (let i = pool.length - 1; i >= 0; i--) {
      if (ids.includes(pool[i].series_anchor_id)) pool.splice(i, 1);
    }
  }
}

// ── Page dispatch ─────────────────────────────────────────────────────────────
// Defer to DOMContentLoaded so the full DOM is guaranteed to be available
// before any getElementById / querySelectorAll calls fire.

document.addEventListener('DOMContentLoaded', () => {
  switch (document.body.dataset.page) {
    case 'library': initLibrary(); break;
    case 'series':  initSeries();  break;
    case 'issue':   initIssue();   break;
  }
});

// ══════════════════════════════════════════════════════════════════════════════
//  LIBRARY PAGE
// ══════════════════════════════════════════════════════════════════════════════

// ── State ─────────────────────────────────────────────────────────────────────

let allLibrary  = [];           // raw /api/library response (cached)
// When allLibrary was last fetched (ms since epoch; 0 = treat as stale).
// Read states change elsewhere — the reader popup, other pages, bulk actions —
// and the Reading filter (reading_count / up_next_issue_id) depends on them,
// so the cache is re-fetched once it's older than LIBRARY_STALE_MS when the
// user navigates, returns to this tab, or comes back via Back/Forward.
let libraryFetchedAt = 0;
const LIBRARY_STALE_MS = 20000;
let filtersReady = false;       // filter dropdowns populated
let tabLibraryCache = {};       // custom tab id (string) -> /api/library?tab_id=… response

// Active filter state
let activeSurface   = 'home';   // home | series | singles | all
let activeStatus    = '';       // '' | unread | reading | read
let activeGenre     = '';
let activeFormat    = '';
let activeDecade    = '';
let activeYear      = '';
let activeRating    = '';
let activeBW        = '';       // '' | yes | no
let activeSort       = 'alpha'; // alpha | newest | recent | issues | pages
let activeSortDir    = 'asc';   // asc | desc — MENU_BAR_SPEC.md §2.1
let activeStars      = '';      // '' | 1-5 — personal star rating, MENU_BAR_SPEC.md §2.2
let activeFavorites  = false;   // MENU_BAR_SPEC.md §2.3
let activeFlaggedReview = false; // review-queue filter, mirrors §2.3's favourites filter
let activeGroupBy   = '';       // '' | year | genre | publisher | writer | format
let activeSearch    = '';

// 'fieldview'/'folderview' surfaces — transient, opened from a home strip's
// clickable heading (HOME_STRIPS_SPEC.md 5.2), not part of the persistent nav.
let viewField       = '';
let viewFieldValue  = '';
let viewFieldLabel  = '';   // BUG-015: display label for viewFieldValue when the raw value
                             // isn't human-readable (writer/artist Person.id) — '' when the
                             // value is already self-describing (genre/publisher/etc.)
let viewFolderPath  = '';

// BUG-015: mirrors admin.js's HS_FIELD_LABELS (admin.js) — duplicated rather
// than shared because index.html and admin.html load separate, non-module
// script sets. Keep both in sync if a field is ever added/renamed.
const FIELDVIEW_LABELS = {
  genre: 'Genre', publisher: 'Publisher', writer: 'Writer', artist: 'Artist',
  format: 'Format', decade: 'Decade', year: 'Year', rating: 'Rating', bw: 'Black & White',
  reading_queue: 'Reading Queue',
};

function fieldviewValueDisplay(field, value, label) {
  if (label) return label;                                        // writer/artist, when resolved
  if (field === 'decade') return `${value}s`;                      // "1990" -> "1990s"
  if (field === 'bw')     return value === 'yes' ? 'Yes' : 'No';
  if (field === 'writer' || field === 'artist') return `#${value}`; // unresolved id fallback
  return value;                                                    // genre/publisher/format/year/rating
}

let viewLibraryCache = {};      // cache key (see loadBrowse) -> /api/library response
let searchLibraryCache = {};    // query (lowercased) -> /api/library?q=… response (BUG-010:
                                 // server-scoped so issue_count reflects only matching issues,
                                 // not the whole series, unlike the old client-side aggregate filter)

// Folder View (Custom Tabs, view_mode='folder' — CUSTOM_TABS_SPEC.md §9)
let tabViewModes        = {};   // custom tab id (string) -> 'flat' | 'folder', from /nav/config
let tabBasisTypes       = {};   // custom tab id (string) -> 'folder' | 'favorites' | 'genre' | 'reading_queue' | 'writer' | 'publisher', from /nav/config
let tabNames            = {};   // custom tab id (string) -> tab.name, from /nav/config
let viewTabPath         = '';   // relative path within the active folder-view tab
let folderViewCache     = {};   // cache key `${tabId}:${path}` -> folder-contents response
let folderViewSearchActive = false;
let folderViewReturnPath   = '';   // path to restore when search is cleared

let viewMode = localStorage.getItem('cv_view_mode') || 'grid';

// Library-wide toggle (config.json, set from Admin > Library Appearance >
// Theme Selection) — whether cards show a second line for a distinct issue
// title. Fetched once in initLibrary(); defaults to off until that resolves.
let showIssueTitleOnCards = false;

// Which reader the Read button opens (Admin > Library Appearance > Reader).
// Comes with /nav/config, which needs no password; see launchReader().
let serverReaderChoice = 'web';

let currentPage = 1;
let pageSize    = parseInt(localStorage.getItem('cv_page_size') || '50', 10);

let seriesCurrentPage = 1;
let seriesPageData    = null; // full /series/{id} response, cached for client-side paging

// Series Detail page's own menu-bar state — parallel to the active* filter
// state above, not shared with it: the Series page filters/sorts/groups only
// this one series' own issue list (a different data shape from /library's
// series-aggregate objects), so it gets its own state rather than reusing
// the browse variables. See MENU_BAR_SPEC.md's Series Detail section.
let seriesActiveGenre         = '';
let seriesActiveFormat        = '';
let seriesActiveDecade        = '';
let seriesActiveYear          = '';
let seriesActiveRating        = '';
let seriesActiveBW            = '';   // '' | yes | no
let seriesActiveStars         = '';   // '' | 1-5
let seriesActiveFavorites     = false;
let seriesActiveFlaggedReview = false;
let seriesActiveSort          = 'number'; // number | alpha | newest | recent | pages
let seriesActiveSortDir       = 'asc';
let seriesActiveGroupBy       = '';   // '' | year | genre | publisher | writer | format

// Card size control (library view) — percent labels are presets, not literal
// scale factors; 50% matches the original fixed --card-min (160px) so the
// default look is unchanged until a user picks a different size. Options
// below 30% were removed — fixed-pixel card overlays (flag/read badges,
// select dot, progress pill) don't scale down and got squashed at 10-25%.
const CARD_SIZE_PX = {
  '30': '136px', '40': '148px', '50': '160px', '60': '172px',
  '70': '184px', '80': '196px', '90': '208px', '100': '220px',
};
// A value saved before the 10%/25%/75% options were removed no longer maps
// to anything — fall back to the default rather than leaving it unresolved.
const _savedCardSize = localStorage.getItem('cv_card_size');
let cardSize = CARD_SIZE_PX[_savedCardSize] ? _savedCardSize : '30';

// Card sizes below this get the simplified (compact) redesigned-card bezel —
// the full ornate frame doesn't read at the smaller presets. See style.css
// [data-card-tier="compact"].
const COMPACT_CARD_SIZES = new Set(['30', '40']);

function applyCardSize(size) {
  document.documentElement.style.setProperty('--card-min', CARD_SIZE_PX[size] || CARD_SIZE_PX['30']);
  document.documentElement.setAttribute('data-card-tier', COMPACT_CARD_SIZES.has(size) ? 'compact' : 'detailed');
}

// ── Init ──────────────────────────────────────────────────────────────────────

async function initLibrary() {
  try {
    bindSidebarToggle();
    bindSidebarNav();
    bindFilterEvents();
    bindSearchEvents();
    bindLibraryFreshness();
    try {
      const cfg = await apiFetch('/admin/config');
      showIssueTitleOnCards = !!cfg.show_issue_title_on_cards;
    } catch (_) { /* default off if config fetch fails */ }
    await loadCustomTabsNav();
    // Honour ?surface= so the back button from detail pages returns to the
    // right tab. replace:true (not fromPopstate) so switchSurface() still
    // annotates this very first history entry via replaceState — otherwise
    // bare `/` (or a `/?surface=…` URL reached via a real link, e.g. a
    // fieldview strip) is never distinguishable from "no surface was ever
    // recorded" (BUG-014).
    const st = parseSurfaceState(new URLSearchParams(location.search));
    if (st.status) activeStatus = st.status;
    await switchSurface(st.surface, {
      path: st.path, field: st.field, value: st.value, label: st.label, folder: st.folder,
      keepStatus: !!st.status, replace: true,
    });
  } catch (err) {
    console.error('initLibrary failed:', err);
    const homeStrips = document.getElementById('homeStrips');
    if (homeStrips) {
      homeStrips.innerHTML =
        '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
        `<p>Failed to initialise.<br><small>${err.message}</small></p>` +
        '<p><button onclick="loadHome()">Retry</button></p></div>';
    }
  }
}

// Re-fetch /library and redraw in place when the user returns to an already
// open All/Series/Singles view (tab switch, window focus, Back via bfcache)
// and the cache is stale — e.g. they just finished an issue in the reader
// popup and want the Reading filter to reflect it. Keeps the current page and
// filters. Other surfaces (custom tabs, field/folder views, search) are left
// alone here: they re-fetch on the next navigation via loadBrowse()'s own
// staleness check.
async function refreshDisplayedLibraryIfStale() {
  const inPlace = () =>
    ['all', 'series', 'singles'].includes(activeSurface) && !activeSearch && selectedIds.size === 0;
  if (!inPlace() || !allLibrary.length || Date.now() - libraryFetchedAt <= LIBRARY_STALE_MS) return;
  let fresh;
  try { fresh = await apiFetch('/library'); } catch (_) { return; }
  if (!inPlace()) return;   // user navigated / started selecting while the fetch ran
  allLibrary = fresh;
  libraryFetchedAt = Date.now();
  tabLibraryCache = {};
  viewLibraryCache = {};
  searchLibraryCache = {};
  _renderBrowsePage();
}

function bindLibraryFreshness() {
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') refreshDisplayedLibraryIfStale();
  });
  window.addEventListener('focus', refreshDisplayedLibraryIfStale);
  // Back/Forward restoring the page from bfcache skips a fresh load entirely.
  window.addEventListener('pageshow', e => { if (e.persisted) refreshDisplayedLibraryIfStale(); });
}

// ── Surface navigation ────────────────────────────────────────────────────────

// BUG-014 fix — single shared URL<->state parser, used by both initLibrary()
// (first load) and the popstate listener (Back/Forward). Two independent
// parsers drifting out of sync with each other is exactly how BUG-014
// happened, so there is deliberately only one now.
const VALID_SURFACES = ['home', 'series', 'singles', 'all', 'fieldview', 'folderview'];

function parseSurfaceState(params) {
  const reqSurface = params.get('surface') || 'home';
  const known = VALID_SURFACES.includes(reqSurface) || reqSurface.startsWith('tab-');
  return {
    surface: known ? reqSurface : 'home',
    path:    params.get('path')   || '',
    field:   params.get('field')  || '',
    value:   params.get('value')  || '',
    label:   params.get('label')  || '',
    folder:  params.get('folder') || '',
    status:  params.get('status') || '',
  };
}

// v2.6 Item 1 Phase B — app-wide sidebar, shared across index.html/
// series.html/issue.html (one shared script, see the DOMContentLoaded
// dispatch below). Delegated (rather than bound per-button) so the
// Libraries items injected later by loadCustomTabsNav() work without a
// second bind pass.
function bindSidebarToggle() {
  const btn = document.getElementById('sidebarToggleBtn');
  if (!btn) return;
  document.body.classList.toggle('sidebar-collapsed', localStorage.getItem('cv_sidebar_collapsed') === '1');
  btn.addEventListener('click', () => {
    const collapsed = document.body.classList.toggle('sidebar-collapsed');
    localStorage.setItem('cv_sidebar_collapsed', collapsed ? '1' : '0');
  });
}

// Only index.html (data-page="library") runs the SPA surface-switching
// machinery — series.html/issue.html aren't part of it, so a sidebar click
// there is a real page navigation back to the library page.
function bindSidebarNav() {
  const sidebar = document.getElementById('appSidebar');
  if (!sidebar) return;
  const onLibraryPage = document.body.dataset.page === 'library';

  sidebar.addEventListener('click', (e) => {
    const surfaceBtn = e.target.closest('[data-surface]');
    if (surfaceBtn) {
      if (onLibraryPage) switchSurface(surfaceBtn.dataset.surface);
      else location.href = `/?surface=${encodeURIComponent(surfaceBtn.dataset.surface)}`;
      return;
    }
    const tabBtn = e.target.closest('[data-tab-surface]');
    if (tabBtn) {
      if (onLibraryPage) switchSurface(tabBtn.dataset.tabSurface);
      else location.href = `/?surface=${encodeURIComponent(tabBtn.dataset.tabSurface)}`;
      return;
    }
    const statusBtn = e.target.closest('[data-quick-status]');
    if (statusBtn) {
      const status = statusBtn.dataset.quickStatus;
      if (onLibraryPage) {
        activeStatus = status;
        switchSurface('all', { keepStatus: true });
      } else {
        location.href = `/?surface=all&status=${encodeURIComponent(status)}`;
      }
    }
  });
}

function isBrowseSurface(surface) {
  return ['series', 'singles', 'all', 'fieldview', 'folderview'].includes(surface)
    || surface.startsWith('tab-');
}

function isFlatSurface(surface) {
  return surface === 'all' || surface.startsWith('tab-') || surface === 'fieldview' || surface === 'folderview';
}

// Custom Tabs (CUSTOM_TABS_SPEC.md) — admin-managed, folder-scoped tabs,
// surfaced in the sidebar's "Libraries" section (v2.6 Item 1 Phase B UI
// copy — CUSTOM_TABS_SPEC.md's own "Custom Tabs" terminology is unchanged
// internally), in created_at order. Runs on all three pages (library,
// series, issue) so the Libraries list is always populated. Expanded state
// is plain text, no marker — confirmed against the live Design canvas, not
// just the (slightly behind) handoff files. Collapsed rail shows a single-
// letter badge instead, "#" for a name starting with a digit.
function libraryBadgeChar(name) {
  const ch = (name || '').trim().charAt(0);
  return /[0-9]/.test(ch) ? '#' : (ch ? ch.toUpperCase() : '?');
}

async function loadCustomTabsNav() {
  try {
    const nav = await apiFetch('/nav/config');
    serverReaderChoice = nav.reader_choice;
    const container = document.getElementById('sidebarLibraries');
    if (!container) return;
    (nav.custom_tabs || []).forEach((tab) => {
      const btn = el('button', 'app-sidebar-item');
      btn.dataset.tabSurface = `tab-${tab.id}`;
      btn.setAttribute('aria-label', tab.name);
      btn.dataset.tooltip = `Open ${tab.name}`;
      btn.appendChild(el('span', 'app-sidebar-lib-badge', libraryBadgeChar(tab.name)));
      btn.appendChild(el('span', 'app-sidebar-item-label', tab.name));
      container.appendChild(btn);
      tabViewModes[String(tab.id)] = tab.view_mode || 'flat';
      tabBasisTypes[String(tab.id)] = tab.basis_type || 'folder';
      tabNames[String(tab.id)] = tab.name;
    });
    sizeSidebarToContent();
  } catch (_) {
    // Sidebar still works without a Libraries list if this fails; not fatal.
  }
}

// Expanded sidebar width fits its widest row (longest Libraries name
// included) instead of a fixed guess. Measured once after Libraries loads,
// synchronously (no await in between reads/writes) so toggling
// sidebar-collapsed off and back on to force labels visible for the
// measurement never actually paints — no flash. Clamped so one absurdly
// long custom-tab name can't blow the sidebar out to an unreasonable width.
function sizeSidebarToContent() {
  const sidebar = document.getElementById('appSidebar');
  if (!sidebar) return;
  const wasCollapsed = document.body.classList.contains('sidebar-collapsed');
  if (wasCollapsed) document.body.classList.remove('sidebar-collapsed');
  const prevInlineWidth = sidebar.style.width;
  sidebar.style.width = 'max-content';
  const measured = sidebar.getBoundingClientRect().width;
  sidebar.style.width = prevInlineWidth;
  if (wasCollapsed) document.body.classList.add('sidebar-collapsed');
  const clamped = Math.min(Math.max(Math.ceil(measured), 140), 320);
  document.documentElement.style.setProperty('--sidebar-w', clamped + 'px');
}

function isFolderViewTab(surface) {
  return surface.startsWith('tab-') && tabViewModes[surface.slice(4)] === 'folder';
}

function isFavoritesTab(surface) {
  return surface.startsWith('tab-') && tabBasisTypes[surface.slice(4)] === 'favorites';
}

function isGenreTab(surface) {
  return surface.startsWith('tab-') && tabBasisTypes[surface.slice(4)] === 'genre';
}

function isReadingQueueTab(surface) {
  return surface.startsWith('tab-') && tabBasisTypes[surface.slice(4)] === 'reading_queue';
}

function isWriterTab(surface) {
  return surface.startsWith('tab-') && tabBasisTypes[surface.slice(4)] === 'writer';
}

function isPublisherTab(surface) {
  return surface.startsWith('tab-') && tabBasisTypes[surface.slice(4)] === 'publisher';
}

// Menu bar controls (sort/rated/favourites) act on whichever surface is
// active — Flat View re-renders the cover grid, Folder View re-fetches/
// re-filters the current folder level (MENU_BAR_SPEC.md §3).
function renderActiveSurface() {
  if (isFolderViewTab(activeSurface)) {
    renderFolderView(activeSurface.slice(4), viewTabPath);
  } else {
    renderBrowse();
  }
}

// MENU_BAR_SPEC.md §2.1 — "# of Pages" is suppressed only in Folder View,
// where a folder card represents many issues with no single page_count to
// sort by. Series and Singles both use the same page_count already carried
// on their card payload (cover issue's page count — the only issue at all
// for Singles, so exact there; for Series it's the same field the All
// screen has always sorted on for series cards too).
function updateSortPagesOption(surface) {
  const opt = document.getElementById('sortPagesOpt');
  if (!opt) return;
  const suppress = isFolderViewTab(surface);
  opt.hidden = suppress;
  opt.disabled = suppress;
  if (suppress && activeSort === 'pages') {
    activeSort = 'alpha';
    const sel = document.getElementById('sortSelect');
    if (sel) sel.value = 'alpha';
  }
}

// Search copy unified with the All tab — Home's search bar searches the same
// flat library All does (see redirectHomeSearchToAll()), so it carries the
// same label. Surfaces not listed here (fieldview/folderview, custom tabs)
// keep the generic placeholder — out of this backlog item's scope.
const SEARCH_PLACEHOLDERS = { home: 'Search All', all: 'Search All', singles: 'Search Singles', series: 'Search Series' };

function updateSearchPlaceholder(surface) {
  const input = document.getElementById('searchInput');
  if (input) input.placeholder = SEARCH_PLACEHOLDERS[surface] || 'Search…';
}

// BUG-014 fix — builds the `/?surface=…` URL for a given surface + state,
// same convention pushFolderViewUrl() already uses for Folder View.
function buildSurfaceUrl(surface, { path = '', field = '', value = '', label = '', folder = '', status = '' } = {}) {
  let href = `/?surface=${encodeURIComponent(surface)}`;
  if (path)   href += `&path=${encodeURIComponent(path)}`;
  if (field)  href += `&field=${encodeURIComponent(field)}`;
  if (value)  href += `&value=${encodeURIComponent(value)}`;
  if (label)  href += `&label=${encodeURIComponent(label)}`;
  if (folder) href += `&folder=${encodeURIComponent(folder)}`;
  if (status) href += `&status=${encodeURIComponent(status)}`;
  return href;
}

function writeSurfaceUrl(surface, { replace = false, ...urlOpts } = {}) {
  const href = buildSurfaceUrl(surface, urlOpts);
  if (replace) history.replaceState(null, '', href);
  else         history.pushState(null, '', href);
}

async function switchSurface(surface, opts = {}) {
  const {
    fromPopstate = false, path = '', keepStatus = false,
    field = '', value = '', label = '', folder = '', search,
    replace = false,
  } = opts;
  exitSelectionMode();
  activeSurface = surface;
  // Read-status filtering only exists as the sidebar's "jump to All,
  // filtered" shortcut now (v2.6 Item 1 Phase B — no more per-surface
  // status-pill row) — any other way of reaching switchSurface() drops it,
  // so it never lingers invisibly on Series/Singles/a custom tab.
  if (!keepStatus) activeStatus = '';
  const isBrowse  = isBrowseSurface(surface);
  const folderTab = isFolderViewTab(surface);
  // BUG-014 fix — these three are now fully derived from THIS call, never
  // carried over from whatever surface was previously active, so popping
  // back into a fieldview/folderview never renders with stale filter state.
  viewField      = surface === 'fieldview'  ? field  : '';
  viewFieldValue = surface === 'fieldview'  ? value  : '';
  viewFieldLabel = surface === 'fieldview'  ? label  : '';
  viewFolderPath = surface === 'folderview' ? folder : '';

  // Update sidebar active state — primary items, Libraries items, and the
  // Unread/Reading/Read shortcuts (only ever "active" together with the
  // All surface, since that's the only surface they can filter).
  document.querySelectorAll('.app-sidebar-item[data-surface], .app-sidebar-item[data-tab-surface]').forEach(b => {
    const key = b.dataset.surface || b.dataset.tabSurface;
    b.classList.toggle('active', key === surface);
  });
  document.querySelectorAll('[data-quick-status]').forEach(b => {
    b.classList.toggle('active', surface === 'all' && b.dataset.quickStatus === activeStatus);
  });

  // Show/hide major views
  document.getElementById('homeView').hidden   = surface !== 'home';
  document.getElementById('browseView').hidden = !isBrowse || folderTab;
  document.getElementById('folderView').hidden = !folderTab;
  document.getElementById('searchWrap').hidden = !(isBrowse || surface === 'home');
  document.getElementById('menuBar').hidden    = !isBrowse;
  document.getElementById('groupBySelect').hidden = !isBrowse || folderTab;
  document.getElementById('browseFilters').hidden = !isBrowse;
  document.getElementById('browseCount').hidden   = !isBrowse;
  updateSearchPlaceholder(surface);
  updateSortPagesOption(surface);

  if (surface === 'home') {
    // Clear search when switching surface
    const input = document.getElementById('searchInput');
    if (input) { input.value = ''; activeSearch = ''; }
    document.getElementById('searchClear').style.display = 'none';
    if (!fromPopstate) writeSurfaceUrl(surface, { replace });
    await loadHome();
  } else if (folderTab) {
    const input = document.getElementById('searchInput');
    if (input) { input.value = ''; activeSearch = ''; }
    document.getElementById('searchClear').style.display = 'none';
    folderViewSearchActive = false;
    viewTabPath = path;
    const tabId = surface.slice(4);
    if (!fromPopstate) pushFolderViewUrl(surface, path, { replace });
    await renderFolderView(tabId, viewTabPath);
  } else if (isBrowse) {
    const input = document.getElementById('searchInput');
    const q = search || '';
    if (input) input.value = q;
    activeSearch = q;
    document.getElementById('searchClear').style.display = q ? 'block' : 'none';
    if (!fromPopstate) {
      writeSurfaceUrl(surface, {
        field: viewField, value: viewFieldValue, label: viewFieldLabel, folder: viewFolderPath,
        status: activeStatus, replace,
      });
    }
    await loadBrowse();
    // BUG-015 bonus (digib00age's call) — cosmetic, one-time-per-switch sync of the
    // Genre dropdown's displayed value when landing on a genre fieldview, so
    // it doesn't just show the placeholder while a genre is actually active.
    // Deliberately NOT touching activeGenre (see hasActiveFilters()/
    // clearAllFilters() comments) and deliberately done only here — once per
    // switchSurface() call, not on every _renderBrowsePage() re-render —
    // so a manual dropdown pick while already on a genre fieldview isn't
    // fought/reverted by a subsequent secondary-filter re-render. Runs after
    // loadBrowse() resolves so genreFilter's <option>s (populated by
    // populateFilterDropdowns(), awaited inside loadBrowse()) already exist.
    const genreSelect = document.getElementById('genreFilter');
    if (genreSelect) {
      const isGenreFieldview = surface === 'fieldview' && viewField === 'genre' && !!viewFieldValue;
      genreSelect.value = isGenreFieldview ? viewFieldValue : activeGenre;
      genreSelect.classList.toggle('active', isGenreFieldview || !!activeGenre);
    }
  }
}

window.addEventListener('popstate', () => {
  const st = parseSurfaceState(new URLSearchParams(location.search));
  if (st.status) activeStatus = st.status;
  switchSurface(st.surface, {
    fromPopstate: true, path: st.path, field: st.field, value: st.value, label: st.label,
    folder: st.folder, keepStatus: !!st.status,
  });
});

// Home's search bar has no list of its own to filter (it shows curated
// strips) — typing a query redirects to the All tab with that query already
// applied, since "Search All" is the label Home's search bar shows.
async function redirectHomeSearchToAll(q) {
  await switchSurface('all', { search: q });
}

// ══════════════════════════════════════════════════════════════════════════════
//  HOME SURFACE
// ══════════════════════════════════════════════════════════════════════════════

async function loadHome() {
  const homeStrips = document.getElementById('homeStrips');

  homeStrips.innerHTML = '<div class="loading-state">Loading…</div>';

  // 20-second timeout so the page never silently hangs.
  const ctrl    = new AbortController();
  const timerId = setTimeout(() => ctrl.abort(), 20000);

  try {
    const stripsData = await apiFetch('/home/strips', { signal: ctrl.signal });
    clearTimeout(timerId);

    homeStrips.innerHTML = '';
    for (const strip of stripsData.strips) {
      if (!strip.items || !strip.items.length) continue;
      homeStrips.appendChild(buildHomeStrip(strip));
    }
    if (!homeStrips.children.length) {
      homeStrips.innerHTML =
        '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt=""><p>No content yet.</p></div>';
    }
  } catch (err) {
    clearTimeout(timerId);
    const msg   = err.name === 'AbortError' ? 'Server took too long to respond.' : err.message;
    homeStrips.innerHTML =
      '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
      `<p>${msg}<br><button onclick="loadHome()">Retry</button></p></div>`;
  }
}

function stripViewAllHref(strip) {
  // Defaults (basis_type 'builtin') don't get a listing page in this round —
  // HOME_STRIPS_SPEC.md only requires this for admin-added field/folder strips.
  if (strip.basis_type === 'field') {
    // BUG-015: writer/artist strips carry a Person.id value — field_value_label
    // (resolved server-side, backend/routers/home.py) supplies the display name.
    const label = strip.field_value_label ? `&label=${encodeURIComponent(strip.field_value_label)}` : '';
    const valuePart = strip.field_name === 'reading_queue' ? '' : `&value=${encodeURIComponent(strip.field_value)}`;
    return `/?surface=fieldview&field=${encodeURIComponent(strip.field_name)}${valuePart}${label}`;
  }
  if (strip.basis_type === 'folder') {
    return `/?surface=folderview&folder=${encodeURIComponent(strip.folder_path)}`;
  }
  return null;
}

function buildHomeStrip(strip) {
  const section = el('div', 'home-strip');
  const viewAllHref = stripViewAllHref(strip);
  if (viewAllHref) {
    const heading = el('a', 'section-label section-label--link', strip.title);
    heading.href = viewAllHref;
    heading.dataset.tooltip = 'View the full filtered list';
    section.appendChild(heading);
  } else {
    section.appendChild(el('p', 'section-label', strip.title));
  }

  const track    = el('div', 'strip-track');
  const btnLeft  = el('button', 'strip-arrow strip-arrow--left');
  const btnRight = el('button', 'strip-arrow strip-arrow--right');
  btnLeft.innerHTML  = '&#8249;';  // ‹
  btnRight.innerHTML = '&#8250;';  // ›
  btnLeft.setAttribute('aria-label', 'Scroll left');
  btnRight.setAttribute('aria-label', 'Scroll right');
  btnLeft.dataset.tooltip  = 'Scroll left';
  btnRight.dataset.tooltip = 'Scroll right';

  const scrollArea = el('div', 'continue-strip');
  for (const item of strip.items) scrollArea.appendChild(buildStripCard(item));

  const STEP = 340;
  btnLeft.addEventListener('click',  () => scrollArea.scrollBy({ left: -STEP, behavior: 'smooth' }));
  btnRight.addEventListener('click', () => scrollArea.scrollBy({ left:  STEP, behavior: 'smooth' }));

  const syncArrows = () => {
    const { scrollLeft, clientWidth, scrollWidth } = scrollArea;
    btnLeft.classList.toggle('at-edge',  scrollLeft <= 1);
    btnRight.classList.toggle('at-edge', scrollLeft + clientWidth >= scrollWidth - 1);
  };
  scrollArea.addEventListener('scroll', syncArrows, { passive: true });
  // Sync after layout so clientWidth / scrollWidth are known
  requestAnimationFrame(syncArrows);

  track.append(btnLeft, scrollArea, btnRight);
  section.appendChild(track);
  return section;
}

function buildStripCard(item) {
  const isSingle = item.format_group === 'Singles';
  const href = `/issue/${item.id}`;

  const state = item.read_status === 'read'    ? 'state-read'
              : item.read_status === 'reading'  ? 'state-part-read'
              : 'state-unread';

  const card = el('a', `cover-card cover-card--redesign strip-card ${state}${item.favorites ? ' is-favorite' : ''}${item.flagged_for_review ? ' is-flagged-review' : ''}${item.queued_for_reading ? ' is-queued-reading' : ''}`);
  card.href  = href;
  card.title = item.series;
  // No makeSelectable()/select-dot here, deliberately — Home Strips have
  // never had multi-select, and this round only extends the visual design,
  // not selection behaviour.

  const wrap = el('div', 'cover-img-wrap');
  const img  = el('img');
  img.src     = item.cover_path;
  img.alt     = item.series;
  img.loading = 'lazy';
  img.onerror = () => { wrap.innerHTML = '<div class="cover-placeholder">📖</div>'; };
  wrap.appendChild(img);
  if (item.flagged_for_review) wrap.appendChild(buildFlagBadge());
  if (state === 'state-read') wrap.appendChild(buildReadBadge());

  // Part-read/read progress pill — same math as before, new track/fill visual.
  if (state === 'state-part-read' && item.page_count > 0) {
    const pct = Math.min(100, Math.round((item.current_page / item.page_count) * 100));
    const track = el('div', 'card-progress-track');
    const fill  = el('div', 'card-progress-fill');
    fill.style.width = `${pct}%`;
    track.appendChild(fill);
    wrap.appendChild(track);
  }

  const info = el('div', 'cover-info');
  info.appendChild(el('div', 'cover-title', item.series));
  if (showIssueTitleOnCards) {
    const issueTitle = distinctIssueTitle(item);
    if (issueTitle) info.appendChild(el('div', 'cover-issue-title', issueTitle));
  }

  const genreRibbon = buildGenreRibbon(item.genres);
  const ratingRow    = item.personal_rating > 0 ? buildRatingRow(item.personal_rating) : null;

  const yearRow = el('div', 'cover-meta-row');
  if (item.year) yearRow.appendChild(el('div', 'cover-year', String(item.year)));
  if (genreRibbon) yearRow.appendChild(genreRibbon);
  if (yearRow.children.length) info.appendChild(yearRow);

  const countRow = el('div', 'cover-meta-row');
  if (isSingle) {
    if (item.page_count) countRow.appendChild(el('div', 'cover-count', `${item.page_count} pages`));
  } else {
    if (item.number) countRow.appendChild(el('div', 'cover-count', `#${item.number}`));
  }
  if (ratingRow) countRow.appendChild(ratingRow);
  if (countRow.children.length) info.appendChild(countRow);

  card.append(wrap, info);
  return card;
}

// ══════════════════════════════════════════════════════════════════════════════
//  BROWSE SURFACES (Series / Singles / All)
// ══════════════════════════════════════════════════════════════════════════════

async function loadBrowse() {
  const grid = document.getElementById('coverGrid');

  // Stale cache (see LIBRARY_STALE_MS): drop it and every pool derived from it
  // so the normal "not cached yet" paths below re-fetch fresh read states.
  if (allLibrary.length && Date.now() - libraryFetchedAt > LIBRARY_STALE_MS) {
    allLibrary = [];
    tabLibraryCache = {};
    viewLibraryCache = {};
    searchLibraryCache = {};
  }

  if (!allLibrary.length) {
    // Fetched regardless of surface — filter dropdown options (populated
    // below) are global across the whole library, same as the existing
    // Series/Singles/All surfaces.
    grid.innerHTML = '<div class="loading-state">Loading…</div>';
    try {
      allLibrary = await apiFetch('/library');
      libraryFetchedAt = Date.now();
    } catch (err) {
      grid.innerHTML =
        '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
        '<p>Could not reach the server. Is it running?</p></div>';
      return;
    }
  }

  if (!filtersReady) {
    await populateFilterDropdowns();
    filtersReady = true;
  }

  if (activeSurface.startsWith('tab-')) {
    const tabId = activeSurface.slice(4);
    if (!tabLibraryCache[tabId]) {
      grid.innerHTML = '<div class="loading-state">Loading…</div>';
      try {
        tabLibraryCache[tabId] = await apiFetch(`/library?tab_id=${tabId}`);
      } catch (err) {
        grid.innerHTML =
          '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
          '<p>This tab is no longer available.</p></div>';
        return;
      }
    }
  } else if (activeSurface === 'fieldview' || activeSurface === 'folderview') {
    const cacheKey = activeSurface === 'fieldview' ? `field:${viewField}:${viewFieldValue}` : `folder:${viewFolderPath}`;
    if (!viewLibraryCache[cacheKey]) {
      grid.innerHTML = '<div class="loading-state">Loading…</div>';
      const qs = activeSurface === 'fieldview'
        ? `field=${encodeURIComponent(viewField)}&value=${encodeURIComponent(viewFieldValue)}`
        : `folder_path=${encodeURIComponent(viewFolderPath)}`;
      try {
        viewLibraryCache[cacheKey] = await apiFetch(`/library?${qs}`);
      } catch (err) {
        grid.innerHTML =
          '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
          '<p>This view is no longer available.</p></div>';
        return;
      }
    }
  }

  renderBrowse();
}

// ── Filter dropdown population ────────────────────────────────────────────────

async function populateFilterDropdowns() {
  // Derive from allLibrary where possible
  const addOpts = (selId, values, labelFn) => {
    const sel = document.getElementById(selId);
    for (const v of values) {
      const o = document.createElement('option');
      o.value = v; o.textContent = labelFn ? labelFn(v) : v;
      sel.appendChild(o);
    }
  };

  const genres     = [...new Set(allLibrary.flatMap(s => s.genres  || []))].sort();
  const years      = [...new Set(allLibrary.map(s => s.year).filter(Boolean))].sort((a,b) => b-a);
  const decades    = [...new Set(years.map(y => Math.floor(y/10)*10))].sort((a,b) => b-a);
  const formats    = [...new Set(allLibrary.flatMap(s => s.formats  || []))].sort();
  const ratings    = [...new Set(allLibrary.flatMap(s => s.age_ratings || []))].sort();

  addOpts('genreFilter',     genres,     null);
  addOpts('yearFilter',      years,      null);
  addOpts('decadeFilter',    decades,    d => `${d}s`);
  addOpts('formatFilter',    formats,    null);
  addOpts('ratingFilter',    ratings,    null);
}

// ── Filter + sort + render ────────────────────────────────────────────────────

function getFilteredLibrary() {
  let pool;
  let needsLocalSearchFilter = false;

  if (activeSurface.startsWith('tab-')) {
    // Custom tab — already folder-scoped server-side; flat like 'all' (no
    // format_group split), per CUSTOM_TABS_SPEC.md 5.3.
    pool = tabLibraryCache[activeSurface.slice(4)] || [];
    needsLocalSearchFilter = true;
  } else if (activeSurface === 'fieldview' || activeSurface === 'folderview') {
    // Home strip "view all" — already field/folder-scoped server-side,
    // flat like 'all', per HOME_STRIPS_SPEC.md 5.2.
    const cacheKey = activeSurface === 'fieldview' ? `field:${viewField}:${viewFieldValue}` : `folder:${viewFolderPath}`;
    pool = viewLibraryCache[cacheKey] || [];
    needsLocalSearchFilter = true;
  } else if (activeSearch) {
    // BUG-010: server-scoped search (GET /library?q=) — issue_count on each
    // series here already reflects only the matching issues, not the whole
    // series, unlike the old client-side aggregate substring filter below.
    pool = searchLibraryCache[activeSearch] || [];
    if (activeSurface === 'series')  pool = pool.filter(s => s.format_group === 'Series');
    if (activeSurface === 'singles') pool = pool.filter(s => s.format_group === 'Singles');
  } else {
    pool = allLibrary;
    if (activeSurface === 'series')  pool = pool.filter(s => s.format_group === 'Series');
    if (activeSurface === 'singles') pool = pool.filter(s => s.format_group === 'Singles');
    // 'all' = both
  }

  // Inline search — only for surfaces not already server-scoped above
  // (custom tabs / fieldview / folderview don't have a search-aware backend
  // call wired up here, so they keep the old aggregate substring filter).
  if (activeSearch && needsLocalSearchFilter) {
    const q = activeSearch.toLowerCase();
    pool = pool.filter(s =>
      s.series.toLowerCase().includes(q) ||
      (s.publisher || '').toLowerCase().includes(q) ||
      (s.genres || []).some(g => g.toLowerCase().includes(q)) ||
      (s.writers || []).some(w => w.toLowerCase().includes(q))
    );
  }

  // Status
  // Unread / Reading / Read membership is decided once, server-side
  // (backend/series_order.py series_status_flags, returned on every
  // GET /library card as match_unread / match_reading / match_read) — the
  // Flutter app filters on the same flags, so the two can't drift apart.
  // Reading = part-read, OR a finished issue with an unread one after it.
  if (activeStatus === 'unread')  pool = pool.filter(s => s.match_unread);
  if (activeStatus === 'reading') pool = pool.filter(s => s.match_reading);
  if (activeStatus === 'read')    pool = pool.filter(s => s.match_read);

  // Dropdowns
  if (activeGenre)     pool = pool.filter(s => (s.genres     || []).includes(activeGenre));
  if (activeFormat)    pool = pool.filter(s => (s.formats    || []).includes(activeFormat));
  if (activeRating)    pool = pool.filter(s => (s.age_ratings|| []).includes(activeRating));
  if (activeDecade)    pool = pool.filter(s => s.year && Math.floor(s.year/10)*10 === parseInt(activeDecade));
  if (activeYear)      pool = pool.filter(s => String(s.year) === String(activeYear));
  if (activeBW === 'yes') pool = pool.filter(s => s.has_bw);
  if (activeBW === 'no')  pool = pool.filter(s => !s.has_bw);

  // Menu bar — star rating + favourites (MENU_BAR_SPEC.md §2.2, §2.3)
  if (activeStars)     pool = pool.filter(s => String(s.personal_rating || '') === activeStars);
  if (activeFavorites) pool = pool.filter(s => !!s.favorites);
  if (activeFlaggedReview) pool = pool.filter(s => !!s.flagged_for_review);

  pool = [...pool].sort(sortComparator);
  return pool;
}

// Ignores a leading quote and a leading The/A/An article, matching the
// backend's title_sort_key() — 'A Dream' sorts under 'D', not 'A'.
function titleSortKey(str) {
  return (str || '').replace(/^['"]/, '').replace(/^(the|a|an)\s+/i, '').toLowerCase();
}

// MENU_BAR_SPEC.md §2.1 — unified sort dropdown + ascend/descend toggle.
// 'newest' = latest publication date (year + month) of any issue in the series;
// 'recent' = latest date_added of any issue in the series. Both are series-level
// maxima computed by GET /library, not the cover issue's own values. Folder
// View's direct file cards are single issues (no latest_* fields), so those keys
// fall back to the issue's own year/month/date_added.
function dateAddedKey(iso) {
  const t = iso ? Date.parse(iso) : NaN;
  return Number.isNaN(t) ? 0 : t;
}

const SORT_KEY_FNS = {
  alpha:  s => titleSortKey(s.series),
  newest: s => ((s.latest_year ?? s.year) || 0) * 100 + ((s.latest_month ?? s.month) || 0),
  recent: s => dateAddedKey(s.date_added),
  issues: s => s.issue_count || 0,
  pages:  s => s.page_count  || 0,
};

function sortComparator(a, b) {
  const keyFn = SORT_KEY_FNS[activeSort] || SORT_KEY_FNS.alpha;
  const ka = keyFn(a), kb = keyFn(b);
  let cmp = typeof ka === 'string' ? ka.localeCompare(kb) : ka - kb;
  if (cmp !== 0) return activeSortDir === 'desc' ? -cmp : cmp;
  // Tie (e.g. a bulk scan stamped many series in the same instant): fall back
  // to A–Z in both directions so the order stays stable.
  return titleSortKey(a.series).localeCompare(titleSortKey(b.series));
}

// BUG-015: deliberately blind to viewField/viewFieldValue (fieldview scoping)
// — see clearAllFilters()'s matching comment for why.
function hasActiveFilters() {
  return activeSearch || activeStatus || activeGenre ||
    activeFormat || activeDecade ||
    activeYear || activeRating || activeBW || activeStars || activeFavorites || activeFlaggedReview;
}

function clearAllFilters() {
  // BUG-015: deliberately does NOT touch viewField/viewFieldValue. Blanking
  // them here without also changing activeSurface would make
  // getFilteredLibrary() look up viewLibraryCache['field::'] — undefined —
  // and render an empty grid, not an unfiltered one. Leaving a fieldview
  // requires a real navigation; see the fieldview banner's own "Clear
  // filter" link (renderFieldviewBanner()) for that path. This function
  // still correctly clears a secondary dropdown filter (e.g. Format) layered
  // on top of a fieldview while leaving the fieldview scoping itself intact
  // — that's deliberate, not an oversight.
  activeStatus = activeGenre =
    activeFormat = activeDecade = activeYear = activeRating = activeBW = activeSearch = activeStars = '';
  activeFavorites = false;
  activeFlaggedReview = false;

  ['genreFilter',
   'formatFilter','decadeFilter','yearFilter','ratingFilter','bwFilter','starRatingFilter'].forEach(id => {
    const el_ = document.getElementById(id);
    if (el_) { el_.value = ''; el_.classList.remove('active'); }
  });

  const favBtn = document.getElementById('favFilterBtn');
  if (favBtn) favBtn.classList.remove('active');

  const flagReviewBtn = document.getElementById('flagReviewFilterBtn');
  if (flagReviewBtn) flagReviewBtn.classList.remove('active');

  document.querySelectorAll('[data-quick-status]').forEach(b => b.classList.remove('active'));

  const input = document.getElementById('searchInput');
  if (input) { input.value = ''; }
  document.getElementById('searchClear').style.display = 'none';
}

function renderBrowse() {
  currentPage = 1;
  _renderBrowsePage();
}

// Dropdown filters that can stack in the browse filter bar — each paired
// with a getter/clearer for the module-level variable it drives, so a
// chip's clear can reset just that one filter without touching any other
// (fixes the stacked-filter "Clear Filter" ambiguity — see DECISIONS.md).
// Note: genreFilter's own .value can be cosmetically synced to a genre
// fieldview's viewFieldValue (switchSurface()'s BUG-015-bonus sync) without
// activeGenre itself being set — get() (not sel.value) is what decides
// whether a dropdown chip renders, so that sync never produces a duplicate
// "Genre: …" chip alongside the fieldview one.
const FILTER_CHIP_SELECTS = [
  { id: 'genreFilter',      get: () => activeGenre,  clear: () => { activeGenre  = ''; } },
  { id: 'formatFilter',     get: () => activeFormat, clear: () => { activeFormat = ''; } },
  { id: 'decadeFilter',     get: () => activeDecade, clear: () => { activeDecade = ''; } },
  { id: 'yearFilter',       get: () => activeYear,   clear: () => { activeYear   = ''; } },
  { id: 'ratingFilter',     get: () => activeRating, clear: () => { activeRating = ''; } },
  { id: 'bwFilter',         get: () => activeBW,     clear: () => { activeBW     = ''; } },
  { id: 'starRatingFilter', get: () => activeStars,  clear: () => { activeStars  = ''; } },
];

// One labeled chip per active filter — the fieldview scope (genre tags /
// writer+artist credit links / admin home-strip "view all" links) and/or
// each active dropdown filter — each with its own scoped clear, replacing
// the old renderFieldviewBanner() + generic multi-filter Clear pill (which
// could show two differently-scoped "Clear Filter" buttons at once, only
// one of them ever labeled). Called from _renderBrowsePage() and Folder
// View's render pass so it stays correct when filters are layered on top
// via renderActiveSurface(), and gets cleanup-on-navigate-away for free —
// every render hides the fieldview chip once activeSurface isn't
// 'fieldview'. The fieldview chip's clear is a real switchSurface('all')
// call (not a page reload) — see DECISIONS.md for why that's safe here.
function renderActiveFilterChips() {
  const container   = document.getElementById('activeFilterChips');
  const clearAllBtn = document.getElementById('filterClearAll');
  if (!container || !clearAllBtn) return;
  container.innerHTML = '';

  const isFieldview = activeSurface === 'fieldview' && viewField &&
    (viewFieldValue || viewField === 'reading_queue');

  const addChip = (label, onClear) => {
    const chip = el('span', 'filter-chip');
    chip.appendChild(document.createTextNode(label));
    const clearBtn = el('button', 'filter-chip-clear', '×');
    clearBtn.type = 'button';
    clearBtn.setAttribute('aria-label', `Clear ${label} filter`);
    clearBtn.addEventListener('click', onClear);
    chip.appendChild(clearBtn);
    container.appendChild(chip);
  };

  if (isFieldview) {
    const fieldLabel = FIELDVIEW_LABELS[viewField] || viewField;
    const label = viewField === 'reading_queue'
      ? fieldLabel
      : `${fieldLabel}: ${fieldviewValueDisplay(viewField, viewFieldValue, viewFieldLabel)}`;
    addChip(label, () => switchSurface('all'));
  }

  FILTER_CHIP_SELECTS.forEach(({ id, get, clear }) => {
    if (!get()) return;
    const sel = document.getElementById(id);
    if (!sel) return;
    const labelPrefix = sel.options[0] ? sel.options[0].textContent : id;
    const valueText    = sel.options[sel.selectedIndex] ? sel.options[sel.selectedIndex].textContent : sel.value;
    addChip(`${labelPrefix}: ${valueText}`, () => {
      clear();
      sel.value = '';
      sel.classList.remove('active');
      renderActiveSurface();
    });
  });

  clearAllBtn.hidden = !(isFieldview || hasActiveFilters());
}

// Driven by the "Clear All Filters" button — resets every dropdown filter
// and, if a fieldview scope is active, actually leaves it via
// switchSurface('all') so the grid re-fetches the right (unfiltered) pool
// rather than just blanking viewField in place (see switchSurface()'s
// viewField handling / BUG-015).
function clearAllFiltersAndFieldview() {
  clearAllFilters();
  if (activeSurface === 'fieldview') {
    switchSurface('all');
  } else {
    renderActiveSurface();
  }
}

function _renderBrowsePage() {
  exitSelectionMode();
  const grid    = document.getElementById('coverGrid');
  const countEl = document.getElementById('browseCount');
  const pagEl   = document.getElementById('pagination');

  const filtered   = getFilteredLibrary();
  const totalPages = Math.max(1, Math.ceil(filtered.length / pageSize));
  currentPage      = Math.min(currentPage, totalPages);

  // All surface (and custom tabs / strip "view all" pages, flat like All)
  // show grand total of individual comics (spec 20.1 / 20.3). Series and
  // Singles show card count.
  const flat = isFlatSurface(activeSurface);
  const displayCount = flat
    ? filtered.reduce((sum, s) => sum + (s.issue_count || 1), 0)
    : filtered.length;
  const countSuffix = { series: 'Series', singles: 'Titles', all: 'Titles' };
  const suffix = flat ? 'Titles' : (countSuffix[activeSurface] || '');
  countEl.textContent = suffix
    ? `${displayCount.toLocaleString()} ${suffix}`
    : displayCount.toLocaleString();
  renderActiveFilterChips();

  grid.innerHTML = '';

  if (!filtered.length) {
    // CUSTOM_TABS_SPEC.md §10.6/§10.9/§10.10/§10.11/§10.12 — a Favourites,
    // Genre, Reading Queue, Publisher, or Writer tab with nothing in it yet
    // reads as broken with the generic filters message; give each its own.
    const emptyMsg = isFavoritesTab(activeSurface)
      ? 'No favourites yet — star some issues to see them here.'
      : isGenreTab(activeSurface)
        ? `No comics tagged "${tabNames[activeSurface.slice(4)]}" yet.`
        : isReadingQueueTab(activeSurface)
          ? 'No comics queued yet — use Queue Reading to add some.'
          : isPublisherTab(activeSurface)
            ? `No comics from "${tabNames[activeSurface.slice(4)]}" yet.`
            : isWriterTab(activeSurface)
              ? `No comics by "${tabNames[activeSurface.slice(4)]}" yet.`
              : 'No matching titles found';
    grid.innerHTML =
      '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
      `<p>${emptyMsg}</p></div>`;
    if (pagEl) pagEl.innerHTML = '';
    return;
  }

  // Slice to current page
  const start     = (currentPage - 1) * pageSize;
  const pageItems = filtered.slice(start, start + pageSize);

  // Group-by
  if (activeGroupBy && activeGroupBy !== '') {
    renderGrouped(grid, pageItems);
  } else {
    const frag = document.createDocumentFragment();
    for (const s of pageItems) frag.appendChild(buildCoverCard(s));
    grid.appendChild(frag);
  }

  if (pagEl) renderPagination(pagEl, totalPages);
}

function pageWindow(current, total) {
  if (total <= 7) return Array.from({ length: total }, (_, i) => i + 1);
  const pages = new Set([1, total]);
  for (let i = Math.max(1, current - 2); i <= Math.min(total, current + 2); i++) pages.add(i);
  return [...pages].sort((a, b) => a - b);
}

function renderPagination(container, totalPages) {
  renderPaginationControls(container, currentPage, totalPages, page => {
    currentPage = page;
    _renderBrowsePage();
    window.scrollTo({ top: 0, behavior: 'smooth' });
  });
}

// Shared by Browse (All/Series/Singles) and the Series detail issue list —
// same look and paging behaviour everywhere pagination appears.
function renderPaginationControls(container, current, totalPages, onPageChange) {
  container.innerHTML = '';
  if (totalPages <= 1) return;

  const makeBtn = (label, page, isCurrent, disabled) => {
    const btn = el('button', 'page-btn' + (isCurrent ? ' page-btn--current' : ''), label);
    if (disabled) btn.disabled = true;
    else btn.addEventListener('click', () => onPageChange(page));
    return btn;
  };

  container.appendChild(makeBtn('‹', current - 1, false, current === 1));

  let prev = null;
  for (const p of pageWindow(current, totalPages)) {
    if (prev !== null && p - prev > 1) container.appendChild(el('span', 'page-ellipsis', '…'));
    container.appendChild(makeBtn(String(p), p, p === current, false));
    prev = p;
  }

  container.appendChild(makeBtn('›', current + 1, false, current === totalPages));
}

function renderGrouped(grid, items) {
  const groups = new Map();
  for (const s of items) {
    let key = '';
    if (activeGroupBy === 'year')      key = String(s.year || 'Unknown');
    if (activeGroupBy === 'publisher') key = s.publisher || 'Unknown';
    if (activeGroupBy === 'genre')     key = (s.genres && s.genres[0]) || 'Unknown';
    if (activeGroupBy === 'writer')    key = (s.writers && s.writers[0]) || 'Unknown';
    if (activeGroupBy === 'format')    key = (s.formats && s.formats[0]) || 'Unknown';
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(s);
  }

  for (const [groupName, groupItems] of groups) {
    const heading = el('div', 'group-heading', groupName);
    heading.style.gridColumn = '1 / -1';
    grid.appendChild(heading);
    for (const s of groupItems) grid.appendChild(buildCoverCard(s));
  }
}

// ── Card builder ──────────────────────────────────────────────────────────────

function seriesReadState(s) {
  if (s.read_count === s.issue_count) return 'state-read';
  if (s.read_count > 0 || s.reading_count > 0) return 'state-part-read';
  return 'state-unread';
}

function buildCoverCard(s) {
  const isSingle = s.format_group === 'Singles';
  // BUG-034: a Reading Queue card for a series that's only partially queued
  // (backend/routers/library.py's get_library() sets link_as_issue when a
  // series' queued issues don't cover the whole series) links straight to
  // that issue instead of the series page — the series page always shows
  // the whole series, queued or not, so routing through it would silently
  // re-expand to issues that were never queued.
  const linksToIssue = isSingle || !!s.link_as_issue;
  // BUG-010: a series card reached via a fieldview filter (e.g. a Writer
  // credit link) or an active search should carry that filter into the
  // series page, so it lists only the matching issues instead of the whole
  // series.
  const fieldQs  = activeSurface === 'fieldview' && viewField && viewFieldValue
    ? `field=${encodeURIComponent(viewField)}&value=${encodeURIComponent(viewFieldValue)}`
    : '';
  const searchQs = !fieldQs && activeSearch ? `q=${encodeURIComponent(activeSearch)}` : '';
  const qs       = [fieldQs, searchQs].filter(Boolean).join('&');
  const suffix   = qs ? `?${qs}` : '';
  const href     = linksToIssue
    ? `/issue/${s.series_anchor_id}${suffix}`
    : `/series/${s.series_anchor_id}${suffix}`;
  const state    = seriesReadState(s);

  const card = el('a', `cover-card cover-card--redesign ${state}${s.favorites ? ' is-favorite' : ''}${s.flagged_for_review ? ' is-flagged-review' : ''}${s.queued_for_reading ? ' is-queued-reading' : ''}`);
  card.href  = href;

  // Multi-select: Singles cards (and link_as_issue partial-queue cards)
  // select their one underlying issue directly; Series-aggregate cards
  // select the whole series (DECISIONS.md 2026-06-23 scope correction —
  // previously series-aggregate cards were navigation-only).
  const selectKind = linksToIssue ? 'issue' : 'series';
  makeSelectable(card, s.series_anchor_id, selectKind);

  const wrap = el('div', 'cover-img-wrap');
  const img  = el('img');
  img.src     = s.cover_path;
  img.alt     = s.series;
  img.loading = 'lazy';
  img.onerror = () => { wrap.innerHTML = '<div class="cover-placeholder">📖</div>'; };
  wrap.appendChild(img);
  wrap.appendChild(buildSelectDot(s.series_anchor_id, selectKind));
  if (s.flagged_for_review) wrap.appendChild(buildFlagBadge());
  if (state === 'state-read') wrap.appendChild(buildReadBadge());

  // Unread-count pill dropped in favour of the read-state badge above.

  // Part-read/read progress bar — a floating pill overlay inset from the
  // cover edges (clear of the select-dot/flag-badge corners below), not a
  // flush full-width line. Singles cards use real page-level progress
  // (current_page/page_count) — read_count/issue_count can only ever be 0%
  // or 100% for a single issue. Series cards keep the issue-count aggregate.
  let pct;
  if (linksToIssue && s.page_count > 0) {
    pct = Math.min(100, Math.round((s.current_page / s.page_count) * 100));
  } else {
    pct = Math.round((s.read_count / s.issue_count) * 100);
  }
  if (state === 'state-part-read') {
    const track = el('div', 'card-progress-track');
    const fill  = el('div', 'card-progress-fill');
    fill.style.width = `${pct}%`;
    track.appendChild(fill);
    wrap.appendChild(track);
  }

  const info = el('div', 'cover-info');
  info.appendChild(el('div', 'cover-title', s.series));
  if (showIssueTitleOnCards && linksToIssue) {
    // Series-aggregate cards (linksToIssue === false) cover many issues —
    // there's no single issue title to attribute, so they're left as-is.
    const issueTitle = distinctIssueTitle(s);
    if (issueTitle) info.appendChild(el('div', 'cover-issue-title', issueTitle));
  }

  // Genre ribbon + rating stars, moved off the cover image into the info
  // block — each paired onto its own row (year/ribbon, count/stars) rather
  // than a single side column, so the ribbon's row doesn't shift depending
  // on whether a rating row exists below it (2026-07-15 fine-tune).
  const genreRibbon = buildGenreRibbon(s.genres);
  const ratingRow   = s.personal_rating > 0 ? buildRatingRow(s.personal_rating) : null;

  // Grid info — spec 20.5: Title, Year, # issues (series) / page count (singles)
  const yearRow = el('div', 'cover-meta-row');
  if (s.year) yearRow.appendChild(el('div', 'cover-year', String(s.year)));
  if (genreRibbon) yearRow.appendChild(genreRibbon);
  if (yearRow.children.length) info.appendChild(yearRow);

  const countRow = el('div', 'cover-meta-row cover-count-row');
  if (isSingle) {
    if (s.page_count) countRow.appendChild(el('div', 'cover-count', `${s.page_count} pages`));
  } else if (s.link_as_issue) {
    // BUG-034: a partial-queue card is one real issue out of a bigger
    // series — show its issue number (like the Home strip's issue cards),
    // not a misleading "1 issue" aggregate count.
    if (s.number) countRow.appendChild(el('div', 'cover-count', `#${s.number}`));
  } else {
    countRow.appendChild(el('div', 'cover-count',
      `${s.issue_count} issue${s.issue_count !== 1 ? 's' : ''}`
    ));
  }
  if (ratingRow) countRow.appendChild(ratingRow);
  info.appendChild(countRow);

  // List-view extras — hidden in grid mode via CSS (spec 20.5)
  const listMeta = el('div', 'list-meta');
  if (s.genres && s.genres.length) {
    // Each genre is its own link into the fieldview genre filter (same
    // pattern as the Series/Issue Detail genre tags). The card itself is an
    // <a>, so guard clicks with stopPropagation like buildSelectDot does —
    // otherwise the row's own navigation would also fire.
    const genreRow = el('div', 'list-genres');
    s.genres.forEach((g, i) => {
      if (i > 0) genreRow.appendChild(document.createTextNode(' · '));
      const tag = el('a', 'list-genre-tag', g);
      tag.href = `/?surface=fieldview&field=genre&value=${encodeURIComponent(g)}`;
      tag.addEventListener('click', (e) => e.stopPropagation());
      genreRow.appendChild(tag);
    });
    listMeta.appendChild(genreRow);
  }
  const metaParts = [s.publisher, s.writers && s.writers[0]].filter(Boolean);
  if (metaParts.length) listMeta.appendChild(el('div', 'list-pub-writer', metaParts.join(' · ')));
  if (s.summary)        listMeta.appendChild(el('div', 'list-summary', s.summary));
  // List view shows "X% Read" text instead of the grid progress bar
  // (uses the same pct computed above — page-based for Singles/link_as_issue
  // cards, issue-count-based for series — so it always matches the bar)
  if (state === 'state-part-read') {
    listMeta.appendChild(el('div', 'list-progress-text', `${pct}% Read`));
  }
  // List view's own rating stars — the grid's ratingRow (in countRow above)
  // stays CSS-hidden in list view; this is a separate instance so it can sit
  // on its own last row, after the summary, instead.
  if (s.personal_rating > 0) {
    const listRating = buildRatingRow(s.personal_rating);
    listRating.classList.add('list-rating-row');
    listMeta.appendChild(listRating);
  }
  info.appendChild(listMeta);

  card.append(wrap, info);
  return card;
}

// ── Search (inline) ───────────────────────────────────────────────────────────

function bindSearchEvents() {
  const input    = document.getElementById('searchInput');
  const clearBtn = document.getElementById('searchClear');
  if (!input) return;

  const doSearch = debounce(async q => {
    if (activeSurface === 'home') {
      if (q) redirectHomeSearchToAll(q);
      return;
    }
    if (isFolderViewTab(activeSurface)) {
      const tabId = activeSurface.slice(4);
      if (q) startFolderViewSearch(tabId, q);
      else clearFolderViewSearch(tabId);
      return;
    }
    // BUG-010: scope search server-side (GET /library?q=) so a series with
    // only one matching issue out of many shows issue_count=1, not the whole
    // series — rather than the old client-side aggregate substring match.
    if (q && !searchLibraryCache[q]) {
      try {
        searchLibraryCache[q] = await apiFetch(`/library?q=${encodeURIComponent(q)}`);
      } catch (_) {
        searchLibraryCache[q] = [];
      }
    }
    activeSearch = q;
    renderBrowse();
  }, 260);

  input.addEventListener('input', e => {
    const q = e.target.value.trim();
    clearBtn.style.display = q ? 'block' : 'none';
    doSearch(q);
  });

  clearBtn.addEventListener('click', () => {
    input.value            = '';
    clearBtn.style.display = 'none';
    if (isFolderViewTab(activeSurface)) {
      clearFolderViewSearch(activeSurface.slice(4));
      return;
    }
    activeSearch = '';
    input.focus();
    renderBrowse();
  });
}

// ── Filter events ─────────────────────────────────────────────────────────────

function bindFilterEvents() {
  // Status is no longer a per-surface filter-bar control — it's the
  // sidebar's Unread/Reading/Read shortcut now (bindSidebarNav()), which
  // always targets the All surface. Nothing to bind here for it.

  // Dropdown helpers
  const bindSelect = (id, setter) => {
    const sel = document.getElementById(id);
    if (!sel) return;
    sel.addEventListener('change', e => {
      setter(e.target.value);
      e.target.classList.toggle('active', !!e.target.value);
      renderActiveSurface();
    });
  };

  bindSelect('genreFilter',     v => activeGenre     = v);
  bindSelect('formatFilter',    v => activeFormat    = v);
  bindSelect('decadeFilter',    v => activeDecade    = v);
  bindSelect('yearFilter',      v => activeYear      = v);
  bindSelect('ratingFilter',    v => activeRating    = v);
  bindSelect('bwFilter',        v => activeBW        = v);

  document.getElementById('filterClearAll').addEventListener('click', () => {
    clearAllFiltersAndFieldview();
  });

  // Menu bar — sort dropdown + ascend/descend toggle (MENU_BAR_SPEC.md §2.1)
  document.getElementById('sortSelect').addEventListener('change', e => {
    activeSort = e.target.value;
    renderActiveSurface();
  });
  document.getElementById('sortDirBtn').addEventListener('click', () => {
    activeSortDir = activeSortDir === 'asc' ? 'desc' : 'asc';
    document.getElementById('sortDirBtn').innerHTML = activeSortDir === 'asc' ? '&#9650;' : '&#9660;';
    renderActiveSurface();
  });

  // Menu bar — star rating filter (MENU_BAR_SPEC.md §2.2). Reset to "all" is
  // the dropdown's own empty "Rated" option, not a same-value reselect — a
  // native <select> doesn't fire 'change' when the value doesn't change, so
  // "second click on active resets" isn't reproducible via this control type.
  document.getElementById('starRatingFilter').addEventListener('change', e => {
    activeStars = e.target.value;
    e.target.classList.toggle('active', !!activeStars);
    renderActiveSurface();
  });

  // Menu bar — favourites filter toggle (MENU_BAR_SPEC.md §2.3)
  document.getElementById('favFilterBtn').addEventListener('click', () => {
    activeFavorites = !activeFavorites;
    document.getElementById('favFilterBtn').classList.toggle('active', activeFavorites);
    renderActiveSurface();
  });

  // Menu bar — flagged-for-review filter toggle, mirrors §2.3's favourites filter.
  // Null-guarded (unlike favFilterBtn/sortSelect/etc. above, which aren't) —
  // a stale cached index.html from before this button existed would otherwise
  // throw here and crash the rest of initLibrary() (2026-07-15 incident).
  const flagReviewBtnEl = document.getElementById('flagReviewFilterBtn');
  if (flagReviewBtnEl) {
    flagReviewBtnEl.addEventListener('click', () => {
      activeFlaggedReview = !activeFlaggedReview;
      flagReviewBtnEl.classList.toggle('active', activeFlaggedReview);
      renderActiveSurface();
    });
  }

  // Group by
  document.getElementById('groupBySelect').addEventListener('change', e => {
    activeGroupBy = e.target.value;
    e.target.classList.toggle('active', !!activeGroupBy);
    renderBrowse();
  });

  // Grid / list toggle — sync initial state from localStorage then persist on change
  const viewBtn = document.getElementById('viewToggle');
  viewBtn.textContent = viewMode === 'list' ? '⊞' : '☰';
  viewBtn.dataset.tooltip = viewMode === 'list' ? 'Switch to grid layout' : 'Switch to list layout';
  document.getElementById('coverGrid').classList.toggle('list-view', viewMode === 'list');
  viewBtn.addEventListener('click', () => {
    viewMode = viewMode === 'grid' ? 'list' : 'grid';
    localStorage.setItem('cv_view_mode', viewMode);
    document.getElementById('coverGrid').classList.toggle('list-view', viewMode === 'list');
    viewBtn.textContent = viewMode === 'list' ? '⊞' : '☰';
    viewBtn.dataset.tooltip = viewMode === 'list' ? 'Switch to grid layout' : 'Switch to list layout';
  });

  // Card size is set via Admin → Pagination; just apply whatever's stored.
  applyCardSize(cardSize);
}

// ══════════════════════════════════════════════════════════════════════════════
//  FOLDER VIEW (Custom Tabs, view_mode='folder' — CUSTOM_TABS_SPEC.md §9)
// ══════════════════════════════════════════════════════════════════════════════

// URL convention: surface=tab-{id}&path=<relative path>. Folder/file drill-down
// links explicitly pushState (rather than relying on a real <a> navigation the
// way Issue/Series back-links do) since this SPA never does a real page load
// on a surface switch — an explicit pushState per drill-down is needed for
// forward-navigation deep links to work, paired with the popstate listener
// near switchSurface(). This is a deliberate departure from the simpler
// history.back()-only pattern used elsewhere.
function pushFolderViewUrl(surface, path, { replace = false } = {}) {
  const href = `/?surface=${surface}${path ? `&path=${encodeURIComponent(path)}` : ''}`;
  if (replace) history.replaceState(null, '', href);
  else         history.pushState(null, '', href);
}

function goToFolderPath(tabId, newPath) {
  viewTabPath = newPath;
  pushFolderViewUrl(`tab-${tabId}`, newPath);
  renderFolderView(tabId, newPath);
}

async function renderFolderView(tabId, path) {
  const grid = document.getElementById('folderGrid');
  grid.innerHTML = '<div class="loading-state">Loading…</div>';
  document.getElementById('folderSearchLabel').hidden = true;

  // Secondary filter dropdowns (genre/format/decade/year/rating/B&W) are
  // global across the whole library — populate them here too, since
  // Folder View can be the first surface a session ever loads.
  if (!allLibrary.length) {
    try {
      allLibrary = await apiFetch('/library');
      libraryFetchedAt = Date.now();
    } catch (_) { /* dropdowns just stay empty */ }
  }
  if (!filtersReady && allLibrary.length) {
    await populateFilterDropdowns();
    filtersReady = true;
  }

  const cacheKey = `${tabId}:${path}`;
  let data;
  try {
    if (!folderViewCache[cacheKey]) {
      /** @type {TabFolderOut} */
      const folderData = await apiFetch(`/library/tab/${tabId}/folder?path=${encodeURIComponent(path)}`);
      folderViewCache[cacheKey] = folderData;
    }
    data = folderViewCache[cacheKey];
  } catch (err) {
    grid.innerHTML =
      '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt=""><p>Could not load this folder.</p></div>';
    return;
  }

  // Menu bar filters (MENU_BAR_SPEC.md §2.2, §2.3). Folder cards aren't
  // individually rated, so the star filter only narrows flat file cards;
  // a folder stays visible if any descendant issue is favourited (§2.3),
  // using the has_favorite flag computed server-side.
  let folders = data.folders;
  let files   = data.files;
  if (activeFavorites) {
    folders = folders.filter(f => f.has_favorite);
    files   = files.filter(f => !!f.favorites);
  }
  if (activeFlaggedReview) {
    folders = folders.filter(f => f.has_flagged_review);
    files   = files.filter(f => !!f.flagged_for_review);
  }
  if (activeStars) {
    files = files.filter(f => String(f.personal_rating || '') === activeStars);
  }
  // Secondary filters (MENU_BAR_SPEC.md / browse-filters) — apply to direct
  // file cards only; folders have no precomputed per-field aggregate to test
  // against, so they stay navigable regardless of these filters.
  if (activeGenre)     files = files.filter(f => (f.genres || []).includes(activeGenre));
  if (activeFormat)    files = files.filter(f => f.format === activeFormat);
  if (activeRating)    files = files.filter(f => f.age_rating === activeRating);
  if (activeDecade)    files = files.filter(f => f.year && Math.floor(f.year / 10) * 10 === parseInt(activeDecade));
  if (activeYear)      files = files.filter(f => String(f.year) === String(activeYear));
  if (activeBW === 'yes') files = files.filter(f => f.black_and_white);
  if (activeBW === 'no')  files = files.filter(f => !f.black_and_white);
  // Sort applies to flat file cards; folder cards stay in the server's
  // alphabetical order — most sort criteria (newest/issues/pages) don't map
  // cleanly onto a folder aggregate the way they do a series aggregate.
  files = [...files].sort(sortComparator);

  grid.innerHTML = '';
  for (const folder of folders) grid.appendChild(buildFolderCard(tabId, path, folder));
  for (const file of files) grid.appendChild(buildFolderFileCard(file));

  const countEl = document.getElementById('browseCount');
  const total = folders.length + files.length;
  countEl.textContent = `${total.toLocaleString()} Item${total === 1 ? '' : 's'}`;
  renderActiveFilterChips();

  if (!folders.length && !files.length) {
    grid.appendChild(el('div', 'empty-state', 'This folder is empty.'));
  }
}

function buildFolderCard(tabId, currentPath, folder) {
  const hasCover = !!folder.cover_path;
  const card = el('div', `folder-card${hasCover ? ' has-cover' : ''}`);
  const nameEl = el('div', 'folder-card-name', folder.name);
  const yearLabel = folder.year_min != null
    ? (folder.year_min === folder.year_max ? `${folder.year_min}` : `${folder.year_min}–${folder.year_max}`)
    : null;
  const countText = `${folder.issue_count} issue${folder.issue_count === 1 ? '' : 's'}`;
  const countEl = el('div', 'folder-card-count', yearLabel ? `${yearLabel} · ${countText}` : countText);

  if (hasCover) {
    const wrap = el('div', 'cover-img-wrap');
    const img = el('img');
    img.src = folder.cover_path;
    img.alt = folder.name;
    img.loading = 'lazy';
    img.onerror = () => { wrap.innerHTML = '<div class="folder-card-icon">📁</div>'; };
    wrap.appendChild(img);
    card.appendChild(wrap);
    const info = el('div', 'folder-card-info');
    info.appendChild(nameEl);
    info.appendChild(countEl);
    card.appendChild(info);
  } else {
    card.appendChild(el('div', 'folder-card-icon', '📁'));
    card.appendChild(nameEl);
    card.appendChild(countEl);
  }

  const newPath = currentPath ? `${currentPath}/${folder.name}` : folder.name;
  card.addEventListener('click', () => goToFolderPath(tabId, newPath));
  return card;
}

// Folder View's flat file card — same shape as the old 2000 AD prog card
// (cover-card + makeSelectable), generalised with non-2000AD-specific labels
// so it works for any custom tab's loose files.
function buildFolderFileCard(issue) {
  const state = issue.read_status === 'read'    ? 'state-read'
              : issue.read_status === 'reading'  ? 'state-part-read'
              : 'state-unread';

  const card = el('a', `cover-card cover-card--redesign ${state}${issue.missing ? ' missing' : ''}${issue.favorites ? ' is-favorite' : ''}${issue.flagged_for_review ? ' is-flagged-review' : ''}${issue.queued_for_reading ? ' is-queued-reading' : ''}`);
  card.href  = `/issue/${issue.id}`;
  makeSelectable(card, issue.id);

  const wrap = el('div', 'cover-img-wrap');
  const img  = el('img');
  img.src     = issue.cover_path;
  img.alt     = issue.title || issue.series || '';
  img.loading = 'lazy';
  img.onerror = () => { wrap.innerHTML = '<div class="cover-placeholder">📖</div>'; };
  wrap.appendChild(img);
  wrap.appendChild(buildSelectDot(issue.id));
  if (issue.flagged_for_review) wrap.appendChild(buildFlagBadge());
  if (state === 'state-read') wrap.appendChild(buildReadBadge());

  if (state === 'state-part-read' && issue.page_count > 0) {
    const pct = Math.min(100, Math.round((issue.current_page / issue.page_count) * 100));
    const track = el('div', 'card-progress-track');
    const fill  = el('div', 'card-progress-fill');
    fill.style.width = `${pct}%`;
    track.appendChild(fill);
    wrap.appendChild(track);
  }

  const info = el('div', 'cover-info');
  info.appendChild(el('div', 'cover-title', issue.series || issue.title || `#${issue.number}`));
  if (showIssueTitleOnCards) {
    const issueTitle = distinctIssueTitle(issue);
    if (issueTitle) info.appendChild(el('div', 'cover-issue-title', issueTitle));
  }

  const genreRibbon = buildGenreRibbon(issue.genres);
  const ratingRow    = issue.personal_rating > 0 ? buildRatingRow(issue.personal_rating) : null;

  const numberRow = el('div', 'cover-meta-row');
  if (issue.number) numberRow.appendChild(el('div', 'cover-count', `#${issue.number}`));
  if (genreRibbon) numberRow.appendChild(genreRibbon);
  if (numberRow.children.length) info.appendChild(numberRow);

  const pagesRow = el('div', 'cover-meta-row cover-count-row');
  if (issue.page_count) pagesRow.appendChild(el('div', 'cover-count', `${issue.page_count} pages`));
  if (ratingRow) pagesRow.appendChild(ratingRow);
  if (pagesRow.children.length) info.appendChild(pagesRow);

  if (issue.relative_folder) info.appendChild(el('div', 'folder-result-path', issue.relative_folder));

  card.append(wrap, info);
  return card;
}

// ── Search mode — swaps the folder grid for flat, depth-agnostic results ──────

async function startFolderViewSearch(tabId, q) {
  if (!folderViewSearchActive) {
    folderViewReturnPath = viewTabPath;
    folderViewSearchActive = true;
  }
  const searchLabel = document.getElementById('folderSearchLabel');
  searchLabel.textContent = `Search results for "${q}"`;
  searchLabel.hidden = false;

  const resultsGrid = document.getElementById('folderGrid');
  resultsGrid.innerHTML = '<div class="loading-state">Loading…</div>';
  try {
    /** @type {TabSearchOut} */
    const data = await apiFetch(`/library/tab/${tabId}/search?q=${encodeURIComponent(q)}`);
    resultsGrid.innerHTML = '';
    if (!data.results.length) {
      resultsGrid.appendChild(el('div', 'empty-state', 'No matches.'));
      return;
    }
    for (const issue of data.results) resultsGrid.appendChild(buildFolderFileCard(issue));
  } catch (err) {
    resultsGrid.innerHTML =
      '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt=""><p>Search failed.</p></div>';
  }
}

function clearFolderViewSearch(tabId) {
  folderViewSearchActive = false;
  viewTabPath = folderViewReturnPath;
  renderFolderView(tabId, viewTabPath);
}

// ══════════════════════════════════════════════════════════════════════════════
//  SERIES PAGE
// ══════════════════════════════════════════════════════════════════════════════

async function initSeries() {
  bindSidebarToggle();
  bindSidebarNav();
  loadCustomTabsNav();
  const issueId   = window.location.pathname.replace(/^\/series\//, '');
  const urlParams = new URLSearchParams(location.search);
  // BUG-010: a series reached from a credit/field-filtered context (e.g. a
  // Writer credit link) should only list the issues matching that filter,
  // not the whole series.
  const field     = urlParams.get('field') || '';
  const value     = urlParams.get('value') || '';
  // BUG-010: a series reached from an active inline search hit should also
  // only list the issues that actually matched, same as the field+value case.
  const q         = urlParams.get('q') || '';
  const content   = document.getElementById('seriesContent');

  try {
    const qs   = field && value
      ? `?field=${encodeURIComponent(field)}&value=${encodeURIComponent(value)}`
      : q ? `?q=${encodeURIComponent(q)}` : '';
    const data = await apiFetch(`/series/${issueId}${qs}`);
    seriesPageData    = data;
    seriesCurrentPage = 1;
    document.title = `${data.series} — digib00age`;
    content.innerHTML = '';
    content.appendChild(buildSeriesHeader(data));
    const issueWrap = el('div');
    issueWrap.id = 'seriesIssueWrap';
    content.appendChild(issueWrap);
    populateSeriesFilterDropdowns(data.issues);
    bindSeriesFilterEvents();
    renderSeriesIssuePage();
  } catch (_) {
    content.innerHTML =
      '<div class="empty-state" style="padding-top:60px">' +
      '<img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt=""><p>Series not found.</p></div>';
  }
}

// ── Series header with backdrop (Section 20.6) ───────────────────────────────

function buildSeriesHeader(data) {
  const wrapper = el('div', 'series-hero-wrap');

  // Backdrop image layer
  if (data.cover_path) {
    const backdrop = el('div', 'series-backdrop');
    const bdImg    = el('img', 'series-backdrop-img');
    bdImg.src = data.cover_path;
    bdImg.alt = '';
    bdImg.setAttribute('aria-hidden', 'true');
    backdrop.appendChild(bdImg);
    backdrop.appendChild(el('div', 'series-backdrop-fade'));
    wrapper.appendChild(backdrop);
  }

  // Content over backdrop
  const hero = el('div', 'series-hero');

  // Top row: back link + mark-all-read
  // Real browser history, not a guessed destination — see initIssue()'s
  // matching back link for why this replaced the old from-param logic.
  const topRow = el('div', 'series-hero-top');
  const backLink = el('a', 'btn-primary', '← Back');
  backLink.href = '/';
  backLink.addEventListener('click', (e) => {
    if (window.history.length > 1) {
      e.preventDefault();
      window.history.back();
    }
  });
  topRow.appendChild(backLink);

  const markBtn = el('button', 'btn-primary series-mark-btn', 'Mark all read');
  markBtn.id = 'markAllBtn';
  markBtn.dataset.tooltip = 'Mark every unread issue in this series as read';
  markBtn.addEventListener('click', () => markAllRead(data.issues));
  topRow.appendChild(markBtn);
  hero.appendChild(topRow);

  // Title row — title + genre tags share a row (2026-08-19 layout tweak).
  // Genre tags each link to a filtered list of every issue with that genre
  // (same fieldview plumbing as the Issue detail page's genre tags).
  const titleRow = el('div', 'series-title-row');
  titleRow.appendChild(el('h1', 'series-name', data.series));
  if (data.genres && data.genres.length) {
    const tags = el('div', 'genre-tags');
    for (const g of data.genres) {
      const link = el('a', 'genre-tag', g);
      link.href = `/?surface=fieldview&field=genre&value=${encodeURIComponent(g)}`;
      tags.appendChild(link);
    }
    titleRow.appendChild(tags);
  }
  hero.appendChild(titleRow);

  // Meta row — publisher/year + issue count share a row (2026-08-19 layout tweak).
  const pubParts = [data.publisher, data.year].filter(Boolean);
  const metaRow = el('div', 'series-meta-row');
  if (pubParts.length) metaRow.appendChild(el('p', 'series-pub', pubParts.join(' · ')));
  metaRow.appendChild(el('p', 'series-stats',
    `${data.issue_count} issue${data.issue_count !== 1 ? 's' : ''}`
  ));
  hero.appendChild(metaRow);

  // BUG-010: scoped (credit/field-filtered or search-matched) view banner,
  // with a way back to the full series.
  if (data.filtered_field || data.filtered_query) {
    const reason = data.filtered_field
      ? `filtered by ${data.filtered_field}`
      : `matching "${data.filtered_query}"`;
    const banner = el('p', 'series-filter-banner',
      `Showing ${data.issue_count} of ${data.total_issue_count} issues — ${reason}. `
    );
    const clearLink = el('a', 'series-filter-clear', 'View full series');
    clearLink.href = window.location.pathname;
    banner.appendChild(clearLink);
    hero.appendChild(banner);
  }

  wrapper.appendChild(hero);
  return wrapper;
}

// ── Series menu bar (MENU_BAR_SPEC.md) — filters/sorts/groups this series'
// own issue list only. Parallel to bindFilterEvents()/getFilteredLibrary()
// (index.html's browse menu bar), not shared with them — /series/{id}
// returns issue-shaped objects, a different data shape from /library's
// series-aggregate objects, and series.html has none of index.html's
// surface-switching DOM, so a shared implementation isn't feasible. ────────

function bindSeriesFilterEvents() {
  const bindSelect = (id, setter) => {
    const sel = document.getElementById(id);
    if (!sel) return;
    sel.addEventListener('change', e => {
      setter(e.target.value);
      e.target.classList.toggle('active', !!e.target.value);
      seriesCurrentPage = 1;
      renderSeriesIssuePage();
    });
  };

  bindSelect('genreFilter',  v => seriesActiveGenre  = v);
  bindSelect('formatFilter', v => seriesActiveFormat = v);
  bindSelect('decadeFilter', v => seriesActiveDecade = v);
  bindSelect('yearFilter',   v => seriesActiveYear   = v);
  bindSelect('ratingFilter', v => seriesActiveRating = v);
  bindSelect('bwFilter',     v => seriesActiveBW     = v);

  document.getElementById('filterClearAll').addEventListener('click', () => {
    clearAllSeriesFilters();
    seriesCurrentPage = 1;
    renderSeriesIssuePage();
  });

  document.getElementById('sortSelect').addEventListener('change', e => {
    seriesActiveSort = e.target.value;
    renderSeriesIssuePage();
  });
  document.getElementById('sortDirBtn').addEventListener('click', () => {
    seriesActiveSortDir = seriesActiveSortDir === 'asc' ? 'desc' : 'asc';
    document.getElementById('sortDirBtn').innerHTML = seriesActiveSortDir === 'asc' ? '&#9650;' : '&#9660;';
    renderSeriesIssuePage();
  });

  document.getElementById('starRatingFilter').addEventListener('change', e => {
    seriesActiveStars = e.target.value;
    e.target.classList.toggle('active', !!seriesActiveStars);
    seriesCurrentPage = 1;
    renderSeriesIssuePage();
  });

  document.getElementById('favFilterBtn').addEventListener('click', () => {
    seriesActiveFavorites = !seriesActiveFavorites;
    document.getElementById('favFilterBtn').classList.toggle('active', seriesActiveFavorites);
    seriesCurrentPage = 1;
    renderSeriesIssuePage();
  });

  document.getElementById('flagReviewFilterBtn').addEventListener('click', () => {
    seriesActiveFlaggedReview = !seriesActiveFlaggedReview;
    document.getElementById('flagReviewFilterBtn').classList.toggle('active', seriesActiveFlaggedReview);
    seriesCurrentPage = 1;
    renderSeriesIssuePage();
  });

  document.getElementById('groupBySelect').addEventListener('change', e => {
    seriesActiveGroupBy = e.target.value;
    renderSeriesIssuePage();
  });

  // Grid/list toggle — unlike the browse menu bar's viewToggle (which just
  // flips a CSS class on an unchanged card set), grid vs. list here are two
  // different renderers (cover cards vs. issue-rows), so this must trigger a
  // full re-render rather than a class toggle.
  const viewBtn = document.getElementById('viewToggle');
  viewBtn.textContent = viewMode === 'list' ? '⊞' : '☰';
  viewBtn.dataset.tooltip = viewMode === 'list' ? 'Switch to grid layout' : 'Switch to list layout';
  viewBtn.addEventListener('click', () => {
    viewMode = viewMode === 'grid' ? 'list' : 'grid';
    localStorage.setItem('cv_view_mode', viewMode);
    viewBtn.textContent = viewMode === 'list' ? '⊞' : '☰';
    viewBtn.dataset.tooltip = viewMode === 'list' ? 'Switch to grid layout' : 'Switch to list layout';
    renderSeriesIssuePage();
  });

  applyCardSize(cardSize);
}

// Mirrors populateFilterDropdowns() but derives options from this series'
// own issues (data.issues) instead of the whole library.
function populateSeriesFilterDropdowns(issues) {
  const addOpts = (selId, values, labelFn) => {
    const sel = document.getElementById(selId);
    if (!sel) return;
    for (const v of values) {
      const o = document.createElement('option');
      o.value = v; o.textContent = labelFn ? labelFn(v) : v;
      sel.appendChild(o);
    }
  };

  const genres  = [...new Set(issues.flatMap(i => i.genres || []))].sort();
  const years   = [...new Set(issues.map(i => i.year).filter(Boolean))].sort((a, b) => b - a);
  const decades = [...new Set(years.map(y => Math.floor(y / 10) * 10))].sort((a, b) => b - a);
  const formats = [...new Set(issues.map(i => i.format).filter(Boolean))].sort();
  const ratings = [...new Set(issues.map(i => i.age_rating).filter(Boolean))].sort();

  addOpts('genreFilter',  genres,  null);
  addOpts('yearFilter',   years,   null);
  addOpts('decadeFilter', decades, d => `${d}s`);
  addOpts('formatFilter', formats, null);
  addOpts('ratingFilter', ratings, null);
}

// Mirrors SORT_KEY_FNS/sortComparator, keyed on issue-level fields.
const SERIES_SORT_KEY_FNS = {
  number: i => { const n = parseFloat(i.number); return Number.isNaN(n) ? Infinity : n; },
  alpha:  i => titleSortKey(i.title),
  newest: i => (i.year || 0) * 100 + (i.month || 0),
  recent: i => dateAddedKey(i.date_added),
  pages:  i => i.page_count || 0,
};

function seriesSortComparator(a, b) {
  const keyFn = SERIES_SORT_KEY_FNS[seriesActiveSort] || SERIES_SORT_KEY_FNS.number;
  const ka = keyFn(a), kb = keyFn(b);
  const cmp = typeof ka === 'string' ? ka.localeCompare(kb) : ka - kb;
  return seriesActiveSortDir === 'desc' ? -cmp : cmp;
}

// Mirrors getFilteredLibrary(), but against seriesPageData.issues and
// correcting for the issue-level field shapes (singular `format`,
// `black_and_white` boolean, no `has_bw`/plural-array fields).
function getFilteredSeriesIssues() {
  let pool = (seriesPageData && seriesPageData.issues) || [];

  if (seriesActiveGenre)  pool = pool.filter(i => (i.genres || []).includes(seriesActiveGenre));
  if (seriesActiveFormat) pool = pool.filter(i => i.format === seriesActiveFormat);
  if (seriesActiveRating) pool = pool.filter(i => i.age_rating === seriesActiveRating);
  if (seriesActiveDecade) pool = pool.filter(i => i.year && Math.floor(i.year / 10) * 10 === parseInt(seriesActiveDecade));
  if (seriesActiveYear)   pool = pool.filter(i => String(i.year) === String(seriesActiveYear));
  if (seriesActiveBW === 'yes') pool = pool.filter(i => i.black_and_white);
  if (seriesActiveBW === 'no')  pool = pool.filter(i => !i.black_and_white);
  if (seriesActiveStars)  pool = pool.filter(i => String(i.personal_rating || '') === seriesActiveStars);
  if (seriesActiveFavorites)     pool = pool.filter(i => !!i.favorites);
  if (seriesActiveFlaggedReview) pool = pool.filter(i => !!i.flagged_for_review);

  return [...pool].sort(seriesSortComparator);
}

function seriesHasActiveFilters() {
  return !!(seriesActiveGenre || seriesActiveFormat || seriesActiveDecade || seriesActiveYear ||
    seriesActiveRating || seriesActiveBW || seriesActiveStars || seriesActiveFavorites || seriesActiveFlaggedReview);
}

function clearAllSeriesFilters() {
  seriesActiveGenre = seriesActiveFormat = seriesActiveDecade =
    seriesActiveYear = seriesActiveRating = seriesActiveBW = seriesActiveStars = '';
  seriesActiveFavorites     = false;
  seriesActiveFlaggedReview = false;

  ['genreFilter', 'formatFilter', 'decadeFilter', 'yearFilter', 'ratingFilter', 'bwFilter', 'starRatingFilter'].forEach(id => {
    const sel = document.getElementById(id);
    if (sel) { sel.value = ''; sel.classList.remove('active'); }
  });
  const favBtn = document.getElementById('favFilterBtn');
  if (favBtn) favBtn.classList.remove('active');
  const flagBtn = document.getElementById('flagReviewFilterBtn');
  if (flagBtn) flagBtn.classList.remove('active');
}

// Mirrors FILTER_CHIP_SELECTS/renderActiveFilterChips() — one labeled chip
// per active dropdown filter, each with its own scoped clear.
const SERIES_FILTER_CHIP_SELECTS = [
  { id: 'genreFilter',      get: () => seriesActiveGenre,  clear: () => { seriesActiveGenre  = ''; } },
  { id: 'formatFilter',     get: () => seriesActiveFormat, clear: () => { seriesActiveFormat = ''; } },
  { id: 'decadeFilter',     get: () => seriesActiveDecade, clear: () => { seriesActiveDecade = ''; } },
  { id: 'yearFilter',       get: () => seriesActiveYear,   clear: () => { seriesActiveYear   = ''; } },
  { id: 'ratingFilter',     get: () => seriesActiveRating, clear: () => { seriesActiveRating = ''; } },
  { id: 'bwFilter',         get: () => seriesActiveBW,     clear: () => { seriesActiveBW     = ''; } },
  { id: 'starRatingFilter', get: () => seriesActiveStars,  clear: () => { seriesActiveStars  = ''; } },
];

function renderSeriesFilterChips() {
  const container   = document.getElementById('activeFilterChips');
  const clearAllBtn = document.getElementById('filterClearAll');
  if (!container || !clearAllBtn) return;
  container.innerHTML = '';

  SERIES_FILTER_CHIP_SELECTS.forEach(({ id, get, clear }) => {
    if (!get()) return;
    const sel = document.getElementById(id);
    if (!sel) return;
    const labelPrefix = sel.options[0] ? sel.options[0].textContent : id;
    const valueText    = sel.options[sel.selectedIndex] ? sel.options[sel.selectedIndex].textContent : sel.value;

    const chip = el('span', 'filter-chip');
    chip.appendChild(document.createTextNode(`${labelPrefix}: ${valueText}`));
    const clearBtn = el('button', 'filter-chip-clear', '×');
    clearBtn.type = 'button';
    clearBtn.setAttribute('aria-label', `Clear ${labelPrefix} filter`);
    clearBtn.addEventListener('click', () => {
      clear();
      sel.value = '';
      sel.classList.remove('active');
      seriesCurrentPage = 1;
      renderSeriesIssuePage();
    });
    chip.appendChild(clearBtn);
    container.appendChild(chip);
  });

  clearAllBtn.hidden = !seriesHasActiveFilters();
}

// Mirrors renderGrouped(), but takes the card-builder function to use
// (buildIssueCoverCard in grid mode, buildIssueRow in list mode) since this
// page has two different renderers instead of one.
function renderSeriesGrouped(container, items, buildFn) {
  const groups = new Map();
  for (const i of items) {
    let key = 'Unknown';
    if (seriesActiveGroupBy === 'year')      key = String(i.year || 'Unknown');
    if (seriesActiveGroupBy === 'publisher') key = i.publisher || 'Unknown';
    if (seriesActiveGroupBy === 'genre')     key = (i.genres && i.genres[0]) || 'Unknown';
    if (seriesActiveGroupBy === 'writer')    key = i.writer || 'Unknown';
    if (seriesActiveGroupBy === 'format')    key = i.format || 'Unknown';
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(i);
  }

  for (const [groupName, groupItems] of groups) {
    const heading = el('div', 'group-heading', groupName);
    heading.style.gridColumn = '1 / -1';
    container.appendChild(heading);
    for (const i of groupItems) container.appendChild(buildFn(i));
  }
}

// ── Issue grid card (Section 20.5's grid/list toggle, applied to a single
// series) — structurally mirrors buildCoverCard() (same CSS classes/helpers,
// so it inherits .cover-card styling with no new CSS) but reads issue-shaped
// fields and links straight to /issue/{id}. List mode keeps buildIssueRow()
// below instead of this — see renderSeriesIssuePage(). ─────────────────────

function issueCardState(issue) {
  if (issue.read_status === 'read')    return 'state-read';
  if (issue.read_status === 'reading') return 'state-part-read';
  return 'state-unread';
}

function buildIssueCoverCard(issue) {
  const state = issueCardState(issue);
  const card  = el('a', `cover-card cover-card--redesign ${state}${issue.favorites ? ' is-favorite' : ''}${issue.flagged_for_review ? ' is-flagged-review' : ''}${issue.queued_for_reading ? ' is-queued-reading' : ''}`);
  card.href = `/issue/${issue.id}`;
  makeSelectable(card, issue.id);

  const wrap = el('div', 'cover-img-wrap');
  const img  = el('img');
  img.src     = issue.cover_path;
  img.alt     = issue.title || '';
  img.loading = 'lazy';
  img.onerror = () => { wrap.innerHTML = '<div class="cover-placeholder">📖</div>'; };
  wrap.appendChild(img);
  wrap.appendChild(buildSelectDot(issue.id));
  if (issue.flagged_for_review) wrap.appendChild(buildFlagBadge());
  if (state === 'state-read') wrap.appendChild(buildReadBadge());

  if (state === 'state-part-read') {
    const pct   = issue.page_count > 0 ? Math.min(100, Math.round((issue.current_page / issue.page_count) * 100)) : 0;
    const track = el('div', 'card-progress-track');
    const fill  = el('div', 'card-progress-fill');
    fill.style.width = `${pct}%`;
    track.appendChild(fill);
    wrap.appendChild(track);
  }

  const info = el('div', 'cover-info');
  const numText = issue.number != null && issue.number !== '' ? `#${issue.number} ` : '';
  info.appendChild(el('div', 'cover-title', `${numText}${issue.title || ''}`));

  const genreRibbon = buildGenreRibbon(issue.genres);
  const ratingRow    = issue.personal_rating > 0 ? buildRatingRow(issue.personal_rating) : null;

  const yearRow = el('div', 'cover-meta-row');
  if (issue.year) yearRow.appendChild(el('div', 'cover-year', String(issue.year)));
  if (genreRibbon) yearRow.appendChild(genreRibbon);
  if (yearRow.children.length) info.appendChild(yearRow);

  const countRow = el('div', 'cover-meta-row cover-count-row');
  if (issue.page_count) countRow.appendChild(el('div', 'cover-count', `${issue.page_count} pages`));
  if (ratingRow) countRow.appendChild(ratingRow);
  info.appendChild(countRow);

  card.append(wrap, info);
  return card;
}

// Slices getFilteredSeriesIssues() to the current page and (re)renders the
// issue list/grid + pagination controls, same paging behaviour as Browse
// (renderPaginationControls) — called on load and on every filter/sort/
// group/page/view change.
function renderSeriesIssuePage() {
  const wrap = document.getElementById('seriesIssueWrap');
  if (!wrap || !seriesPageData) return;

  const filtered   = getFilteredSeriesIssues();
  const totalPages = Math.max(1, Math.ceil(filtered.length / pageSize));
  seriesCurrentPage = Math.min(seriesCurrentPage, totalPages);

  const countEl = document.getElementById('browseCount');
  if (countEl) {
    const total = seriesPageData.issues.length;
    countEl.textContent = filtered.length === total
      ? `${total.toLocaleString()} Issues`
      : `${filtered.length.toLocaleString()} of ${total.toLocaleString()} Issues`;
  }
  renderSeriesFilterChips();

  wrap.innerHTML = '';

  if (!filtered.length) {
    wrap.innerHTML =
      '<div class="empty-state"><img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt="">' +
      '<p>No matching issues in this series.</p></div>';
    return;
  }

  const start     = (seriesCurrentPage - 1) * pageSize;
  const pageItems = filtered.slice(start, start + pageSize);

  if (viewMode === 'grid') {
    const grid = el('div', 'cover-grid');
    grid.id = 'coverGrid';
    if (seriesActiveGroupBy) renderSeriesGrouped(grid, pageItems, buildIssueCoverCard);
    else for (const issue of pageItems) grid.appendChild(buildIssueCoverCard(issue));
    wrap.appendChild(grid);
  } else {
    const listWrap = el('div', 'issue-list');
    const group    = el('div', 'arc-group');
    if (seriesActiveGroupBy) renderSeriesGrouped(group, pageItems, buildIssueRow);
    else for (const issue of pageItems) group.appendChild(buildIssueRow(issue));
    listWrap.appendChild(group);
    wrap.appendChild(listWrap);
  }

  const pagEl = el('div', 'pagination');
  wrap.appendChild(pagEl);
  renderPaginationControls(pagEl, seriesCurrentPage, totalPages, page => {
    seriesCurrentPage = page;
    renderSeriesIssuePage();
    window.scrollTo({ top: 0, behavior: 'smooth' });
  });
}

function issueRowClass(issue) {
  const readState = issue.read_status === 'read'    ? 'state-read'
                  : issue.read_status === 'reading' ? 'state-reading' : '';
  return ['issue-row', issue.missing ? 'missing' : '', readState, issue.favorites ? 'is-favorite' : '',
    issue.flagged_for_review ? 'is-flagged-review' : '', issue.queued_for_reading ? 'is-queued-reading' : '']
    .filter(Boolean).join(' ');
}

function buildIssueRow(issue) {
  const row = el('a', issueRowClass(issue));
  row.href  = `/issue/${issue.id}`;
  makeSelectable(row, issue.id);

  // Thumbnail
  const thumb = el('div', 'issue-thumb');
  const tImg  = el('img');
  tImg.src     = issue.cover_path;
  tImg.alt     = '';
  tImg.loading = 'lazy';
  tImg.onerror = () => { thumb.textContent = ''; };
  thumb.appendChild(tImg);
  row.appendChild(thumb);

  // Detail column: #num + title (one line), year · pages, genre tags,
  // optional summary, progress — card layout mirrors the List View redesign
  // (2-col grid, per-item card, clickable genre tags).
  const detail = el('div', 'issue-detail');

  const numText = issue.number != null && issue.number !== '' ? `#${issue.number}` : '—';
  const titleLine = el('div', 'issue-title');
  titleLine.appendChild(el('span', 'issue-num', numText));
  titleLine.appendChild(document.createTextNode(issue.title || ''));
  detail.appendChild(titleLine);

  const subParts = [
    issue.year       ? String(issue.year)              : null,
    issue.page_count ? `${issue.page_count} pages`     : null,
  ].filter(Boolean);
  if (subParts.length) detail.appendChild(el('div', 'issue-sub', subParts.join(' · ')));

  if (issue.genres && issue.genres.length) {
    const genreRow = el('div', 'issue-genres');
    issue.genres.forEach((g, i) => {
      if (i > 0) genreRow.appendChild(document.createTextNode(' · '));
      const tag = el('a', 'issue-genre-tag', g);
      tag.href = `/?surface=fieldview&field=genre&value=${encodeURIComponent(g)}`;
      tag.addEventListener('click', (e) => e.stopPropagation());
      genreRow.appendChild(tag);
    });
    detail.appendChild(genreRow);
  }

  if (issue.summary) detail.appendChild(el('div', 'issue-summary', issue.summary));

  if (issue.read_status === 'reading' && issue.page_count > 0) {
    const pct = Math.min(100, Math.round((issue.current_page / issue.page_count) * 100));
    detail.appendChild(el('div', 'list-progress-text', `${pct}% Read`));
  }

  row.appendChild(detail);
  row.appendChild(buildStatusButton(issue, row));

  return row;
}

function buildStatusButton(issue, row) {
  const STATUS_ICON = { read: '✓', reading: '▶', unread: '' };
  const btn = el('button', `status-btn ${issue.read_status}`, STATUS_ICON[issue.read_status] || '');
  btn.dataset.tooltip = 'Toggle read/unread status';

  btn.addEventListener('click', async (e) => {
    e.preventDefault();
    e.stopPropagation();
    const next = issue.read_status === 'read' ? 'unread' : 'read';
    const endpoint = next === 'read'
      ? `/progress/${issue.id}/mark-read`
      : `/progress/${issue.id}/mark-unread`;
    try {
      await apiFetch(endpoint, { method: 'POST' });
      issue.read_status    = next;
      btn.className        = `status-btn ${next}`;
      btn.textContent      = STATUS_ICON[next] || '';
      if (row) row.className = issueRowClass(issue);
    } catch (_) {}
  });

  return btn;
}

// ── Mark all read ─────────────────────────────────────────────────────────────

async function markAllRead(issues) {
  const btn = document.getElementById('markAllBtn');
  btn.disabled    = true;
  btn.textContent = 'Marking…';

  const unread = issues.filter(i => i.read_status !== 'read');
  if (!unread.length) {
    btn.textContent = 'All read ✓';
    return;
  }

  await Promise.allSettled(
    unread.map(i => apiFetch(`/progress/${i.id}/mark-read`, { method: 'POST' }))
  );

  for (const issue of issues) issue.read_status = 'read';

  // Re-render from the now-updated data rather than patching DOM classes
  // directly — patching only ever touched list-view elements
  // (.status-btn/.issue-row), so grid view (the default) stayed visually
  // unread until a manual reload despite the backend call succeeding.
  renderSeriesIssuePage();

  btn.textContent       = 'All read ✓';
  btn.style.background  = 'var(--green)';
  btn.style.color       = '#000';
}

// ══════════════════════════════════════════════════════════════════════════════
//  ISSUE DETAIL PAGE
// ══════════════════════════════════════════════════════════════════════════════

async function initIssue() {
  bindSidebarToggle();
  bindSidebarNav();
  const navLoaded = loadCustomTabsNav();
  const issueId = window.location.pathname.replace(/^\/issue\//, '');
  const content = document.getElementById('issueContent');

  try {
    /** @type {IssueDetailOut} */
    const data = await apiFetch(`/issue/${issueId}`);

    const numSuffix = data.number ? ` #${data.number}` : '';
    document.title = `${data.series}${numSuffix} — digib00age`;

    // Back link: real browser history, not a guessed destination — see series
    // header's matching comment for why this replaced the old from-param logic.
    const backLink = document.getElementById('backLink');
    backLink.href        = '/';
    backLink.textContent = '← Back';
    backLink.addEventListener('click', (e) => {
      if (window.history.length > 1) {
        e.preventDefault();
        window.history.back();
      }
    });

    // The reader choice has to be in hand before Read can be clicked: waiting
    // for it inside the click would get the web reader's popup blocked.
    await navLoaded;

    content.innerHTML = '';
    content.appendChild(buildIssueDetail(data));
  } catch (_) {
    content.innerHTML =
      '<div class="empty-state" style="padding-top:60px">' +
      '<img class="empty-logo empty-logo--light" src="/static/images/logo-light.png" alt=""><img class="empty-logo empty-logo--dark" src="/static/images/logo-dark.png" alt=""><p>Issue not found.</p></div>';
  }
}

// ── Reader launch ──────────────────────────────────────────────────────────
// Replaces the old comicvault:// Flutter deep link (2026-07-29). Tries the
// tray app's local-only control port first (127.0.0.1:9801, tray/tray_app.py
// start_control_server()) so the reader opens as a fully chromeless --app=
// window, same as the tray's own Library/Admin/Editor windows — a plain
// window.open() popup can suppress the tab strip but not the address bar.
//
// Falls back to window.open() (address bar visible, but still a dedicated
// popup, not a full tab) for two different reasons (BUG-057):
//   1. The control server itself is unreachable (tray isn't running it —
//      e.g. the backend was started some other way than via the tray) —
//      the fetch() rejects, caught below.
//   2. The control server IS reachable but open_app_window() couldn't
//      launch a chromeless window (no Chromium-family browser resolvable
//      on this machine, e.g. Firefox-only Linux boxes) — it answers with a
//      non-2xx status instead of silently opening a plain tab itself, so
//      we still get a dedicated popup instead of a tab with zero
//      indication anything was skipped.
// This needs a real CORS fetch (not the old mode:'no-cors' probe) since
// only a real response status can distinguish "reachable but failed" from
// "launched fine" — see _ReaderControlHandler's Access-Control-Allow-Origin
// header in tray_app.py.
//
// The control-port probe only makes sense when THIS page is itself being
// viewed from its own machine's tray (localhost/127.0.0.1) — 127.0.0.1
// always means "whatever machine the browser is running on," not "the
// server this page came from." Skip it for any remote/Docker/other-host
// instance (this is a separate, unrelated concern from the two fallback
// reasons above): a probe here could otherwise silently "succeed" against
// a same-machine tray belonging to a completely different, unrelated
// digib00age install, opening the wrong comic (or none) instead of ever
// falling back to this page's own web reader (2026-09-07, BUG-049).
const READER_CONTROL_PORT = 9801;

function launchWebReader(issueId) {
  const readerUrl = `/reader/${issueId}`;
  const isLocalInstance = ['localhost', '127.0.0.1'].includes(window.location.hostname);

  if (!isLocalInstance) {
    window.open(readerUrl, 'cv-reader-window', 'popup,width=900,height=1100');
    return;
  }

  const controllerUrl = `http://127.0.0.1:${READER_CONTROL_PORT}/open-reader?id=${issueId}`;
  fetch(controllerUrl, { signal: AbortSignal.timeout(400) })
    .then((response) => {
      if (!response.ok) {
        window.open(readerUrl, 'cv-reader-window', 'popup,width=900,height=1100');
      }
    })
    .catch(() => {
      window.open(readerUrl, 'cv-reader-window', 'popup,width=900,height=1100');
    });
}

// The Read button and cover: the web reader above, or the desktop reader
// (DESKTOP_READER_SPEC.md) when the server is set to it. A page can't tell
// whether a link opened anything, so the web reader stays on offer.
function launchReader(issueId) {
  // Android's Chrome in "Desktop site" mode sends a desktop user agent, so the device is asked too.
  const device = {
    coarsePointer: window.matchMedia ? window.matchMedia('(pointer: coarse)').matches : undefined,
    maxTouchPoints: navigator.maxTouchPoints,
    platform: navigator.userAgentData && navigator.userAgentData.platform,
  };
  if (resolveReaderChoice(serverReaderChoice, navigator.userAgent, device) !== 'desktop') {
    launchWebReader(issueId);
    return;
  }
  window.location.href = buildDesktopLink(window.location.origin, issueId);
  const hint = document.getElementById('desktopReaderHint');
  if (hint) hint.hidden = false;
}

// ── Issue detail layout ───────────────────────────────────────────────────────

function buildIssueDetail(data) {
  const page = document.createDocumentFragment();

  // Faint cover backdrop (v2.6 Item 1 Phase E) — sits behind everything
  // below via #issueContent's positioning context; the rest of this
  // function's output goes into .issue-content (position:relative) so it
  // stacks above it.
  if (data.cover_path) {
    const backdrop = el('div', 'issue-backdrop');
    const bdImg     = el('img', 'issue-backdrop-img');
    bdImg.src = data.cover_path;
    bdImg.alt = '';
    bdImg.setAttribute('aria-hidden', 'true');
    backdrop.appendChild(bdImg);
    backdrop.appendChild(el('div', 'issue-backdrop-fade'));
    page.appendChild(backdrop);
  }

  const contentWrap = el('div', 'issue-content');

  // ── Two-column layout ──
  const layout = el('div', 'issue-layout');

  // Left: cover + actions
  const coverCol = el('div', 'issue-cover-col');

  // Cover opens the browser-popout reader (frontend/reader.html/js) in a
  // dedicated popup window — replaces the old comicvault:// Flutter deep
  // link (2026-07-29). href stays a plain same-machine same-origin URL so
  // middle-click/open-in-new-tab still works without JS; the click handler
  // upgrades a left-click into a reused popup window instead.
  const coverLink = el('a', 'issue-cover-link issue-cover-link--redesign');
  coverLink.href = `/reader/${data.id}`;
  coverLink.dataset.tooltip = 'Open in the reader';
  coverLink.addEventListener('click', (e) => {
    e.preventDefault();
    launchReader(data.id);
  });

  // Collector-card frame: three nested layers (metallic bezel, state-mat,
  // dark inner frame) around the art — see style.css .cc-frame-* for why
  // this needs real elements rather than box-shadow rings.
  const frameOuter = el('div', 'cc-frame-outer');
  const frameMat   = el('div', 'cc-frame-mat');
  const frameInner = el('div', 'cc-frame-inner');

  // Glow-wrapper: separate element from the <img> itself, since ::before
  // doesn't render on replaced elements (img/video) in browsers — the
  // blur glow layer has to live on a wrapping div, not on .issue-cover-img
  // directly, or it silently never paints.
  const coverGlow = el('div', 'cc-cover-glow');

  const img = el('img', 'issue-cover-img');
  img.src     = data.cover_path || '';
  img.alt     = data.series;
  img.onerror = () => { img.style.display = 'none'; };
  coverGlow.appendChild(img);
  frameInner.appendChild(coverGlow);

  const favoriteBadge = el('span', 'cc-favorite-badge', '❤');
  favoriteBadge.hidden = !data.favorites;
  frameInner.appendChild(favoriteBadge);

  const flagBadge = el('span', 'cc-flag-badge');
  flagBadge.innerHTML = '<svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z"/><line x1="4" y1="22" x2="4" y2="15" fill="none"/></svg>';
  flagBadge.hidden = !data.flagged_for_review;
  frameInner.appendChild(flagBadge);

  frameMat.appendChild(frameInner);
  frameOuter.appendChild(frameMat);
  coverLink.appendChild(frameOuter);
  coverCol.appendChild(coverLink);

  // Progress bar under the cover (not overlaid, unlike the grid card) —
  // real page-level progress, same current_page/page_count this page
  // already uses for Mark as Read. Built once and toggled via [hidden]
  // rather than added/removed, so syncReadState() below can update it live.
  const progressTrack = el('div', 'issue-progress-track');
  const progressFill  = el('div', 'issue-progress-fill');
  progressTrack.appendChild(progressFill);
  coverCol.appendChild(progressTrack);

  const actions = el('div', 'issue-actions');

  // "Read"/"Continue Reading" — a dedicated open-the-reader button ahead of
  // Mark as Read, mirroring the cover art's own reader-popup link so
  // there's a text affordance for the same action.
  const readActionBtn = el('a', 'btn-read-action', 'Read');
  readActionBtn.href = `/reader/${data.id}`;
  readActionBtn.addEventListener('click', (e) => {
    e.preventDefault();
    launchReader(data.id);
  });
  actions.appendChild(readActionBtn);

  // Shown by launchReader() after it hands over to the desktop reader.
  const desktopHint = el('p', 'issue-desktop-hint', 'Not opening? ');
  desktopHint.id = 'desktopReaderHint';
  desktopHint.hidden = true;
  const webReaderLink = el('a', null, 'Read in the web reader');
  webReaderLink.href = `/reader/${data.id}`;
  webReaderLink.addEventListener('click', (e) => {
    e.preventDefault();
    launchWebReader(data.id);
  });
  desktopHint.appendChild(webReaderLink);
  actions.appendChild(desktopHint);

  // Live-syncs every read-state-dependent visual on this page (cover frame
  // ring colour, progress bar, Read/Continue Reading label) from `data`, so
  // toggling Mark as Read updates everything in place instead of requiring
  // a page refresh.
  function syncReadState() {
    const coverState = data.read_status === 'read'    ? 'state-read'
                      : data.read_status === 'reading' ? 'state-part-read'
                      : 'state-unread';
    coverLink.className = `issue-cover-link issue-cover-link--redesign ${coverState}`;

    if (coverState === 'state-part-read') {
      const pct = data.page_count > 0
        ? Math.min(100, Math.round((data.current_page / data.page_count) * 100))
        : 0;
      progressFill.style.width = `${pct}%`;
      progressTrack.hidden = false;
    } else {
      progressTrack.hidden = true;
    }

    readActionBtn.textContent = data.read_status === 'reading' ? 'Continue Reading'
                               : data.read_status === 'read'    ? 'Read Again'
                               : 'Start Reading';
  }
  syncReadState();

  actions.appendChild(buildStatusToggle(data, syncReadState));
  actions.appendChild(buildFavoriteToggle(data, favoriteBadge));
  actions.appendChild(buildQueueReadingToggle(data));
  actions.appendChild(buildRatingControl(data));

  const secondaryRow = el('div', 'issue-actions-row');
  const editXmlBtn = el('button', 'btn-edit-xml', 'Edit XML');
  editXmlBtn.type = 'button';
  editXmlBtn.dataset.tooltip = "Edit this issue's metadata (title, genre, credits, etc)";
  editXmlBtn.onclick = () => openEditorModal(data.id, () => initIssue());
  secondaryRow.appendChild(editXmlBtn);
  secondaryRow.appendChild(buildFlagReviewToggle(data, flagBadge));
  actions.appendChild(secondaryRow);

  coverCol.appendChild(actions);

  // Right: metadata
  const metaCol = el('div', 'issue-meta-col');

  // Series title
  metaCol.appendChild(el('h1', 'issue-series-title', data.series));

  // Badges: issue number (with series count if known), format, B&W
  const badges = el('div', 'badge-row');
  if (data.number != null && data.number !== '') {
    const numText = data.count ? `#${data.number} of ${data.count}` : `#${data.number}`;
    badges.appendChild(el('span', 'issue-num-badge', numText));
  }
  if (data.format) {
    const formatBadge = el('a', 'format-badge', data.format);
    // "Series"-format issues that are actually part of a multi-issue series
    // go to that series' own page; everything else (single-issue formats,
    // or a lone "Series"-format issue with no siblings) falls back to the
    // same fieldview filter the genre tags below use.
    const linksToSeries = data.format === 'Series' && data.count > 1;
    formatBadge.href = linksToSeries
      ? `/series/${data.id}`
      : `/?surface=fieldview&field=format&value=${encodeURIComponent(data.format)}`;
    formatBadge.dataset.tooltip = linksToSeries
      ? "Go to this issue's series"
      : 'Browse other issues in this format';
    badges.appendChild(formatBadge);
  }
  if (data.black_and_white) {
    badges.appendChild(el('span', 'bw-badge', 'B&W'));
  }
  if (badges.children.length) metaCol.appendChild(badges);

  // Publisher · Year · Language
  const pubParts = [data.publisher, data.year, data.language].filter(Boolean);
  if (pubParts.length) {
    metaCol.appendChild(el('p', 'issue-pub-info', pubParts.join(' · ')));
  }

  // Genres — each tag links to a filtered list of every issue with that genre
  // (reuses the same fieldview surface plumbing as the Writer/Artist credit links).
  if (data.genres && data.genres.length) {
    const tags = el('div', 'genre-tags');
    for (const g of data.genres) {
      const link = el('a', 'genre-tag', g);
      link.href = `/?surface=fieldview&field=genre&value=${encodeURIComponent(g)}`;
      tags.appendChild(link);
    }
    metaCol.appendChild(tags);
  }

  // Summary
  if (data.summary) {
    const sec = el('div', 'meta-section');
    sec.appendChild(el('p', 'meta-label', 'Summary'));
    sec.appendChild(el('p', 'summary-text', data.summary));
    metaCol.appendChild(sec);
  }

  // Story arc
  if (data.story_arc) {
    const arcText = data.story_arc_number
      ? `${data.story_arc} (Part ${data.story_arc_number})`
      : data.story_arc;
    const sec = el('div', 'meta-section');
    sec.appendChild(el('p', 'meta-label', 'Story Arc'));
    sec.appendChild(el('p', 'meta-value', arcText));
    metaCol.appendChild(sec);
  }

  // Credits — Writer and Artist (penciller) only; remaining fields stored in DB but not displayed.
  // Each name links to a filtered list of every issue they're credited on
  // (Tier 4 Item 3 — reuses the existing fieldview surface plumbing).
  const creditFields = [
    ['Writer', 'writer', data.writers],
    ['Artist', 'artist', data.pencillers],
  ].filter(([, , people]) => people && people.length);

  if (creditFields.length) {
    const sec = el('div', 'meta-section');
    sec.appendChild(el('p', 'meta-label', 'Credits'));
    const grid = el('div', 'credits-grid');
    for (const [label, fieldName, people] of creditFields) {
      grid.appendChild(el('span', 'credit-label', label));
      const valueCell = el('span', 'credit-value');
      people.forEach((person, idx) => {
        if (idx > 0) valueCell.appendChild(document.createTextNode(', '));
        const link = el('a', 'credit-link', person.name);
        // BUG-015: value is a Person.id, not human-readable — carry the
        // display name along so the fieldview banner can show it.
        link.href = `/?surface=fieldview&field=${fieldName}&value=${person.person_id}` +
          `&label=${encodeURIComponent(person.name)}`;
        valueCell.appendChild(link);
      });
      grid.appendChild(valueCell);
    }
    sec.appendChild(grid);
    metaCol.appendChild(sec);
  }

  // Age rating + page count (Characters, Teams, Locations stored in DB but not displayed)
  const extras = [
    data.age_rating ? `Rated: ${data.age_rating}` : null,
    data.page_count ? `${data.page_count} pages` : null,
  ].filter(Boolean);
  if (extras.length) {
    metaCol.appendChild(el('p', 'issue-extras', extras.join(' · ')));
  }

  layout.append(coverCol, metaCol);
  contentWrap.appendChild(layout);

  // ── Prev / Next navigation ──
  if (data.prev_issue_id || data.next_issue_id) {
    contentWrap.appendChild(buildIssueNav(data));
  }

  page.appendChild(contentWrap);
  return page;
}

// ── Status toggle button ──────────────────────────────────────────────────────

function buildStatusToggle(data, onChange) {
  const btn = el('button', 'btn-status-toggle');

  function sync() {
    if (data.read_status === 'read') {
      btn.textContent = '✓ Read';
      btn.classList.add('is-read');
    } else {
      btn.textContent = 'Mark as Read';
      btn.classList.remove('is-read');
    }
  }
  sync();

  btn.addEventListener('click', async () => {
    const next     = data.read_status === 'read' ? 'unread' : 'read';
    const endpoint = next === 'read'
      ? `/progress/${data.id}/mark-read`
      : `/progress/${data.id}/mark-unread`;
    try {
      await apiFetch(endpoint, { method: 'POST' });
      data.read_status = next;
      sync();
      if (onChange) onChange();
    } catch (_) {}
  });

  return btn;
}

// ── Favorite toggle + star rating (standalone, independent of multi-select) ───
// Both reuse the same bulk endpoints with a 1-item issue_ids list — one code
// path for multi-select and single-issue use, no separate endpoints needed.

function buildFavoriteToggle(data, badgeEl) {
  const btn = el('button', 'btn-favorite-toggle');

  function sync() {
    btn.textContent = data.favorites ? '★ Favourited' : '☆ Add to Favourites';
    btn.classList.toggle('is-favorite', !!data.favorites);
    if (badgeEl) badgeEl.hidden = !data.favorites;
  }
  sync();

  btn.addEventListener('click', async () => {
    const endpoint = data.favorites ? '/progress/bulk/unfavorite' : '/progress/bulk/favorite';
    try {
      await apiFetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ issue_ids: [data.id] }),
      });
      data.favorites = !data.favorites;
      sync();
    } catch (_) {}
  });

  return btn;
}

// Reading Queue toggle — mirrors buildFavoriteToggle's bulk-with-one-id style.
function buildQueueReadingToggle(data) {
  const btn = el('button', 'btn-queue-reading-toggle');

  function sync() {
    btn.textContent = data.queued_for_reading ? '📖 Queued' : '📖 Add to Reading Queue';
    btn.classList.toggle('is-queued-reading', !!data.queued_for_reading);
  }
  sync();

  btn.addEventListener('click', async () => {
    const endpoint = data.queued_for_reading
      ? '/progress/bulk/unqueue-reading'
      : '/progress/bulk/queue-reading';
    try {
      await apiFetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ issue_ids: [data.id] }),
      });
      data.queued_for_reading = !data.queued_for_reading;
      sync();
    } catch (_) {}
  });

  return btn;
}

// Single-issue toggle for /issue/{id} — mirrors buildStatusToggle's style
// (dedicated single-issue endpoints), not buildFavoriteToggle's
// bulk-with-one-id style; both patterns already coexist on this page.
function buildFlagReviewToggle(data, badgeEl) {
  const btn = el('button', 'btn-flag-review-toggle');

  function sync() {
    btn.textContent = data.flagged_for_review ? 'Flagged' : 'Flag for Review';
    btn.classList.toggle('is-flagged-review', !!data.flagged_for_review);
    if (badgeEl) badgeEl.hidden = !data.flagged_for_review;
  }
  sync();

  btn.addEventListener('click', async () => {
    const next     = !data.flagged_for_review;
    const endpoint = next
      ? `/progress/${data.id}/flag-review`
      : `/progress/${data.id}/unflag-review`;
    try {
      await apiFetch(endpoint, { method: 'POST' });
      data.flagged_for_review = next;
      sync();
    } catch (_) {}
  });

  return btn;
}

function buildRatingControl(data) {
  const wrap = el('div', 'rating-control');

  function sync() {
    wrap.querySelectorAll('.rating-star').forEach(s => {
      s.classList.toggle('is-filled', Number(s.dataset.value) <= (data.personal_rating || 0));
    });
  }

  for (let i = 1; i <= 5; i++) {
    const star = el('button', 'rating-star', '★');
    star.type = 'button';
    star.dataset.value = i;
    star.dataset.tooltip = 'Rate this issue 1–5 stars; click again to clear';
    star.addEventListener('click', async () => {
      // Clicking the already-highlighted star clears to Unrated (BUG-009).
      const newRating = data.personal_rating === i ? 0 : i;
      try {
        await apiFetch('/progress/bulk/rate', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ issue_ids: [data.id], rating: newRating }),
        });
        data.personal_rating = newRating;
        sync();
      } catch (_) {}
    });
    wrap.appendChild(star);
  }
  attachRatingHoverPreview(wrap);
  sync();

  return wrap;
}

// ── Prev / Next issue navigation ──────────────────────────────────────────────

function buildIssueNav(data) {
  const nav = el('div', 'issue-nav');

  if (data.prev_issue_id) {
    const prev  = el('a', 'nav-issue-btn nav-prev', '← Previous');
    prev.href   = `/issue/${data.prev_issue_id}`;
    nav.appendChild(prev);
  } else {
    nav.appendChild(el('span', 'nav-placeholder'));
  }

  const seriesLink  = el('a', 'nav-series-link', data.series);
  seriesLink.href   = data.format_group === 'Singles' ? '/' : `/series/${data.id}`;
  nav.appendChild(seriesLink);

  if (data.next_issue_id) {
    const next  = el('a', 'nav-issue-btn nav-next', 'Next →');
    next.href   = `/issue/${data.next_issue_id}`;
    nav.appendChild(next);
  } else {
    nav.appendChild(el('span', 'nav-placeholder'));
  }

  return nav;
}
