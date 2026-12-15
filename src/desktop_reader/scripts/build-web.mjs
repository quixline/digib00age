// Builds the web's reader into src/frontend (js/reader-app.js, css/reader-app.css).
//   node scripts/build-web.mjs           write them
//   node scripts/build-web.mjs --check   change nothing; fail if what is committed isn't what the source builds
import { mkdtempSync, readFileSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { argv, exit } from 'node:process';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';

const here = dirname(fileURLToPath(import.meta.url));
const app = resolve(here, '..');
const frontend = resolve(app, '..', 'frontend');
const FILES = ['js/reader-app.js', 'css/reader-app.css'];
const check = argv.includes('--check');
// Git may have changed the line endings of the committed copy on this machine; only the text is compared.
const text = (path) => readFileSync(path, 'utf8').replaceAll('\r\n', '\n');

const out = check ? mkdtempSync(join(tmpdir(), 'reader-web-')) : frontend;
try {
  await build({ configFile: join(app, 'vite.web.config.ts'), root: app, logLevel: 'warn', build: { outDir: out, emptyOutDir: false } });
  if (check) {
    const stale = FILES.filter((file) => !existsSync(join(frontend, file)) || text(join(frontend, file)) !== text(join(out, file)));
    if (stale.length) {
      console.error(`The web reader is out of date: ${stale.map((f) => `src/frontend/${f}`).join(', ')}. Run: npm run build:web (in src/desktop_reader)`);
      exit(1);
    }
    console.log('The web reader is up to date.');
  } else {
    console.log(`Built ${FILES.map((f) => `src/frontend/${f}`).join(' and ')}.`);
  }
} finally {
  if (check) rmSync(out, { recursive: true, force: true });
}
