export interface DesktopLink {
  server: string;
  issueId: number;
}

export type LinkResult = { ok: true; link: DesktopLink } | { ok: false; reason: string };

export interface Settings {
  externalReader: string | null;
  trustedServers: string[];
}

export interface IssueInfo {
  series: string;
  number: string | null;
  currentPage: number; // 0-based
}

export type Status =
  | { kind: 'idle' }
  | { kind: 'working'; text: string; received?: number; total?: number }
  | { kind: 'done'; text: string }
  | { kind: 'error'; text: string }
  | { kind: 'placeholder'; title: string; page: number }; // 1-based
