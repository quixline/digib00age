import type { OpenComic } from '../../../shared/types.ts';
import { readerHost } from './host.ts';

/** The address a page's picture is read from: a file the app opened, or an issue on the server (on the web, the page's own). */
export const pageUrl = (comic: OpenComic, page: number): string =>
  readerHost().pageUrl?.(comic, page) ??
  (comic.kind === 'local' ? `dgb-local://${comic.key}/${page}` : `dgb-server://page/${comic.key}/${page}`);
