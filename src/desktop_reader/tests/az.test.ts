// The A-Z rail and the page number box (v2.14 Item 5). The rules are the web's (SPEC.md §20.13).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { azLetter, azRail, pageBoxTarget, pageOfLetter } from '../src/renderer/src/browse/az.ts';

test("a title's letter ignores a leading quote and The, A or An, as sorting does", () => {
  assert.equal(azLetter('The Amber Run'), 'A');
  assert.equal(azLetter('A Mosaic'), 'M');
  assert.equal(azLetter("'Zenith'"), 'Z');
  assert.equal(azLetter('Theory'), 'T');
});

test('numbers and symbols go under #, and an accented letter with its plain one', () => {
  assert.equal(azLetter('2000 AD'), '#');
  assert.equal(azLetter(''), '#');
  assert.equal(azLetter('Élan'), 'E');
});

test('the rail runs # then A to Z, marking the letters that have titles', () => {
  const rail = azRail(['#', 'B', 'B'], false);
  assert.ok(rail);
  assert.equal(rail.length, 27);
  assert.deepEqual(rail.slice(0, 3), [
    { letter: '#', present: true },
    { letter: 'A', present: false },
    { letter: 'B', present: true },
  ]);
});

test('the rail turns over for Z-A', () => {
  const rail = azRail(['Z', 'A'], true);
  assert.ok(rail);
  assert.deepEqual([rail[0].letter, rail[26].letter], ['Z', '#']);
});

test('with one letter or none there is nothing to jump to, so no rail', () => {
  assert.equal(azRail([], false), null);
  assert.equal(azRail(['L', 'L', 'L'], false), null);
});

test('a letter goes to the page holding its first title', () => {
  const letters = ['A', 'A', 'A', 'B', 'B', 'C'];
  assert.equal(pageOfLetter(letters, 'A', 2), 1);
  assert.equal(pageOfLetter(letters, 'B', 2), 2);
  assert.equal(pageOfLetter(letters, 'C', 2), 3);
});

test('a typed page number is held to the pages there are', () => {
  assert.equal(pageBoxTarget('7', 13), 7);
  assert.equal(pageBoxTarget('99', 13), 13);
  assert.equal(pageBoxTarget('0', 13), 1);
  for (const text of ['', 'seven', '-2', '2.5']) assert.equal(pageBoxTarget(text, 13), null, text);
});
