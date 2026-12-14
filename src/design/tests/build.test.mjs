// The style generator and the drift guard (dev/docs/STYLE_SPEC.md).
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  compareColours,
  cssLines,
  dartLines,
  findColours,
  iconDartFile,
  iconJsxLines,
  iconWebFile,
  problems,
  pruneBaseline,
  replaceRegion,
} from '../build.mjs';

const tokens = {
  canvas: { dark: '#0d0e10', light: '#d2edf5', web: '--bg', launcher: '--bg', mobile: 'canvas' },
  accent: { dark: '#0a5fff', web: ['--accent', '--blue'], launcher: '--accent', mobile: 'accent' },
  textMuted: {
    dark: '#8a909c',
    light: '#5a606a',
    web: '--text-3',
    desktop: '--text-muted',
    except: { web: { dark: '#5e6470', light: '#888e98' } },
  },
  onAccent: { dark: '#ffffff', web: '--on-accent', webBase: true },
  radius: { type: 'radius', dark: '6px', mobile: 'radiusSm' },
  dur: { type: 'duration', dark: '0.18s', mobile: 'railDuration' },
  ease: { type: 'curve', dark: 'cubic-bezier(0.4, 0, 0.2, 1)', mobile: 'railCurve' },
  lift: { type: 'lift', dark: 'translateY(-3px)', mobile: 'lift' },
  blob: { type: 'number', dark: '0.14', light: '0.10', mobile: 'pagebgBlobOpacity' },
};

test('a region is replaced, keeping its indentation and line endings', () => {
  const before = 'a {\r\n  /* tokens:web-dark */\r\n  old\r\n  /* end tokens */\r\n}\r\n';
  assert.equal(
    replaceRegion(before, 'web-dark', ['--bg: #000;', '--fg: #fff;']),
    'a {\r\n  /* tokens:web-dark */\r\n  --bg: #000;\r\n  --fg: #fff;\r\n  /* end tokens */\r\n}\r\n',
  );
});

test('every region of the same name is replaced', () => {
  const one = '// tokens:x\nold\n// end tokens\n';
  assert.equal(replaceRegion(one + one, 'x', ['new']), '// tokens:x\nnew\n// end tokens\n'.repeat(2));
});

test('a missing region is an error, not a silent skip', () => {
  assert.throws(() => replaceRegion('a {}\n', 'web-dark', []), /web-dark/);
});

test('each app gets its own names, and its own value where it differs', () => {
  assert.deepEqual(cssLines(tokens, 'web', 'dark'), [
    '--bg: #0d0e10;',
    '--accent: #0a5fff;',
    '--blue: #0a5fff;',
    '--text-3: #5e6470;',
  ]);
  assert.deepEqual(cssLines(tokens, 'web', 'base'), ['--on-accent: #ffffff;']);
  assert.deepEqual(cssLines(tokens, 'desktop', 'dark'), ['--text-muted: #8a909c;']);
});

test('the second theme holds only what changes', () => {
  assert.deepEqual(cssLines(tokens, 'web', 'light'), ['--bg: #d2edf5;', '--text-3: #888e98;']);
});

test('the Launcher starts from light, so its dark block holds what changes', () => {
  assert.deepEqual(cssLines(tokens, 'launcher', 'light'), ['--bg: #d2edf5;', '--accent: #0a5fff;']);
  assert.deepEqual(cssLines(tokens, 'launcher', 'dark'), ['--bg: #0d0e10;']);
});

test('Dart gets colours, numbers, radii and motion in its own forms', () => {
  assert.deepEqual(dartLines(tokens, 'light'), [
    'canvas: Color(0xFFD2EDF5),',
    'accent: Color(0xFF0A5FFF),',
    'pagebgBlobOpacity: 0.10,',
  ]);
  assert.deepEqual(dartLines(tokens, 'radius'), ['static const radiusSm = 6.0;']);
  assert.deepEqual(dartLines(tokens, 'motion'), [
    'static const railDuration = Duration(milliseconds: 180);',
    'static const railCurve = Cubic(0.4, 0, 0.2, 1);',
    'static const lift = 3.0;',
  ]);
});

const icons = {
  home: { body: '<path d="M1 1"/>', size: 18, component: 'HomeIcon', file: 'shell' },
  check: { body: '<path d="M2 2"/>', size: 15, width: 2.2, component: 'Check', file: 'reader' },
};

test('desktop icons become components in their own file', () => {
  assert.deepEqual(iconJsxLines(icons, 'reader'), [
    'export const Check = ({ size = 15 }: { size?: number }) => <Icon size={size} width={2.2}><path d="M2 2"/></Icon>;',
  ]);
});

test('mobile icons are whole SVG pictures, drawn in the current colour', () => {
  const dart = iconDartFile(icons);
  assert.match(dart, /static const home = '<svg [^']*stroke="currentColor" stroke-width="1\.8"[^']*<path d="M1 1"\/><\/svg>';/);
  assert.match(dart, /static const check = '<svg [^']*stroke-width="2\.2"/);
  assert.match(dart, /'home': home,/);
});

test('typed colours are found in each kind of file', () => {
  assert.deepEqual(findColours('a { color: #FFF; b: rgba(0, 0, 0, 0.5); c: white }', 'css'), [
    '#fff',
    'rgba(0, 0, 0, 0.5)',
    'white',
  ]);
  assert.deepEqual(findColours('c: Color(0xFF000000), d: Colors.white70, e: Colors.transparent', 'dart'), [
    'color(0xff000000)',
    'colors.white70',
  ]);
  assert.deepEqual(findColours('<p style="color: red">black ink: white paper</p>', 'html'), ['red']);
  assert.deepEqual(findColours("el.style.background = '#112233';", 'js'), ['#112233']);
});

test('things that only look like colours are left alone', () => {
  assert.deepEqual(findColours('&#127; a[href="#add-btn"] { white-space: nowrap }', 'css'), []);
  assert.deepEqual(findColours('/* was #fff */\nx = 1; // #abc\n<!-- #def -->', 'js'), []);
  assert.deepEqual(findColours('const c = var(--accent);', 'ts'), []);
  assert.deepEqual(findColours('x(); // was #abc\r\ny(); // #def\r\n', 'js'), []);
  assert.deepEqual(findColours('final c = AppColors.of(context); AppColors.dark', 'dart'), []);
});

test('a new typed colour fails, and one that has gone must leave the list', () => {
  const baseline = { 'a.css': { '#fff': 1, '#000': 2 } };
  assert.deepEqual(compareColours({ 'a.css': { '#fff': 1, '#000': 2 } }, baseline), { added: [], stale: [] });
  assert.deepEqual(compareColours({ 'a.css': { '#fff': 2, '#000': 2 }, 'b.css': { red: 1 } }, baseline), {
    added: ['a.css: #fff', 'b.css: red'],
    stale: [],
  });
  assert.deepEqual(compareColours({ 'a.css': { '#fff': 1, '#000': 1 } }, baseline).stale, ['a.css: #000']);
});

test('the allow-list can shrink but never grow', () => {
  const baseline = { 'a.css': { '#fff': 2 }, 'gone.css': { red: 1 } };
  assert.deepEqual(pruneBaseline(baseline, { 'a.css': { '#fff': 1, '#123': 1 } }), { 'a.css': { '#fff': 1 } });
});

test('this repository has nothing out of date and no new typed colour', () => {
  assert.deepEqual(problems(fileURLToPath(new URL('../../../', import.meta.url))), []);
});

const marks = {
  disc: { dark: 'rgba(0, 0, 0, 0.62)', web: '--dg-disc', mark: 'discDark' },
  star: { dark: '#f0c419', desktop: ['--favourite-gold', '--dg-star'], mobile: 'favouriteGold', mark: 'star' },
  size: { type: 'size', dark: '20px', web: '--dg-mark', mark: 'size' },
};

test('cover-mark values reach Dart as theme-neutral constants', () => {
  assert.deepEqual(dartLines(marks, 'marks'), [
    'static const discDark = Color(0x9E000000);',
    'static const star = Color(0xFFF0C419);',
    'static const size = 20.0;',
  ]);
  assert.deepEqual(dartLines(marks, 'dark'), ['favouriteGold: Color(0xFFF0C419),']);
});

test('one value can have two names in an app', () => {
  assert.deepEqual(cssLines(marks, 'desktop', 'dark'), ['--favourite-gold: #f0c419;', '--dg-star: #f0c419;']);
});

const filled = { star: { body: '<path d="M3 3"/>', size: 13, fill: true, component: 'StarIcon', file: 'shell' } };

test('a filled icon is filled in all three apps', () => {
  assert.match(iconJsxLines(filled, 'shell')[0], /<Icon size=\{size\} fill>/);
  assert.match(iconDartFile(filled), /fill="currentColor"/);
  assert.match(iconWebFile(filled), /const DG_ICONS = \{\n  star: '<svg [^']*fill="currentColor"[^']*<path d="M3 3"\/><\/svg>',\n\};/);
});

test('a size or a number the mobile app themes is written into its palette as a number', () => {
  const tokens = {
    blur: { type: 'size', dark: '2px', light: '3px', mobile: 'backdropBlur' },
    fade: { type: 'number', dark: '0.18', light: '0.5', mobile: 'backdropOpacity' },
  };
  assert.deepEqual(dartLines(tokens, 'dark'), ['backdropBlur: 2.0,', 'backdropOpacity: 0.18,']);
  assert.deepEqual(dartLines(tokens, 'light'), ['backdropBlur: 3.0,', 'backdropOpacity: 0.5,']);
});
