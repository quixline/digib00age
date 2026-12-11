import type { OpenComic } from '../../../shared/types.ts';

/** The address a page's picture is read from: a file the app opened, or an issue on the server. */
export const pageUrl = (comic: OpenComic, page: number): string =>
  comic.kind === 'local' ? `dgb-local://${comic.key}/${page}` : `dgb-server://page/${comic.key}/${page}`;
