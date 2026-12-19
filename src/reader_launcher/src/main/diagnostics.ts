// The diagnostic report (v2.14 Item 9): plain text the person reads, then pastes into a message about a problem. It says what is
// running and how it is set up, and ends with the last lines of the log. The app never sends it anywhere.
import { REPORT_LINES, scrub } from '../../../electron_shared/error-log.ts';
import type { Theme } from '../shared/types.ts';

export interface ServerAnswer {
  reachable: boolean;
  version: string | null;
}

export interface ReportInput {
  name: string;
  version: string;
  platform: string;
  arch: string;
  system: string;
  electron: string;
  installed: boolean;
  theme: Theme;
  reader: { chosen: boolean; isDefault: boolean; exists: boolean };
  /** How many servers are allowed, and what each said just now (in order; the addresses are not in the report). */
  servers: ServerAnswer[];
  settingsDamaged: boolean;
  logLines: string[];
  now: Date;
  home?: string;
  /** Text to hide wherever it appears (the allowed servers' addresses). */
  hidden?: string[];
}

export function buildReport(input: ReportInput): string {
  const { reader, servers } = input;
  const readerText = !reader.chosen
    ? 'none chosen'
    : `${reader.isDefault ? 'the installed Desktop Reader' : 'chosen by you'}, ${reader.exists ? 'found' : 'NOT FOUND'}`;
  const lines = [
    `${input.name} diagnostic report`,
    `Made: ${input.now.toISOString().replace('T', ' ').slice(0, 19)} UTC`,
    '',
    '== App ==',
    `Version: ${input.version}`,
    `Install: ${input.installed ? 'installed' : 'run from the code folder'}`,
    `Platform: ${input.platform} ${input.arch} (${input.system})`,
    `Electron: ${input.electron}`,
    '',
    '== Settings ==',
    `Theme: ${input.theme}`,
    `Reader program: ${readerText}`,
    `Settings file damaged at start: ${input.settingsDamaged ? 'yes' : 'no'}`,
    '',
    '== Allowed servers ==',
    `Allowed: ${servers.length}`,
    ...servers.map((s, i) => `Server ${i + 1}: ${s.reachable ? `answered, version ${s.version ?? 'unknown'}` : 'no answer'}`),
    '',
    `== Last ${REPORT_LINES} lines of the log ==`,
    ...(input.logLines.length ? input.logLines : ['(the log is empty)']),
    '',
    "Not included: the servers' addresses, comic contents.",
    'File names can appear in the log lines above, because they identify a fault.',
  ];
  return scrub(lines.join('\n'), input.home, input.hidden) + '\n';
}
