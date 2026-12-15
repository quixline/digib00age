// One source for the look (dev/docs/STYLE_SPEC.md): tokens.json and icons.json are written into
// each app's own files, between "tokens:<name>" and "end tokens" marker lines. The outputs are
// committed, so installing the server still needs no Node.
//
//   node src/design/build.mjs           write the outputs, and drop allow-list entries that have gone
//   node src/design/build.mjs --check   change nothing; fail if out of date or a colour was typed in
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { argv, exit } from 'node:process';
import { fileURLToPath, pathToFileURL } from 'node:url';

// The theme an app starts in. Its other block holds only what changes.
const DEFAULT_THEME = { web: 'dark', desktop: 'dark', launcher: 'light', mobile: 'dark' };

const valueFor = (token, app, theme) => token.except?.[app]?.[theme] ?? token[theme] ?? token.dark;

/** CSS declarations for one block: a theme, or the web's theme-neutral 'base'. */
export function cssLines(tokens, app, block) {
  const theme = block === 'base' ? 'dark' : block;
  const lines = [];
  for (const token of Object.values(tokens)) {
    if (!token[app]) continue;
    const inBase = app === 'web' && token.webBase === true;
    if (block === 'base' ? !inBase : block === DEFAULT_THEME[app] && inBase) continue;
    if (block !== 'base' && block !== DEFAULT_THEME[app]) {
      if (valueFor(token, app, theme) === valueFor(token, app, DEFAULT_THEME[app])) continue;
    }
    for (const name of [token[app]].flat()) lines.push(`${name}: ${valueFor(token, app, theme)};`);
  }
  return lines;
}

const byte = (n) => Math.round(n).toString(16).padStart(2, '0');

function dartColour(value) {
  let argb;
  if (value.startsWith('rgba')) {
    const [r, g, b, a] = value.slice(value.indexOf('(') + 1, -1).split(',').map(Number);
    argb = [a * 255, r, g, b].map(byte).join('');
  } else {
    const hex = value.slice(1);
    argb = `ff${hex.length === 3 ? [...hex].map((c) => c + c).join('') : hex}`;
  }
  return `Color(0x${argb.toUpperCase()})`;
}

const DART = {
  radius: (v) => `${Number.parseFloat(v).toFixed(1)}`,
  duration: (v) => `Duration(milliseconds: ${Math.round(Number.parseFloat(v) * 1000)})`,
  curve: (v) => `Cubic(${v.slice(v.indexOf('(') + 1, -1)})`,
  lift: (v) => `${Math.abs(Number.parseFloat(v.slice(v.indexOf('(') + 1))).toFixed(1)}`,
};

/** Dart lines: a palette ('dark' or 'light'), or the 'radius', 'motion' or cover 'marks' constants. */
export function dartLines(tokens, block) {
  if (block === 'marks') {
    return Object.values(tokens)
      .filter((token) => token.mark)
      .map((token) => {
        const value = token.type === 'size' ? Number.parseFloat(token.dark).toFixed(1) : dartColour(token.dark);
        return `static const ${token.mark} = ${value};`;
      });
  }
  const groups = { radius: ['radius'], motion: ['duration', 'curve', 'lift'] };
  return Object.values(tokens)
    .filter((token) => token.mobile)
    .filter((token) => (groups[block] ? groups[block].includes(token.type) : !token.type || token.type === 'number' || token.type === 'size'))
    .map((token) => {
      if (groups[block]) return `static const ${token.mobile} = ${DART[token.type](token.dark)};`;
      const value = valueFor(token, 'mobile', block);
      if (token.type === 'size') return `${token.mobile}: ${Number.parseFloat(value).toFixed(1)},`;
      return `${token.mobile}: ${token.type === 'number' ? value : dartColour(value)},`;
    });
}

export function iconJsxLines(icons, file) {
  return Object.values(icons)
    .filter((icon) => icon.file === file)
    .map((icon) => {
      const width = icon.width ? ` width={${icon.width}}` : '';
      const fill = icon.fill ? ' fill' : '';
      return `export const ${icon.component} = ({ size = ${icon.size} }: { size?: number }) => <Icon size={size}${width}${fill}>${icon.body}</Icon>;`;
    });
}

const picture = (icon, extra = '') =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"${extra} fill="${icon.fill ? 'currentColor' : 'none'}" stroke="currentColor" ` +
  `stroke-width="${icon.width ?? 1.8}" stroke-linecap="round" stroke-linejoin="round">${icon.body}</svg>`;

export function iconWebFile(icons) {
  return [
    "// Generated from src/design/icons.json by src/design/build.mjs. Don't edit.",
    'const DG_ICONS = {',
    ...Object.entries(icons).map(([name, icon]) => `  ${name}: '${picture(icon, ' aria-hidden="true"')}',`),
    '};',
    '',
  ].join('\n');
}

export function iconDartFile(icons) {
  const names = Object.keys(icons);
  return [
    '// Generated from src/design/icons.json by src/design/build.mjs. Don\'t edit.',
    '/// The shared icons, as SVG. Draw one with DigIcon.',
    'abstract final class DigIcons {',
    ...names.map((name) => `  static const ${name} = '${picture(icons[name])}';`),
    '',
    '  static const all = <String, String>{',
    ...names.map((name) => `    '${name}': ${name},`),
    '  };',
    '}',
    '',
  ].join('\n');
}

const MARKED = /^([ \t]*)(\/\*|\/\/) tokens:([\w-]+)(?: \*\/)?\r?$/;
const END = /^[ \t]*(\/\*|\/\/) end tokens(?: \*\/)?\r?$/;

/** Calls back with each region's name, indentation and old lines; the result replaces them. */
function mapRegions(text, change) {
  const eol = text.includes('\r\n') ? '\r\n' : '\n';
  const out = [];
  let open = null;
  for (const line of text.split('\n').map((l) => l.replace(/\r$/, ''))) {
    if (open && END.test(line)) {
      out.push(...change(open.name, open.indent, open.lines), line);
      open = null;
    } else if (open) {
      open.lines.push(line);
    } else {
      out.push(line);
      const start = MARKED.exec(line);
      if (start) open = { indent: start[1], name: start[3], lines: [] };
    }
  }
  if (open) throw new Error(`region ${open.name} has no end`);
  return out.join(eol);
}

export function replaceRegion(text, name, lines) {
  let found = false;
  const result = mapRegions(text, (region, indent, old) => {
    if (region !== name) return old;
    found = true;
    return lines.map((line) => indent + line);
  });
  if (!found) throw new Error(`no "tokens:${name}" region`);
  return result;
}

const NAMED = /(?<![-\w.#])(white|black|red|green|blue|yellow|orange|gold|gr[ae]y|silver)(?![-\w(])/gi;

/** Every colour typed into a file, lower-cased, in the order it appears. */
export function findColours(text, kind) {
  // "image/*" is not the start of a comment, so a comment can't follow a letter.
  let code = text.replace(/(?<![\w])\/\*[\s\S]*?\*\//g, ' ').replace(/<!--[\s\S]*?-->/g, ' ');
  if (kind !== 'css') code = code.replace(/(^|\s)\/\/.*$/gm, '$1');
  const found = [];
  const collect = (pattern, part, from, group = 0) => {
    for (const match of part.matchAll(pattern)) found.push([from + match.index, match[group].toLowerCase()]);
  };
  if (kind === 'dart') {
    collect(/Color\(0x[0-9a-fA-F]+\)|Color\.from\w*\([^)]*\)|(?<!\w)Colors\.(?!transparent\b)\w+/g, code, 0);
  } else {
    collect(/(?<![&\w])#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})(?![\w-])/g, code, 0);
    collect(/\b(?:rgba?|hsla?)\((?:[^()]|\([^()]*\))*\)/g, code, 0);
  }
  // Colour names are only looked for where CSS is: elsewhere they are ordinary words.
  const styles = [];
  if (kind === 'css') styles.push([code, 0]);
  if (kind === 'html') {
    for (const m of code.matchAll(/<style[^>]*>([\s\S]*?)<\/style>|style="([^"]*)"/g)) {
      styles.push([m[1] ?? `x:${m[2]}`, m.index]);
    }
  }
  for (const [css, from] of styles) {
    for (const value of css.matchAll(/:\s*([^;{}]+)/g)) collect(NAMED, value[1], from + value.index, 1);
  }
  return found.sort((a, b) => a[0] - b[0]).map(([, colour]) => colour);
}

export function compareColours(found, baseline) {
  const added = [];
  const stale = [];
  for (const file of new Set([...Object.keys(found), ...Object.keys(baseline)])) {
    const now = found[file] ?? {};
    const allowed = baseline[file] ?? {};
    for (const colour of new Set([...Object.keys(now), ...Object.keys(allowed)])) {
      const count = now[colour] ?? 0;
      if (count > (allowed[colour] ?? 0)) added.push(`${file}: ${colour}`);
      if (count < (allowed[colour] ?? 0)) stale.push(`${file}: ${colour}`);
    }
  }
  return { added, stale };
}

export function pruneBaseline(baseline, found) {
  const pruned = {};
  for (const [file, colours] of Object.entries(baseline)) {
    const kept = Object.entries(colours)
      .map(([colour, count]) => [colour, Math.min(count, found[file]?.[colour] ?? 0)])
      .filter(([, count]) => count > 0);
    if (kept.length) pruned[file] = Object.fromEntries(kept);
  }
  return pruned;
}

const DESKTOP = 'src/desktop_reader/src/renderer/src';
const BASELINE = 'src/design/colour-baseline.json';
const ICONS_DART = 'src/flutter_app/lib/theme/icons.g.dart';
const ICONS_WEB = 'src/frontend/js/shared/icons.js';
// Shared by the web and the desktop reader. The desktop imports the source; the web serves this copy.
const COMPONENTS = 'src/design/components.css';
const COMPONENTS_WEB = 'src/frontend/css/components.css';
const SCANNED = [
  'src/design',
  'src/frontend',
  'src/desktop_reader/src',
  'src/reader_launcher/src',
  'src/electron_shared',
  'src/flutter_app/lib',
];

/** Each generated file's regions and what goes in them. */
function targets(tokens, icons) {
  const css = (app, ...blocks) =>
    Object.fromEntries(blocks.map((block) => [`${app}-${block}`, cssLines(tokens, app, block)]));
  return {
    'src/frontend/css/tokens-base.css': css('web', 'base'),
    'src/frontend/css/tokens-dark.css': css('web', 'dark'),
    'src/frontend/css/tokens-light.css': css('web', 'light'),
    [`${DESKTOP}/theme.css`]: css('desktop', 'dark', 'light'),
    'src/reader_launcher/src/renderer/src/style.css': css('launcher', 'light', 'dark'),
    'src/flutter_app/lib/theme/tokens.dart': {
      'palette-dark': dartLines(tokens, 'dark'),
      'palette-light': dartLines(tokens, 'light'),
      radius: dartLines(tokens, 'radius'),
      motion: dartLines(tokens, 'motion'),
      marks: dartLines(tokens, 'marks'),
    },
    [`${DESKTOP}/shell/icons.tsx`]: { 'icons-shell': iconJsxLines(icons, 'shell') },
    [`${DESKTOP}/reader/icons.tsx`]: { 'icons-reader': iconJsxLines(icons, 'reader') },
  };
}

const read = (root, path) => readFileSync(join(root, path), 'utf8');

function outputs(root) {
  const tokens = JSON.parse(read(root, 'src/design/tokens.json'));
  const icons = JSON.parse(read(root, 'src/design/icons.json'));
  const files = Object.entries(targets(tokens, icons)).map(([path, regions]) => {
    const text = read(root, path);
    const content = Object.entries(regions).reduce((t, [name, lines]) => replaceRegion(t, name, lines), text);
    return { path, text, content };
  });
  const whole = (path, content) => {
    const old = existsSync(join(root, path)) ? read(root, path) : '';
    // git may check the file out with Windows line endings.
    const lines = content.replaceAll('\r\n', '\n');
    files.push({ path, text: old, content: old.includes('\r\n') ? lines.replaceAll('\n', '\r\n') : lines });
  };
  whole(ICONS_DART, iconDartFile(icons));
  whole(ICONS_WEB, iconWebFile(icons));
  whole(COMPONENTS_WEB, `/* Generated from ${COMPONENTS} by src/design/build.mjs. Don't edit. */\n${read(root, COMPONENTS)}`);
  return files;
}

/** The typed colours in every front end, outside the generated regions. */
function typedColours(root) {
  const generated = new Set(Object.keys(targets({}, {})));
  const found = {};
  for (const folder of SCANNED) {
    for (const entry of readdirSync(join(root, folder), { recursive: true, withFileTypes: true })) {
      const kind = /\.(css|html|js|mjs|json|ts|tsx|dart)$/.exec(entry.name)?.[1];
      if (!entry.isFile() || !kind || entry.name.endsWith('.g.dart')) continue;
      const path = join(entry.parentPath, entry.name).slice(join(root).length).replaceAll('\\', '/').replace(/^\//, '');
      if (/\/(node_modules|tests)\//.test(path)) continue;
      // tokens.json is where colours are meant to be; the web's components.css is a copy.
      if (path.startsWith('src/design/') && path !== COMPONENTS) continue;
      if (path === COMPONENTS_WEB) continue;
      // The web reader's script and stylesheet are built from desktop_reader's reader sources, which are scanned.
      if (path === 'src/frontend/js/reader-app.js' || path === 'src/frontend/css/reader-app.css') continue;
      let text = read(root, path);
      if (generated.has(path)) text = mapRegions(text, () => []);
      for (const colour of findColours(text, kind)) {
        found[path] ??= {};
        found[path][colour] = (found[path][colour] ?? 0) + 1;
      }
    }
  }
  return Object.fromEntries(Object.entries(found).sort(([a], [b]) => a.localeCompare(b)));
}

export function problems(root) {
  const list = outputs(root)
    .filter((file) => file.content !== file.text)
    .map((file) => `${file.path} is out of date: run node src/design/build.mjs`);
  const baseline = existsSync(join(root, BASELINE)) ? JSON.parse(read(root, BASELINE)) : {};
  const { added, stale } = compareColours(typedColours(root), baseline);
  list.push(...added.map((c) => `typed colour, use a token from src/design/tokens.json: ${c}`));
  list.push(...stale.map((c) => `no longer there, run node src/design/build.mjs: ${c}`));
  return list;
}

function write(root) {
  for (const file of outputs(root)) {
    mkdirSync(dirname(join(root, file.path)), { recursive: true });
    if (file.content !== file.text) writeFileSync(join(root, file.path), file.content);
  }
  const found = typedColours(root);
  // The list is made once. After that it only loses entries.
  const list = existsSync(join(root, BASELINE)) ? pruneBaseline(JSON.parse(read(root, BASELINE)), found) : found;
  writeFileSync(join(root, BASELINE), `${JSON.stringify(list, null, 2)}\n`);
}

if (argv[1] && import.meta.url === pathToFileURL(argv[1]).href) {
  const root = fileURLToPath(new URL('../../', import.meta.url));
  if (argv.includes('--check')) {
    const list = problems(root);
    for (const line of list) console.error(line);
    exit(list.length ? 1 : 0);
  }
  write(root);
}
