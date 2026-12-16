import { test } from 'node:test';
import assert from 'node:assert/strict';
import { addServer, changeSettings, createLinkHandler, type HandlerDeps } from '../src/main/handler.ts';
import type { SettingsStore } from '../src/main/settings.ts';
import type { Settings, Status } from '../src/shared/types.ts';

const SERVER = 'http://library:9800';
const link = (issue: number, server = SERVER) =>
  `digib00age://open?server=${encodeURIComponent(server)}&issue=${issue}`;

function memorySettings(start: Settings): SettingsStore {
  let settings = start;
  return {
    get: () => settings,
    damaged: () => false,
    setExternalReader: (path) => (settings = { ...settings, externalReader: path }),
    setTheme: (theme) => (settings = { ...settings, theme }),
    trust: (origin) => (settings = { ...settings, trustedServers: [...settings.trustedServers, origin] }),
    remove: (origin) =>
      (settings = { ...settings, trustedServers: settings.trustedServers.filter((s) => s !== origin) }),
  };
}

// A trusted server and a chosen program, unless a test says otherwise.
function setup(start: Partial<Settings> = {}, overrides: Partial<HandlerDeps> = {}) {
  const calls: string[] = [];
  const statuses: Status[] = [];
  const settings = memorySettings({ externalReader: '/opt/reader', trustedServers: [SERVER], theme: 'auto', ...start });
  const deps: HandlerDeps = {
    settings,
    confirmServer: async (origin) => {
      calls.push(`confirm ${origin}`);
      return true;
    },
    fetchIssue: async (_server, id) => {
      calls.push(`fetch ${id}`);
      return { series: 'Alpha', number: '12', currentPage: 4 };
    },
    download: async (_server, id) => {
      calls.push(`download ${id}`);
      return { file: `/tmp/${id}.cbz`, reused: false };
    },
    openExternal: async (program, file) => {
      calls.push(`open ${program} ${file}`);
    },
    programExists: () => true,
    applyTheme: () => {},
    discard: async (file) => {
      calls.push(`discard ${file}`);
    },
    report: (status) => statuses.push(status),
    ...overrides,
  };
  return { handle: createLinkHandler(deps), calls, statuses, settings };
}

test('a bad link reports an error and does nothing else', async () => {
  const { handle, calls, statuses } = setup();
  await handle('digib00age://open?server=ftp%3A%2F%2Fx&issue=1');
  assert.deepEqual(statuses, [{ kind: 'error', text: "The link's server address isn't valid." }]);
  assert.deepEqual(calls, []);
});

test('an unknown server that is not allowed is neither fetched nor saved', async () => {
  const asked: string[] = [];
  const { handle, calls, statuses, settings } = setup(
    { trustedServers: [] },
    {
      confirmServer: async (origin) => {
        asked.push(origin);
        return false;
      },
    },
  );
  await handle(link(7));
  assert.deepEqual(asked, [SERVER]);
  assert.deepEqual(calls, []);
  assert.deepEqual(settings.get().trustedServers, []);
  assert.deepEqual(statuses, [{ kind: 'idle' }]);
});

test('an unknown server that is allowed is saved before anything is fetched', async () => {
  let savedAtFetch: string[] = [];
  const ctx = setup(
    { trustedServers: [] },
    {
      fetchIssue: async () => {
        savedAtFetch = [...ctx.settings.get().trustedServers];
        return { series: 'Alpha', number: '12', currentPage: 0 };
      },
    },
  );
  await ctx.handle(link(7));
  assert.deepEqual(savedAtFetch, [SERVER]);
  assert.equal(ctx.calls[0], `confirm ${SERVER}`);
});

test('a trusted server is not asked about', async () => {
  const { handle, calls } = setup();
  await handle(link(7));
  assert.deepEqual(calls, ['fetch 7', 'download 7', 'open /opt/reader /tmp/7.cbz']);
});

test('with no reader program it shows the issue and page and downloads nothing', async () => {
  const { handle, calls, statuses } = setup({ externalReader: null });
  await handle(link(7));
  assert.deepEqual(calls, ['fetch 7']);
  assert.deepEqual(statuses, [{ kind: 'placeholder', title: 'Alpha #12', page: 5 }]);
});

test('an issue with no number is named by its series alone', async () => {
  const { handle, statuses } = setup(
    { externalReader: null },
    { fetchIssue: async () => ({ series: 'Alpha', number: null, currentPage: 0 }) },
  );
  await handle(link(7));
  assert.deepEqual(statuses, [{ kind: 'placeholder', title: 'Alpha', page: 1 }]);
});

test('reports the download as it goes and ends as done', async () => {
  let time = 0;
  const { handle, statuses } = setup(
    {},
    {
      now: () => time,
      download: async (_server, _id, _issue, onProgress) => {
        onProgress(10, 40);
        time += 200;
        onProgress(20, null);
        return { file: '/tmp/7.cbz', reused: false };
      },
    },
  );
  await handle(link(7));
  assert.deepEqual(statuses, [
    { kind: 'working', text: 'Downloading Alpha #12' },
    { kind: 'working', text: 'Downloading Alpha #12', received: 10, total: 40 },
    { kind: 'working', text: 'Downloading Alpha #12', received: 20 },
    { kind: 'done', text: 'Opened Alpha #12' },
  ]);
});

test('the same link twice before the first finishes downloads once', async () => {
  const { handle, calls } = setup();
  await Promise.all([handle(link(7)), handle(link(7, `${SERVER}/`))]);
  assert.deepEqual(calls, ['fetch 7', 'download 7', 'open /opt/reader /tmp/7.cbz']);
});

test('the same link again after it finished runs again', async () => {
  const { handle, calls } = setup();
  await handle(link(7));
  await handle(link(7));
  assert.equal(calls.filter((c) => c === 'download 7').length, 2);
});

test('two different links run one after the other, in order', async () => {
  const { handle, calls } = setup();
  await Promise.all([handle(link(7)), handle(link(8))]);
  assert.deepEqual(calls, [
    'fetch 7',
    'download 7',
    'open /opt/reader /tmp/7.cbz',
    'fetch 8',
    'download 8',
    'open /opt/reader /tmp/8.cbz',
  ]);
});

for (const step of ['fetchIssue', 'download', 'openExternal'] as const) {
  test(`a failing ${step} reports its message and the next link still runs`, async () => {
    let failed = false;
    const real = { fetchIssue: 'fetch', download: 'download', openExternal: 'open' }[step];
    const { handle, calls, statuses } = setup(
      {},
      {
        [step]: async () => {
          if (!failed) {
            failed = true;
            throw new Error('It broke.');
          }
          calls.push(`${real} again`);
          return step === 'fetchIssue' ? { series: 'Alpha', number: '12', currentPage: 0 } : '/tmp/x.cbz';
        },
      },
    );
    await Promise.all([handle(link(7)), handle(link(8))]);
    assert.deepEqual(statuses.find((s) => s.kind === 'error'), { kind: 'error', text: 'It broke.' });
    assert.ok(calls.includes(`${real} again`));
    assert.equal(statuses.at(-1)?.kind, 'done');
  });
}

test('never rejects, even when reporting itself fails', async () => {
  const { handle, calls } = setup(
    {},
    {
      report: () => {
        throw new Error('The window has gone.');
      },
    },
  );
  await handle('nonsense');
  await handle(link(7));
  await handle(link(8));
  assert.ok(calls.includes('fetch 8'));
});

test('a reader program that has gone is reported before anything is downloaded', async () => {
  const { handle, calls, statuses } = setup({}, { programExists: () => false });
  await handle(link(1));
  assert.deepEqual(calls, ['fetch 1']);
  const last = statuses.at(-1);
  assert.equal(last?.kind, 'error');
  assert.match((last as { text: string }).text, /\/opt\/reader/);
  assert.match((last as { text: string }).text, /Choose/);
});

test('a download is removed when the reader program cannot be started', async () => {
  const { handle, calls, statuses } = setup(
    {},
    {
      openExternal: async () => {
        throw new Error('Could not start it.');
      },
    },
  );
  await handle(link(1));
  assert.ok(calls.includes('discard /tmp/1.cbz'), calls.join(', '));
  assert.deepEqual(statuses.at(-1), { kind: 'error', text: 'Could not start it.' });
});

// Minor #7: the download reports every chunk, and each report was a message to the window.
test('progress is passed on at most every 100 ms, the first and the last always', async () => {
  let time = 1000;
  const { handle, statuses } = setup(
    {},
    {
      now: () => time,
      download: async (_server, _id, _issue, onProgress) => {
        for (let i = 1; i <= 49; i++) {
          onProgress(i * 10, 500); // 49 chunks within one millisecond
        }
        time += 40;
        onProgress(500, 500); // the last, still inside the same 100 ms
        return { file: '/tmp/7.cbz', reused: false };
      },
    },
  );
  await handle(link(7));
  const progress = statuses.filter((s) => s.kind === 'working' && 'received' in s);
  assert.deepEqual(progress.map((s) => (s as { received: number }).received), [10, 500]);
  assert.deepEqual(statuses.at(-1), { kind: 'done', text: 'Opened Alpha #12' });
});

test('progress that is spread out is all passed on', async () => {
  let time = 1000;
  const { handle, statuses } = setup(
    {},
    {
      now: () => time,
      download: async (_server, _id, _issue, onProgress) => {
        for (const received of [100, 200, 300]) {
          time += 150;
          onProgress(received, null);
        }
        return { file: '/tmp/7.cbz', reused: false };
      },
    },
  );
  await handle(link(7));
  const got = statuses.filter((s) => s.kind === 'working' && 'received' in s).map((s) => (s as { received: number }).received);
  assert.deepEqual(got, [100, 200, 300]);
});

test('a copy kept from an earlier Read is not removed when the reader program cannot be started', async () => {
  const { handle, calls, statuses } = setup(
    {},
    {
      download: async () => ({ file: '/tmp/1.cbz', reused: true }),
      openExternal: async () => {
        throw new Error('Could not start it.');
      },
    },
  );
  await handle(link(1));
  assert.deepEqual(
    calls.filter((c) => c.startsWith('discard')),
    [],
  );
  assert.deepEqual(statuses.at(-1), { kind: 'error', text: 'Could not start it.' });
});

test('a settings change that fails is reported, and the current settings stay', () => {
  const current = { externalReader: null, trustedServers: [], theme: 'auto' as const };
  const statuses: Status[] = [];

  const result = changeSettings(
    () => {
      throw new Error("Couldn't save your settings.");
    },
    () => current,
    (status) => statuses.push(status),
  );

  assert.equal(result, current);
  assert.deepEqual(statuses, [{ kind: 'error', text: "Couldn't save your settings." }]);
});

test('a settings change that works is returned and nothing is reported', () => {
  const changed = { externalReader: '/opt/reader', trustedServers: [], theme: 'auto' as const };
  const statuses: Status[] = [];
  const result = changeSettings(() => changed, () => changed, (status) => statuses.push(status));
  assert.equal(result, changed);
  assert.deepEqual(statuses, []);
});

const OTHER = 'http://other:9800';

test('a refused server is not asked about again for links that were already waiting', async () => {
  const asked: string[] = [];
  const { handle, calls } = setup(
    { trustedServers: [] },
    {
      confirmServer: async (origin) => {
        asked.push(origin);
        return false;
      },
    },
  );
  await Promise.all([handle(link(1)), handle(link(2)), handle(link(3))]);
  assert.deepEqual(asked, [SERVER]);
  assert.deepEqual(calls, []);
});

test('a refusal does not stop links for other servers, or a link clicked after it', async () => {
  const asked: string[] = [];
  const { handle } = setup(
    { trustedServers: [] },
    {
      confirmServer: async (origin) => {
        asked.push(origin);
        return false;
      },
    },
  );
  await Promise.all([handle(link(1)), handle(link(2)), handle(link(3, OTHER))]);
  assert.deepEqual(asked, [SERVER, OTHER]);
  await handle(link(4));
  assert.deepEqual(asked, [SERVER, OTHER, SERVER]);
});

test('a working report says how many links are waiting behind it', async () => {
  const { handle, statuses } = setup();
  await Promise.all([handle(link(7)), handle(link(8)), handle(link(9))]);
  const working = statuses.filter((s) => s.kind === 'working') as { text: string; queued?: number }[];
  assert.equal(working[0].queued, 2); // while 7 runs, 8 and 9 wait
  assert.equal(working[1].queued, 1); // while 8 runs
  assert.equal(working[2].queued, undefined); // 9 has nothing behind it
});

test('adding a server allows it, as the address it will be known by', () => {
  const settings = memorySettings({ externalReader: null, trustedServers: [], theme: 'auto' as const });
  const result = addServer('library:9800', settings);
  assert.deepEqual(result, {
    ok: true,
    origin: 'http://library:9800',
    settings: { externalReader: null, trustedServers: ['http://library:9800'], theme: 'auto' as const },
  });
  assert.deepEqual(settings.get().trustedServers, ['http://library:9800']);
});

test('adding a server that is already allowed says so and changes nothing', () => {
  const settings = memorySettings({ externalReader: null, trustedServers: [SERVER], theme: 'auto' as const });
  const result = addServer('LIBRARY:9800/', settings);
  assert.deepEqual(result, { ok: false, message: 'That server is already allowed.' });
  assert.deepEqual(settings.get().trustedServers, [SERVER]);
});

test('an address that is not accepted saves nothing and gives the reason', () => {
  const settings = memorySettings({ externalReader: null, trustedServers: [], theme: 'auto' as const });
  const result = addServer('library:9800/comics', settings);
  assert.ok(!result.ok && /nothing after the port/.test(result.message));
  assert.deepEqual(settings.get().trustedServers, []);
});

test('a server that cannot be saved is reported in the box, not lost', () => {
  const settings = memorySettings({ externalReader: null, trustedServers: [], theme: 'auto' as const });
  settings.trust = () => {
    throw new Error("Couldn't save your settings (EACCES).");
  };
  const result = addServer('library:9800', settings);
  assert.deepEqual(result, { ok: false, message: "Couldn't save your settings (EACCES)." });
  assert.deepEqual(settings.get().trustedServers, []);
});

test('a link\'s theme is shown and remembered, and a link with none goes back to Auto', async () => {
  const themes: string[] = [];
  const { handle, settings } = setup({}, { applyTheme: (theme) => themes.push(theme) });

  await handle(`${link(1)}&theme=dark`);
  assert.equal(settings.get().theme, 'dark');
  await handle(link(2));

  assert.equal(settings.get().theme, 'auto');
  assert.deepEqual(themes, ['dark', 'auto']);
});

test('a server that is not allowed changes no theme', async () => {
  const themes: string[] = [];
  const { handle, settings } = setup({ trustedServers: [] }, { confirmServer: async () => false, applyTheme: (theme) => themes.push(theme) });

  await handle(`${link(1)}&theme=dark`);

  assert.equal(settings.get().theme, 'auto');
  assert.deepEqual(themes, []);
});

test('a theme that cannot be saved still shows, and the comic still opens', async () => {
  const themes: string[] = [];
  const { handle, calls, statuses, settings } = setup({}, { applyTheme: (theme) => themes.push(theme) });
  settings.setTheme = () => {
    throw new Error("Couldn't save your settings.");
  };

  await handle(`${link(1)}&theme=dark`);

  assert.deepEqual(themes, ['dark']);
  assert.ok(calls.includes('open /opt/reader /tmp/1.cbz'));
  assert.equal(statuses.at(-1)?.kind, 'done');
});
