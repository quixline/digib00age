// The words of the built-in user guide (v2.15 Item 2), as signed off with its mock-up. Plain data, so a test can check
// that every menu item and menu key it names is one the app has. In a line: **bold**, {a key cap}, `code`.

export type Block = { h: string } | { p: string } | { ul: string[] };

export interface Topic {
  key: string;
  name: string;
  lead: string;
  blocks: Block[];
}

/** A stretch of a line that is drawn one way. */
export interface Run {
  kind: 'text' | 'b' | 'kbd' | 'code';
  text: string;
}

export function runs(line: string): Run[] {
  return line
    .split(/(\*\*[^*]+\*\*|\{[^}]+\}|`[^`]+`)/)
    .filter((part) => part !== '')
    .map((part) => {
      if (part.startsWith('**')) return { kind: 'b', text: part.slice(2, -2) };
      if (part.startsWith('{')) return { kind: 'kbd', text: part.slice(1, -1) };
      if (part.startsWith('`')) return { kind: 'code', text: part.slice(1, -1) };
      return { kind: 'text', text: part };
    });
}

export const TOPICS: Topic[] = [
  {
    key: 'start',
    name: 'Getting started',
    lead: 'Use it with your digib00age server, or just with comics on this PC.',
    blocks: [
      { h: 'Connect to a server' },
      { p: 'Open **Options › Settings** ({Ctrl}{,}), type your server’s address as you would in a browser, for example `192.168.1.10` (port 9800 is assumed), press **Test connection**, then **Save**.' },
      { h: 'Without a server' },
      { p: 'Open a comic with **File › Open file** ({Ctrl}{O}), or add a whole folder with **File › Manage folders**. **Help › Welcome** offers the same from one screen.' },
      { h: 'If the server can’t be reached' },
      { p: 'The app shows the comics on this PC, with **Retry** at the top. Your place in them is kept and sent to the server later.' },
    ],
  },
  {
    key: 'find',
    name: 'Finding comics',
    lead: 'The same screens, search and filters as the library in your browser.',
    blocks: [
      { h: 'The side menu' },
      { p: '**Home**, **All**, **Singles**, **Series**, then **Unread**, **Reading** and **Read**, **Local files**, and your server’s libraries.' },
      { h: 'Search, sort and filter' },
      {
        ul: [
          '**Search** ({Ctrl}{F}) narrows the screen you are on. Series and titles come first, then writer, story arc, publisher and genre, then summaries.',
          'The bar under the heading sorts, switches between grid and list, and filters. **Clear All Filters** resets it.',
          'When sorted A-Z, the letters down the right jump to that letter. On long lists, type a page number in the box.',
        ],
      },
      { h: 'Going back' },
      { p: '{Esc} or your mouse’s Back button goes back. Forward works too.' },
    ],
  },
  {
    key: 'read',
    name: 'Reading',
    lead: 'Press Start Reading or Continue Reading on an issue’s page.',
    blocks: [
      { h: 'Scroll or Page' },
      { p: '**Scroll** shows the pages as one column. **Page** shows one at a time. The app remembers your choice.' },
      { h: 'Turning pages in Page mode' },
      {
        ul: [
          '**Click** the left quarter of the window for the previous page, the right quarter for the next.',
          '**The mouse wheel** turns a page at a time too. A page bigger than the window scrolls first; once it is at its end, the next turn of the wheel changes page.',
          'Or use {←} {→}, Page Up and Page Down, or the slider at the foot.',
        ],
      },
      { h: 'The bars' },
      { p: 'They fade when the mouse is still. Click the middle of the page to hide them until you click there again.' },
      { h: 'Fit, zoom and full screen' },
      {
        ul: [
          '**Fit** page, width, height or actual size: the Fit button, or {1} {2} {3} {4}.',
          '**Zoom** with {+} {−}, {Ctrl} and the wheel, or a double-click. Drag to move around. {0} goes back to normal.',
          '**Full screen**: {F} or {F11}.',
        ],
      },
      { h: 'The next issue' },
      { p: 'Turn past the last page and you are offered the next issue. {Enter} opens it.' },
      { p: 'Every key and mouse action: **Help › Keyboard shortcuts** ({F1}).' },
    ],
  },
  {
    key: 'local',
    name: 'Comics on this PC',
    lead: 'CBZ and CBR comics, read where they are. Nothing is copied.',
    blocks: [
      { h: 'Adding comics' },
      {
        ul: [
          '**File › Open file**, drag a comic onto the window, or double-click it. **Open Recent** lists the last ones.',
          '**File › Manage folders** adds folders to watch. Their comics appear on their own.',
        ],
      },
      { h: 'The Local files page' },
      { p: '**File › Local files** ({Ctrl}{L}): grid, list or folder view, with search. A comic your server also has is marked **Server + Device**; one it doesn’t is **Device only**.' },
      { p: 'A sort and filter bar sits under the heading. **Issue page** in a comic’s details panel shows what the file says about itself.' },
      { h: 'Removing' },
      { p: 'A comic you opened on its own can be removed from the list. Removing a folder never deletes a file.' },
      { h: 'A comic that won’t open' },
      { p: 'Some CBR files can’t be read, for example password-protected or damaged ones. The app says why.' },
    ],
  },
  {
    key: 'sync',
    name: 'Your place and your server',
    lead: 'Read on this PC, carry on somewhere else.',
    blocks: [
      {
        ul: [
          'Reading from your server, every page you turn is saved there.',
          'A comic on this PC that the server also has shares one place with it. Whichever you read last wins.',
          'A **Device only** comic keeps its place on this PC.',
          'If the server is away, your place is kept and sent when it is back.',
        ],
      },
      { h: 'Ratings, favourites and the Reading Queue' },
      { p: 'Set them on an issue’s page. They are your server’s, so the web page and the tablet show them too.' },
    ],
  },
  {
    key: 'launcher',
    name: 'With the Reader Launcher',
    lead: 'Make Read on the web page open comics here.',
    blocks: [
      {
        ul: [
          'In the Reader Launcher, the reader program should be digib00age Reader. On Linux it is chosen already; on Windows choose it with **Browse**.',
          'Press **Read** in your library in the browser. The Launcher fetches the comic and it opens here.',
          'If the reader isn’t connected to that server it asks first. **Connect** keeps your place in step.',
        ],
      },
    ],
  },
  {
    key: 'settings',
    name: 'Settings',
    lead: 'Options › Settings, or the button at the top right.',
    blocks: [
      {
        ul: [
          '**Server address**, with **Test connection**. Applies when you press Save. A server away from your home network that starts with `http://` shows a warning, because that connection isn’t encrypted; use `https://` if your server has it.',
          '**Theme**: Auto, Light or Dark.',
          '**Reading mode**: Scroll or Page.',
          '**Titles per page**: 25, 50, 75 or 100.',
        ],
      },
    ],
  },
  {
    key: 'help',
    name: 'Updates and problems',
    lead: 'All under the Help menu. Nothing is sent unless you send it.',
    blocks: [
      { h: 'Updates' },
      { p: '**Check for updates** asks your server whether there is a newer version. It also tells you once, by itself, when there is one.' },
      { h: 'Something wrong?' },
      {
        ul: [
          '**Report a problem or send feedback** opens the website’s contact form, filled in with the app, its version and your system.',
          '**Copy diagnostic report** puts a report on the clipboard to paste into your message. It leaves out your server’s address.',
          '**Show log folder** opens the folder with the app’s log.',
        ],
      },
    ],
  },
];

/**
 * The topics the Microsoft Store's copy shows: it has no update check of its own, and the Reader Launcher can't open it, as
 * a Store app's program can't be chosen there.
 */
export function topicsFor(store: boolean): typeof TOPICS {
  if (!store) return TOPICS;
  return TOPICS.filter((topic) => topic.key !== 'launcher').map((topic) =>
    topic.key !== 'help'
      ? topic
      : { ...topic, blocks: topic.blocks.map((block) => ('p' in block && block.p.startsWith('**Check for updates**') ? { p: 'The Microsoft Store keeps this app up to date.' } : block)) },
  );
}
