'use strict';
// The A-Z rail down the right of a browse screen, and the sums behind the page number box (v2.14 Item 4).
// Styles are in css/style.css (.az-rail, .az-target).

const AZ_LETTERS = ['#', ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'];

/** The rail letter for a title's sort key: its first letter without accents, or '#'. */
function azLetter(sortKey) {
  const first = String(sortKey || '').normalize('NFD').charAt(0).toUpperCase();
  return first >= 'A' && first <= 'Z' ? first : '#';
}

/** The rail from top to bottom, running the same way as the list. */
function azRailOrder(desc) {
  return desc ? [...AZ_LETTERS].reverse() : [...AZ_LETTERS];
}

/** The page asked for in the page box, held within 1..total; null if it isn't a page number. */
function pageBoxTarget(text, total) {
  if (!/^\s*\d+\s*$/.test(text)) return null;
  return Math.min(total, Math.max(1, parseInt(text, 10)));
}

/**
 * Fill [rail] for a list whose items have these letters, in list order, or hide it when there
 * is only one letter to jump to. `here` holds the letters on the page shown.
 */
function showAzRail(rail, { letters, here = [], desc = false, onJump }) {
  const present = new Set(letters);
  if (present.size < 2) {
    hideAzRail(rail);
    return;
  }
  const onPage = new Set(here);
  rail.replaceChildren(...azRailOrder(desc).map(letter => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = letter;
    button.dataset.letter = letter;
    button.setAttribute('aria-label', letter === '#' ? 'Jump to numbers and symbols' : `Jump to ${letter}`);
    if (onPage.has(letter)) button.className = 'az-here';
    if (!present.has(letter)) button.disabled = true;
    else button.addEventListener('click', () => onJump(letter));
    return button;
  }));
  rail.hidden = false;
  document.body.classList.add('has-az-rail');
}

function hideAzRail(rail) {
  if (!rail) return;
  rail.hidden = true;
  rail.replaceChildren();
  document.body.classList.remove('has-az-rail');
}

/** Scroll to the first card under [letter] in [grid], ring it and light the letter. */
function jumpToAzCard(grid, rail, letter) {
  const card = grid.querySelector(`[data-az="${letter}"]`);
  if (!card) return;
  grid.querySelectorAll('.az-target').forEach(c => c.classList.remove('az-target'));
  card.classList.add('az-target');
  rail.querySelectorAll('button').forEach(b => b.classList.toggle('az-picked', b.dataset.letter === letter));
  card.scrollIntoView({ block: 'start' });
}

if (typeof module !== 'undefined') module.exports = { azLetter, azRailOrder, pageBoxTarget };
