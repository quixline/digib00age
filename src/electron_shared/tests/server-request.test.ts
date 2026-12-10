import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pingServer, serverRequest, ShownError, useFetch } from '../server-request.ts';

const signal = () => AbortSignal.timeout(1000);

test('a redirect is refused, whatever the server says', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async (_input, init) => {
    assert.equal(init?.redirect, 'error');
    throw new TypeError('fetch failed', { cause: new Error('unexpected redirect') });
  });
  await assert.rejects(serverRequest('http://a', '/x', signal()), /tried to redirect the app/);
});

test('a server that does not answer says so, naming it', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => {
    throw new TypeError('fetch failed');
  });
  await assert.rejects(serverRequest('http://a', '/x', signal()), (error) => {
    return error instanceof ShownError && error.message === "The server at http://a didn't answer.";
  });
});

test('a 404 says what the caller wants it to say', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => new Response('', { status: 404 }));
  await assert.rejects(serverRequest('http://a', '/x', signal()), /couldn't find that\./);
  await assert.rejects(serverRequest('http://a', '/x', signal(), 'No such comic.'), /No such comic\./);
});

test('another error status is reported with its number', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => new Response('', { status: 500 }));
  await assert.rejects(serverRequest('http://a', '/x', signal()), /error \(500\)/);
});

test('ping is true only for a digib00age answer', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => Response.json({ status: 'ok' }));
  assert.equal(await pingServer('http://a'), true);
  useFetch(async () => Response.json({ status: 'no' }));
  assert.equal(await pingServer('http://a'), false);
  useFetch(async () => new Response('<html>', { status: 200 }));
  assert.equal(await pingServer('http://a'), false);
  useFetch(async () => {
    throw new TypeError('fetch failed');
  });
  assert.equal(await pingServer('http://a'), false);
});
