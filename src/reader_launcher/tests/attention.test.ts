import { test } from 'node:test';
import assert from 'node:assert/strict';
import { watchForAttention, type AttentionDeps } from '../src/main/attention.ts';

// A fake clock: timers run only when the test says so.
function setup(over: Partial<AttentionDeps> = {}) {
  const events: string[] = [];
  const timers: { run: () => void; cancelled: boolean }[] = [];
  let clicked: (() => void) | undefined;
  const deps: AttentionDeps = {
    isInFront: () => false,
    raise: () => {},
    notify: (title, body, onClick) => {
      events.push(`notify ${title} | ${body}`);
      clicked = onClick;
      return { close: () => events.push('close') };
    },
    later: (run) => {
      const timer = { run, cancelled: false };
      timers.push(timer);
      return () => (timer.cancelled = true);
    },
    ...over,
  };
  const fire = () => timers.filter((t) => !t.cancelled).forEach((t) => t.run());
  return { deps, events, fire, click: () => clicked?.() };
}

test('a window that is not in front gets a notification once the wait is over', () => {
  const { deps, events, fire } = setup();
  watchForAttention(deps, 'Reader', 'Allow comics from http://library:9800?');
  assert.deepEqual(events, []); // not at once: the window may be about to come forward
  fire();
  assert.equal(events.length, 1);
  assert.match(events[0], /Allow comics from http:\/\/library:9800\?/);
  assert.match(events[0], /click/i);
});

test('a window that is in front gets no notification', () => {
  const { deps, events, fire } = setup({ isInFront: () => true });
  watchForAttention(deps, 'Reader', 'Allow?');
  fire();
  assert.deepEqual(events, []);
});

test('an answer given before the wait is over means no notification at all', () => {
  const { deps, events, fire } = setup();
  const stop = watchForAttention(deps, 'Reader', 'Allow?');
  stop();
  fire();
  assert.deepEqual(events, []);
});

test('an answer given after the notification closes it', () => {
  const { deps, events, fire } = setup();
  const stop = watchForAttention(deps, 'Reader', 'Allow?');
  fire();
  stop();
  assert.equal(events.at(-1), 'close');
});

test('clicking the notification raises the window', () => {
  let raised = 0;
  const { deps, fire, click } = setup({ raise: () => raised++ });
  watchForAttention(deps, 'Reader', 'Allow?');
  fire();
  click();
  assert.equal(raised, 1);
});

test('a system that cannot show notifications is left alone', () => {
  const { deps, fire } = setup({ notify: () => null });
  const stop = watchForAttention(deps, 'Reader', 'Allow?');
  fire();
  assert.doesNotThrow(stop);
});

test('a notification that fails to show does not break the prompt', () => {
  const { deps, fire } = setup({
    notify: () => {
      throw new Error('No notification service.');
    },
  });
  const stop = watchForAttention(deps, 'Reader', 'Allow?');
  assert.doesNotThrow(fire);
  assert.doesNotThrow(stop);
});
