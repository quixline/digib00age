import type { ReaderApi, Settings, Status } from '../../shared/types.ts';
import { describeStatus, readerField } from './view.ts';
import './style.css';

declare global {
  interface Window {
    reader: ReaderApi;
  }
}

const { reader } = window;
const element = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;

let status: Status = { kind: 'idle' };
let settings: Settings = { externalReader: null, trustedServers: [], theme: 'auto' };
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
  const field = readerField(settings);
  element('program').textContent = field.text;
  element<HTMLButtonElement>('clear').disabled = !field.canClear;
  element('no-servers').hidden = settings.trustedServers.length > 0;
  addForm.classList.toggle('divided', settings.trustedServers.length > 0);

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

const addForm = element<HTMLFormElement>('add');
const addInput = element<HTMLInputElement>('server-address');
const addButton = element<HTMLButtonElement>('add-button');
const addMessage = element('add-message');
const ADD_HINT = 'Type the address you use to open your library, such as localhost:9800. Only add servers you run.';

function say(text: string, kind: 'note' | 'bad' | 'ok'): void {
  addMessage.textContent = text;
  addMessage.className = kind;
  addInput.setAttribute('aria-invalid', String(kind === 'bad'));
}

addInput.addEventListener('input', () => {
  addButton.disabled = !addInput.value.trim();
  say(ADD_HINT, 'note');
});

addForm.addEventListener('submit', async (event) => {
  event.preventDefault();
  if (!addInput.value.trim()) return;
  addButton.disabled = true;
  const result = await reader.addServer(addInput.value);
  if (!result.ok) {
    addButton.disabled = false;
    say(result.message, 'bad');
    return;
  }
  settings = result.settings;
  addInput.value = '';
  say(`Allowed ${result.origin}.`, 'ok');
  // Tested at once, as the Test button does. It stays allowed whatever the answer.
  tested.set(result.origin, 'Testing…');
  show();
  tested.set(result.origin, (await reader.testServer(result.origin)) ? 'Connected' : 'No answer');
  showSettings();
});
say(ADD_HINT, 'note');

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

const problemsNote = element('problems-note');
for (const [id, ask] of [['report-problem', () => reader.reportProblem()], ['copy-report', () => reader.copyReport()], ['show-logs', () => reader.showLogs()]] as const) {
  element<HTMLButtonElement>(id).addEventListener('click', async () => {
    problemsNote.textContent = await ask();
  });
}

void reader.getState().then((state) => {
  ({ status, settings } = state);
  show();
});
