/** The web page's theme; 'auto' follows the computer's. */
export type Theme = 'auto' | 'light' | 'dark';

export interface DesktopLink {
  server: string;
  issueId: number;
  theme: Theme;
}

export type LinkResult = { ok: true; link: DesktopLink } | { ok: false; reason: string };

export interface Settings {
  externalReader: string | null;
  trustedServers: string[];
  /** As the last link said, so the window opens as the web page looked. */
  theme: Theme;
  /** Set when nothing has been chosen and externalReader is the reader found where its installer puts it. */
  defaultReader?: true;
}

export interface IssueInfo {
  series: string;
  number: string | null;
  currentPage: number; // 0-based
}

/** What the Add server box gets back. */
export type AddServerResult = { ok: true; origin: string; settings: Settings } | { ok: false; message: string };

export type Status =
  | { kind: 'idle' }
  | { kind: 'working'; text: string; received?: number; total?: number; queued?: number }
  | { kind: 'done'; text: string }
  | { kind: 'error'; text: string }
  | { kind: 'placeholder'; title: string; page: number }; // 1-based

/** What the window can ask the app to do, as window.reader. */
export interface ReaderApi {
  getState(): Promise<{ settings: Settings; status: Status }>;
  chooseReader(): Promise<Settings>;
  clearReader(): Promise<Settings>;
  addServer(text: string): Promise<AddServerResult>;
  removeServer(origin: string): Promise<Settings>;
  testServer(origin: string): Promise<boolean>;
  onStatus(callback: (status: Status) => void): () => void;
  /** Puts the diagnostic report on the clipboard. Says what was done, in words to show. */
  copyReport(): Promise<string>;
  /** Opens the website's contact form in the browser. Says what was done, in words to show. */
  reportProblem(): Promise<string>;
  /** Opens the folder the log is in. Says what was done, in words to show. */
  showLogs(): Promise<string>;
}
