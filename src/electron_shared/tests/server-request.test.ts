import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pingServer, readBody, readJson, serverRequest, ShownError, useFetch } from '../server-request.ts';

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

// Security review, 21 December 2026, finding 5: an answer is read as it arrives and given up once it passes its limit.

/** An answer that sends [chunk] for ever, with no length, and counts what was pulled from it. */
function endless(chunk: Uint8Array): { response: Response; pulled: () => number; cancelled: () => boolean } {
  let pulled = 0;
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    pull(controller) {
      pulled += chunk.length;
      controller.enqueue(chunk);
    },
    cancel() {
      cancelled = true;
    },
  });
  return { response: new Response(body), pulled: () => pulled, cancelled: () => cancelled };
}

test('an answer that never ends is given up once it passes the limit, and the rest is not read', async () => {
  const sent = endless(new Uint8Array(64 * 1024));
  await assert.rejects(readBody(sent.response, 1024 * 1024, 'Too big.'), (error) => error instanceof ShownError && error.message === 'Too big.');
  assert.ok(sent.pulled() < 2 * 1024 * 1024, `read ${sent.pulled()} bytes`);
  assert.ok(sent.cancelled());
});

test('an answer that says it is too large is not read at all', async () => {
  const sent = endless(new Uint8Array(1024));
  const response = new Response(sent.response.body, { headers: { 'Content-Length': String(10 * 1024 * 1024) } });
  await assert.rejects(readBody(response, 1024 * 1024, 'Too big.'), /Too big/);
  assert.ok(sent.pulled() <= 1024 * 2);
});

test('an answer within the limit comes back whole, in one piece or many, and empty is empty', async () => {
  assert.deepEqual([...(await readBody(new Response(new Uint8Array([1, 2, 3])), 3, 'x'))], [1, 2, 3]);
  const parts = new ReadableStream<Uint8Array>({
    start(controller) {
      for (const part of [[1], [2, 3], [4]]) controller.enqueue(new Uint8Array(part));
      controller.close();
    },
  });
  assert.deepEqual([...(await readBody(new Response(parts), 4, 'x'))], [1, 2, 3, 4]);
  assert.equal((await readBody(new Response(null), 4, 'x')).length, 0);
  await assert.rejects(readBody(new Response(new Uint8Array(5)), 4, 'x'), /x/);
});

test('JSON is read within its limit, and what is not JSON fails as response.json() does', async () => {
  assert.deepEqual(await readJson(new Response('{"status":"ok"}')), { status: 'ok' });
  await assert.rejects(readJson(new Response('not json')), SyntaxError);
  await assert.rejects(readJson(new Response('[1,2,3]'), 3), ShownError);
});
