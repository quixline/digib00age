// The side menu's Libraries tabs and Settings' Test connection (v2.12 Item 4, step 1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { getJson, getJsonIfSupported } from '../src/main/server/api.ts';
import { testConnection } from '../src/main/server/connection.ts';
import { createTabCache, fetchTabs, NavigationService, parseTabs } from '../src/main/server/navigation.ts';
import type { LibraryTab } from '../src/shared/types.ts';

const TABS = [
  { id: 1, name: 'Favourites', view_mode: 'flat', basis_type: 'favorites' },
  { id: 2, name: '2000 AD', view_mode: 'folder', basis_type: 'folder' },
];
const EXPECTED: LibraryTab[] = [
  { id: 1, name: 'Favourites', viewMode: 'flat', basisType: 'favorites' },
  { id: 2, name: '2000 AD', viewMode: 'folder', basisType: 'folder' },
];

/** A scratch server. [routes] maps a path to what it answers: an object as JSON, a number as a bare status, or text. */
async function fake(routes: Record<string, unknown>) {
  const asked: string[] = [];
  const server: Server = createServer((request, response) => {
    asked.push(request.url!);
    const answer = routes[request.url!];
    if (answer === undefined) return void response.writeHead(404).end();
    if (typeof answer === 'number') return void response.writeHead(answer).end();
    if (typeof answer === 'string') return void response.writeHead(200).end(answer);
    response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(answer));
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  return {
    origin: `http://127.0.0.1:${(server.address() as AddressInfo).port}`,
    asked,
    close: () => new Promise<void>((resolve) => (server.closeAllConnections(), server.close(() => resolve()))),
  };
}

/** The address of a port nothing is listening on. */
async function deadOrigin(): Promise<string> {
  const scratch = await fake({});
  const origin = scratch.origin;
  await scratch.close();
  return origin;
}

async function inTempDir<T>(run: (dir: string) => Promise<T>): Promise<T> {
  const dir = await mkdtemp(join(tmpdir(), 'dgb-nav-'));
  try {
    return await run(dir);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

test('the tabs are read from the server\'s own words, and a tab that makes no sense is left out', () => {
  assert.deepEqual(parseTabs({ custom_tabs: TABS, reader_choice: 'x' }), EXPECTED);
  const odd = parseTabs({
    custom_tabs: [
      { id: 3, name: '  Indie  ' },
      { id: 0, name: 'No id' },
      { id: 4, name: '' },
      { id: '5', name: 'Text id' },
      null,
      'tab',
      { id: 6, name: 'Odd mode', view_mode: 'grid', basis_type: 7 },
    ],
  });
  assert.deepEqual(odd, [
    { id: 3, name: 'Indie', viewMode: 'flat', basisType: 'folder' },
    { id: 6, name: 'Odd mode', viewMode: 'flat', basisType: 'folder' },
  ]);
});

test('an answer that is not a nav config gives null, and an empty list is a real answer', () => {
  for (const bad of [null, 'ok', 5, [], {}, { custom_tabs: 'x' }, { custom_tabs: null }]) assert.equal(parseTabs(bad), null);
  assert.deepEqual(parseTabs({ custom_tabs: [] }), []);
});

test('a route the server does not have is "not supported", not an error', async () => {
  const server = await fake({ '/api/here': { yes: true } });
  try {
    assert.deepEqual(await getJson(server.origin, '/api/here'), { yes: true });
    assert.deepEqual(await getJsonIfSupported(server.origin, '/api/here'), { yes: true });
    assert.equal(await getJsonIfSupported(server.origin, '/api/match'), null);
    await assert.rejects(() => getJson(server.origin, '/api/match'), { status: 404 });
    // Anything else is still an error: a server that is broken is not an older server.
    const broken = await fake({ '/api/match': 500, '/api/text': 'not json' });
    try {
      await assert.rejects(() => getJsonIfSupported(broken.origin, '/api/match'), { status: 500 });
      await assert.rejects(() => getJson(broken.origin, '/api/text'), /can't read/);
    } finally {
      await broken.close();
    }
  } finally {
    await server.close();
  }
});

test('fetchTabs says plainly when the server is not a digib00age library', async () => {
  const server = await fake({ '/api/nav/config': { hello: 'world' } });
  const other = await fake({});
  try {
    await assert.rejects(() => fetchTabs(server.origin), /doesn't look like a digib00age library/);
    await assert.rejects(() => fetchTabs(other.origin), /doesn't look like a digib00age library/);
  } finally {
    await server.close();
    await other.close();
  }
});

test('the saved tabs come back only for the server they were saved for, and survive a bad file', async () => {
  await inTempDir(async (dir) => {
    const file = join(dir, 'libraries-cache.json');
    const cache = createTabCache(file);
    assert.equal(cache.read('http://a:9800'), null); // no file yet
    cache.write('http://a:9800', EXPECTED);
    assert.deepEqual(cache.read('http://a:9800'), EXPECTED);
    assert.equal(cache.read('http://b:9800'), null);
    await writeFile(file, '{not json');
    assert.equal(cache.read('http://a:9800'), null);
    await writeFile(file, JSON.stringify({ server: 'http://a:9800', tabs: [{ id: 1, name: 'Kept' }, 'junk'] }));
    assert.deepEqual(cache.read('http://a:9800'), [{ id: 1, name: 'Kept', viewMode: 'flat', basisType: 'folder' }]);
    // Writing somewhere that can't be written is quietly given up.
    assert.doesNotThrow(() => createTabCache(join(file, 'inside-a-file', 'x.json')).write('http://a:9800', EXPECTED));
  });
});

test('with no server set the menu has no tabs and is offline, without asking anyone', async () => {
  await inTempDir(async (dir) => {
    const service = new NavigationService({ getServer: () => null, cache: createTabCache(join(dir, 'c.json')) });
    assert.deepEqual(await service.get(), { tabs: [], online: false, cached: false, problem: null });
  });
});

test('an answering server gives its tabs, online, and they are saved for next time', async () => {
  const server = await fake({ '/api/nav/config': { custom_tabs: TABS } });
  try {
    await inTempDir(async (dir) => {
      const file = join(dir, 'c.json');
      const service = new NavigationService({ getServer: () => server.origin, cache: createTabCache(file) });
      assert.deepEqual(await service.get(), { tabs: EXPECTED, online: true, cached: false, problem: null });
      assert.deepEqual(JSON.parse(await readFile(file, 'utf8')), { server: server.origin, tabs: EXPECTED });
    });
  } finally {
    await server.close();
  }
});

test('when the server does not answer, the saved tabs are shown offline with the reason', async () => {
  const server = await fake({ '/api/nav/config': { custom_tabs: TABS } });
  const origin = server.origin;
  await inTempDir(async (dir) => {
    const cache = createTabCache(join(dir, 'c.json'));
    const service = new NavigationService({ getServer: () => origin, cache, timeoutMs: 1000 });
    await service.get(); // hears from the server once
    await server.close();
    const offline = await service.get();
    assert.deepEqual(offline.tabs, EXPECTED);
    assert.equal(offline.online, false);
    assert.equal(offline.cached, true);
    assert.match(offline.problem!, new RegExp(`${origin.replace(/[.]/g, '\\.')} didn't answer`));
  });
});

test('another server never shows the first one\'s saved tabs', async () => {
  const first = await fake({ '/api/nav/config': { custom_tabs: TABS } });
  const second = await deadOrigin();
  try {
    await inTempDir(async (dir) => {
      const cache = createTabCache(join(dir, 'c.json'));
      let server = first.origin;
      const service = new NavigationService({ getServer: () => server, cache, timeoutMs: 1000 });
      await service.get();
      server = second;
      const result = await service.get();
      assert.deepEqual(result.tabs, []);
      assert.equal(result.cached, false);
      assert.equal(result.online, false);
    });
  } finally {
    await first.close();
  }
});

test('Test connection: a digib00age library is found, and says how many tabs it has', async () => {
  const server = await fake({ '/api/ping': { status: 'ok' }, '/api/nav/config': { custom_tabs: TABS } });
  try {
    assert.deepEqual(await testConnection(server.origin), { ok: true, address: server.origin, tabs: 2 });
    // An address typed the way the Add box takes it is read the same way, and nothing is saved by testing.
    assert.deepEqual(await testConnection(`  ${server.origin}/  `), { ok: true, address: server.origin, tabs: 2 });
  } finally {
    await server.close();
  }
});

test('Test connection: each way it can fail gives its own plain message', async () => {
  const dead = await deadOrigin();
  const noPing = await fake({});
  const notOk = await fake({ '/api/ping': { status: 'busy' } });
  const notLibrary = await fake({ '/api/ping': { status: 'ok' } });
  const wrongShape = await fake({ '/api/ping': { status: 'ok' }, '/api/nav/config': { hi: 1 } });
  try {
    const failed = async (typed: unknown) => {
      const result = await testConnection(typed, 1500);
      assert.equal(result.ok, false);
      return (result as { message: string }).message;
    };
    assert.match(await failed(''), /Type the server's address/);
    assert.match(await failed(42), /Type the server's address/);
    assert.match(await failed('http://user:pass@host'), /doesn't look like a server address/);
    assert.match(await failed('host/path'), /nothing after the port/);
    assert.match(await failed(dead), /didn't answer/);
    assert.match(await failed(noPing.origin), /doesn't look like a digib00age library/);
    assert.match(await failed(notOk.origin), /doesn't look like a digib00age library/);
    assert.match(await failed(notLibrary.origin), /doesn't look like a digib00age library/);
    assert.match(await failed(wrongShape.origin), /doesn't look like a digib00age library/);
  } finally {
    for (const server of [noPing, notOk, notLibrary, wrongShape]) await server.close();
  }
});
