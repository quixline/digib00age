// Extra Electron hardening, shared by the Reader Launcher and the Desktop Reader (Launcher review minor #13).
// The pages are the app's own and sandboxed, so these are a second lock behind the first: only the app's own page may
// send a message to the main process, and no page is ever given a permission. Written against the shape of Electron's
// objects, not the objects themselves, so they can be tested without a window.

/** Where the app's own pages are. */
export interface PageRules {
  /** The file URL of the folder the pages are loaded from, ending in a slash. */
  pageFolderUrl: string;
  /** In development, the address of the dev server the page comes from. */
  devOrigin?: string;
}

/** Whether a page's address is one of the app's own. */
export function isOwnPage(url: string, rules: PageRules): boolean {
  if (rules.devOrigin && URL.canParse(url) && new URL(url).origin === rules.devOrigin) return true;
  // Windows is not case-sensitive about the drive letter and Electron may spell it either way; a folder is
  // matched as a whole, so `..` can't climb out of it.
  const folder = rules.pageFolderUrl.toLowerCase();
  const page = url.toLowerCase();
  return page.startsWith(folder) && page.length > folder.length && !page.slice(folder.length).split(/[?#]/)[0].includes('..');
}

/** Whether a message came from the top frame of one of the app's own pages. A frame that has gone is nobody's. */
export function senderIsOwnPage(event: { senderFrame?: { url: string; parent?: unknown } | null }, rules: PageRules): boolean {
  const frame = event.senderFrame;
  if (!frame || frame.parent) return false;
  return isOwnPage(frame.url, rules);
}

type Listener = (event: any, ...args: any[]) => unknown;

/** The part of Electron's `ipcMain` this uses. */
export interface IpcLike {
  handle(channel: string, listener: Listener): unknown;
  on(channel: string, listener: Listener): unknown;
  once(channel: string, listener: Listener): unknown;
}

/**
 * Makes every handler registered from now on check who sent the message first. A request that wants an answer is refused
 * with an error; a one-way message is dropped. Call before any handler is registered.
 */
export function guardIpc(ipc: IpcLike, allowed: (event: any) => boolean): void {
  const handle = ipc.handle.bind(ipc);
  const on = ipc.on.bind(ipc);
  const once = ipc.once.bind(ipc);
  ipc.handle = (channel, listener) =>
    handle(channel, (event, ...args) => {
      if (!allowed(event)) throw new Error("This message didn't come from the app.");
      return listener(event, ...args);
    });
  const oneWay = (register: typeof on) => (channel: string, listener: Listener) =>
    register(channel, (event, ...args) => {
      if (allowed(event)) listener(event, ...args);
    });
  ipc.on = oneWay(on);
  ipc.once = oneWay(once);
}

/** The part of an Electron session this uses. */
export interface SessionLike {
  setPermissionRequestHandler(handler: (contents: unknown, permission: string, callback: (granted: boolean) => void) => void): void;
  setPermissionCheckHandler(handler: (contents: unknown, permission: string) => boolean): void;
  setDevicePermissionHandler(handler: () => boolean): void;
}

/** Neither app's page needs a camera, a position, a notification or anything else a page can ask for: everything is refused. */
export function denyAllPermissions(session: SessionLike): void {
  session.setPermissionRequestHandler((_contents, _permission, callback) => callback(false));
  session.setPermissionCheckHandler(() => false);
  session.setDevicePermissionHandler(() => false);
}

/** The part of an Electron session that spell checking goes through. */
export interface SpellSessionLike {
  setSpellCheckerLanguages(languages: string[]): void;
  setSpellCheckerEnabled(enabled: boolean): void;
}

/**
 * Neither app checks spelling, and on Linux Electron downloads a dictionary from Google as soon as an app starts. Emptying
 * the language list is what stops the download; switching the checker off alone does not. Call as soon as the app is ready,
 * before a window is made.
 */
export function switchOffSpellChecker(session: SpellSessionLike): void {
  session.setSpellCheckerLanguages([]);
  session.setSpellCheckerEnabled(false);
}
