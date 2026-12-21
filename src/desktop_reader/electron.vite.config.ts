import { defineConfig } from 'electron-vite';

export default defineConfig({
  main: {},
  preload: {
    // A sandboxed renderer can only load a CommonJS preload script.
    // Two: the app's window, and the hidden one that shrinks covers (library/cover-window.ts).
    build: {
      rollupOptions: {
        input: { index: 'src/preload/index.ts', cover: 'src/preload/cover.ts' },
        output: { format: 'cjs', entryFileNames: '[name].cjs' },
      },
    },
  },
  // Preact stands in for React: the compiler turns JSX into Preact calls.
  renderer: {
    oxc: { jsx: { runtime: 'automatic', importSource: 'preact' } },
    // The page's policy allows nothing but its own files, so small fonts and images must not become data: URLs.
    build: { assetsInlineLimit: 0 },
  },
});
