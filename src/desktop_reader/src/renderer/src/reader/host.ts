// What the reader asks of whatever it is running in. In the Desktop Reader that is the app, through window.reader; on the web
// it is the page, through `src/web/host.ts` (v2.13 Item 7: one reader view, built into both). Only the calls the reader
// makes are here, so a host knows exactly what it has to supply.
import type { NextOffer, OpenComic, ReaderAction, ReadingMode } from '../../../shared/types.ts';

export interface ReaderHost {
  getSettings(): Promise<{ settings: { readingMode: ReadingMode } }>;
  updateSettings(patch: { readingMode: ReadingMode }): Promise<unknown>;
  onSettings(callback: (settings: { readingMode: ReadingMode }) => void): () => void;
  /** Opens an issue of the server's library to read. */
  openIssue(id: number): Promise<void>;
  readLocalFile(location: string): Promise<void>;
  /** Tells the host which page is being read, so it can keep the server's place. */
  pageChanged(page: number): Promise<void>;
  /** An issue's name for the "Up next" line, or null if it can't be had. */
  getIssueLabel(id: number): Promise<string | null>;
  /** The issue after a comic read from this PC, if one is to be offered. */
  findNextIssue(): Promise<NextOffer | null>;
  connectOffered(): Promise<void>;
  /** The View menu's requests; a host with no menu never calls back. */
  onMenuAction(callback: (action: ReaderAction) => void): () => void;
  setFullScreen(on: boolean): Promise<void>;
  isFullScreen(): Promise<boolean>;
  onFullScreen(callback: (on: boolean) => void): () => void;
  /** The address a page's picture is read from, if the host has its own way (the web's). */
  pageUrl?(comic: OpenComic, page: number): string;
}

let chosen: ReaderHost | null = null;

/** Sets the host before the reader is drawn; without one, the reader uses the Desktop Reader's window.reader. */
export function setReaderHost(host: ReaderHost): void {
  chosen = host;
}

export const readerHost = (): ReaderHost => chosen ?? window.reader;
