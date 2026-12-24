// The diagnostic report (v2.14 Item 9): plain text the person reads, then pastes into a message about a problem. It holds what is
// running and how it is set up (counts and non-secret settings, never the server's address or a folder list) and the last lines of the
// log. The app never sends it anywhere.
import { REPORT_LINES, scrub } from '../../../electron_shared/error-log.ts';
import type { Settings } from '../shared/types.ts';

export interface ReportInput {
  name: string;
  version: string;
  platform: string;
  arch: string;
  system: string;
  electron: string;
  chromium: string;
  node: string;
  /** Installed, or run from the code folder. */
  installed: boolean;
  /** The Microsoft Store's copy. */
  store?: boolean;
  settings: Settings;
  server: { set: boolean; reachable: boolean; version: string | null };
  library: {
    /** False when the device database couldn't be opened. */
    working: boolean;
    folders: number;
    /** Folders that couldn't be listed at the last try. */
    foldersUnreachable: number;
    files: number;
    openedOnTheirOwn: number;
    matchedToServer: number;
    waitingToBeRead: number;
  };
  /** True if the settings file had to be set aside. */
  settingsDamaged: boolean;
  logLines: string[];
  now: Date;
  home?: string;
  /** Text to hide wherever it appears (the server's address). */
  hidden?: string[];
}

export function buildReport(input: ReportInput): string {
  const { server, library, settings } = input;
  const lines = [
    `${input.name} diagnostic report`,
    `Made: ${input.now.toISOString().replace('T', ' ').slice(0, 19)} UTC`,
    '',
    '== App ==',
    `Version: ${input.version}`,
    `Install: ${input.store ? 'from the Microsoft Store' : input.installed ? 'installed' : 'run from the code folder'}`,
    `Platform: ${input.platform} ${input.arch} (${input.system})`,
    `Electron: ${input.electron}, Chromium ${input.chromium}, Node ${input.node}`,
    '',
    '== Settings ==',
    `Theme: ${settings.theme}`,
    `Reading mode: ${settings.readingMode}`,
    `Titles per page: ${settings.titlesPerPage}`,
    `Settings file damaged at start: ${input.settingsDamaged ? 'yes' : 'no'}`,
    '',
    '== Server ==',
    `Server set: ${server.set ? 'yes' : 'no'}`,
    ...(server.set
      ? [
          `Gone offline: ${settings.offline ? 'yes' : 'no'}`,
          `Answered just now: ${server.reachable ? 'yes' : 'no'}`,
          `Server version: ${server.version ?? 'unknown'}`,
        ]
      : []),
    '',
    '== Comics on this PC ==',
    `Library database working: ${library.working ? 'yes' : 'no'}`,
    `Watched folders: ${library.folders}${library.foldersUnreachable ? ` (${library.foldersUnreachable} could not be listed)` : ''}`,
    `Comics listed: ${library.files} (${library.openedOnTheirOwn} opened on their own)`,
    `Matched to the server: ${library.matchedToServer}`,
    `Still waiting to be read: ${library.waitingToBeRead}`,
    '',
    `== Last ${REPORT_LINES} lines of the log ==`,
    ...(input.logLines.length ? input.logLines : ['(the log is empty)']),
    '',
    "Not included: the server's address, the list of watched folders, comic contents or pictures.",
    'File names and paths can appear in the log lines above, because they identify a fault.',
  ];
  return scrub(lines.join('\n'), input.home, input.hidden) + '\n';
}
