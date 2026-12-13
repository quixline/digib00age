// The comics the Reader Launcher downloads to hand to a reader. They are removed about a day after their last use, so the
// Desktop Reader keeps the place in one but never lists it (BUG-085).

// `digib00age-reader/comic-…/<file>`: the Launcher's downloads folder (in the temp folder on Windows, the cache folder on
// Linux) and the folder it gives each comic. `reader_launcher/src/main/download.ts` decides both; the test builds its
// paths with that code.
const DOWNLOAD = /[\\/]digib00age-reader[\\/]comic-[^\\/]+[\\/][^\\/]+$/i;

export function isLauncherDownload(path: string): boolean {
  return DOWNLOAD.test(path);
}
