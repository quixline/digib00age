// The web's reader: the Desktop Reader's reader view built as one script and one stylesheet for src/frontend, which are
// committed so installing the server needs no Node (`npm run build:web`; `npm run check:web` fails if they are out of date).
import { defineConfig } from 'vite';

export default defineConfig({
  oxc: { jsx: { runtime: 'automatic', importSource: 'preact' } },
  publicDir: false,
  build: {
    outDir: process.env.READER_WEB_OUT ?? '../frontend',
    emptyOutDir: false,
    lib: { entry: 'src/web/main.tsx', formats: ['iife'], name: 'DgbReader', fileName: () => 'js/reader-app.js', cssFileName: 'css/reader-app' },
    // The page's own style.css has no use for fonts or images from here.
    assetsInlineLimit: 0,
  },
});
