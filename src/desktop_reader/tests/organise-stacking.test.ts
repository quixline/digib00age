import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

// Every direct child of a series or issue page is lifted to z-index 1, so each is its own layer and a later one
// paints over an earlier one. The organising bar's open lists must sit above the comics that come after it.
const css = readFileSync(new URL('../src/renderer/src/browse/detail.css', import.meta.url), 'utf8');

test('the series page lifts the organising bar above the comics under it', () => {
  const lifted = /\.detail > \*:not\(\.backdrop\)\s*\{[^}]*z-index:\s*(\d+)/.exec(css);
  const bar = /\.detail > \.organise\s*\{[^}]*z-index:\s*(\d+)/.exec(css);
  assert.ok(lifted && bar, 'both rules are in detail.css');
  assert.ok(Number(bar[1]) > Number(lifted[1]));
});
