import type { ReaderApi, Settings, Status } from '../../shared/types.ts';
import { describeStatus } from './view.ts';
import './style.css';

declare global {
  interface Window {
    reader: ReaderApi;
  }
}

const { reader } = window;
const element = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;

let status: Status = { kind: 'idle' };
let settings: Settings = { externalReader: null, trustedServers: [] };
// Test results, kept while the list is redrawn.
const tested = new Map<string, 'Testing…' | 'Connected' | 'No answer'>();

function showStatus(): void {
  const view = describeStatus(status, settings.externalReader);
  element('status').classList.toggle('error', view.error);
  element('heading').textContent = view.heading;
  element('detail').textContent = view.detail;
  element('detail').hidden = !view.detail;
  element('waiting').textContent = view.waiting;
  element('waiting').hidden = !view.waiting;
  element('choose').hidden = !view.offerChoose;

  const bar = element<HTMLProgressElement>('progress');
  bar.hidden = !view.progress;
  if (view.progress?.max) {
    bar.max = view.progress.max;
    bar.value = view.progress.value ?? 0;
  } else {
    bar.removeAttribute('value'); // size unknown
  }
}

function button(label: string, onClick: () => void): HTMLButtonElement {
  const made = document.createElement('button');
  made.className = 'small';
  made.textContent = label;
  made.addEventListener('click', onClick);
  return made;
}

function showSettings(): void {
  element('program').textContent = settings.externalReader ?? 'None chosen';
  element<HTMLButtonElement>('clear').disabled = !settings.externalReader;
  element('no-servers').hidden = settings.trustedServers.length > 0;

  element('servers').replaceChildren(
    ...settings.trustedServers.map((origin) => {
      const row = document.createElement('li');
      const name = document.createElement('span');
      name.className = 'name';
      name.textContent = origin;
      const result = document.createElement('span');
      const answer = tested.get(origin);
      result.className = answer === 'Connected' ? 'ok' : answer === 'No answer' ? 'bad' : 'note';
      result.textContent = answer ?? '';
      row.append(
        name,
        result,
        button('Test', async () => {
          tested.set(origin, 'Testing…');
          showSettings();
          tested.set(origin, (await reader.testServer(origin)) ? 'Connected' : 'No answer');
          showSettings();
        }),
        button('Remove', async () => {
          tested.delete(origin);
          settings = await reader.removeServer(origin);
          showSettings();
        }),
      );
      return row;
    }),
  );
}

function show(): void {
  showSettings();
  showStatus();
}

async function choose(): Promise<void> {
  settings = await reader.chooseReader();
  show();
}

element('browse').addEventListener('click', choose);
element('choose').addEventListener('click', choose);
element('clear').addEventListener('click', async () => {
  settings = await reader.clearReader();
  show();
});

reader.onStatus(async (next) => {
  status = next;
  showStatus();
  // A server may just have been allowed. Not asked again for every piece of a download.
  if (next.kind === 'working' && next.received !== undefined) return;
  ({ settings } = await reader.getState());
  show();
});

void reader.getState().then((state) => {
  ({ status, settings } = state);
  show();
});
