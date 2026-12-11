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

test('a plain request is a GET with no body', async (t) => {
  t.after(() => useFetch(fetch));
  let seen: RequestInit | undefined;
  useFetch(async (_input, init) => {
    seen = init;
    return new Response('{}');
  });
  await serverRequest('http://a', '/x', signal());
  assert.equal(seen?.method, 'GET');
  assert.equal(seen?.body, undefined);
});

test('a POST sends its JSON, and still refuses redirects', async (t) => {
  t.after(() => useFetch(fetch));
  let seen: RequestInit | undefined;
  useFetch(async (_input, init) => {
    seen = init;
    return new Response('{}');
  });
  await serverRequest('http://a', '/x', signal(), undefined, { method: 'POST', json: { current_page: 3 } });
  assert.equal(seen?.method, 'POST');
  assert.equal(seen?.body, '{"current_page":3}');
  assert.deepEqual(seen?.headers, { 'Content-Type': 'application/json' });
  assert.equal(seen?.redirect, 'error');
});

test('an error carries the server\'s status, so a caller can tell a refusal from a server that is down', async (t) => {
  t.after(() => useFetch(fetch));
  useFetch(async () => new Response('', { status: 404 }));
  await assert.rejects(serverRequest('http://a', '/x', signal()), (e) => e instanceof ShownError && e.status === 404);
  useFetch(async () => new Response('', { status: 503 }));
  await assert.rejects(serverRequest('http://a', '/x', signal()), (e) => e instanceof ShownError && e.status === 503);
  useFetch(async () => {
    throw new TypeError('fetch failed');
  });
  await assert.rejects(serverRequest('http://a', '/x', signal()), (e) => e instanceof ShownError && e.status === undefined);
});
