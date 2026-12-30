import test from 'node:test';
import assert from 'node:assert/strict';
import { createAggregator, buildPanel } from '../src/status.js';
import { createReadStateSync } from '../src/read-state.js';

function setup(debounceMs = 5) {
  const clock = { t: 1000 };
  const agg = createAggregator({ now: () => clock.t });
  const sync = createReadStateSync({ agg, publish: () => {}, debounceMs });
  return { agg, sync, clock };
}

const tick = (ms = 20) => new Promise((resolve) => setTimeout(resolve, ms));

test('acknowledging a completed reminder never turns a finished session into thinking', async () => {
  const { agg, sync, clock } = setup();
  // The agent lifecycle has already returned to idle when the turn ends.
  agg.setStatus('s', 'idle');
  clock.t = 2000;
  // A status push still carrying running=true arrives (for example, one
  // produced before the idle transition). It must not revive running state.
  sync.handleSessionStatus({ items: [], running: ['s'] });
  // The next push reports the unread completion and no running session.
  sync.handleSessionStatus({ items: [{ sessionId: 's', failed: false }], running: [] });
  await tick();
  let row = agg.view().sessions.find((r) => r.id === 's');
  assert.equal(row.reminder, 'completed');
  // Clicking the row acknowledges the unread state on both sides.
  clock.t = 3000;
  sync.handleSessionStatus({ items: [], running: [] });
  row = agg.view().sessions.find((r) => r.id === 's');
  assert.equal(row.reminder, null);
  assert.equal(row.state, 'idle', 'a completed, acknowledged session must not show as thinking');
  assert.equal(agg.snapshot().state, 'idle');
});

test('a running session hides its unread completion until the run stops', async () => {
  const { agg, sync, clock } = setup();
  sync.handleSessionStatus({ items: [{ sessionId: 's', failed: false }], running: ['s'] });
  await tick();
  assert.equal(buildPanel(agg.view().sessions).reminderCount, 0, 'no completion reminder while the session is running');

  clock.t = 2000;
  sync.handleSessionStatus({ items: [{ sessionId: 's', failed: false }], running: [] });
  await tick();
  const row = agg.view().sessions.find((r) => r.id === 's');
  assert.equal(row.reminder, 'completed');
  assert.equal(row.state, 'idle');
});

test('dismissing from the ball holds the reminder only while DSH still reports it unread', async () => {
  const { agg, sync, clock } = setup();
  clock.t = 1000;
  sync.handleSessionStatus({ items: [{ sessionId: 's', failed: false }], running: [] });
  await tick();
  assert.equal(agg.view().sessions.find((r) => r.id === 's').reminder, 'completed');

  assert.deepEqual(sync.readMarkIds([]), ['s']);
  agg.clearReminders();
  sync.dismiss(['s']);
  assert.equal(sync.dismissedUnread.has('s'), true);
  // A stale push still reporting unread must not resurrect the reminder.
  sync.handleSessionStatus({ items: [{ sessionId: 's', failed: false }], running: [] });
  await tick();
  assert.equal(agg.view().sessions.find((r) => r.id === 's').reminder, null);
  // Acknowledge on the sidebar drops it; a later fresh unread notifies again.
  sync.handleSessionStatus({ items: [], running: [] });
  assert.equal(sync.dismissedUnread.has('s'), false);
  clock.t = 4000;
  sync.handleSessionStatus({ items: [{ sessionId: 's', failed: false }], running: [] });
  await tick();
  assert.equal(agg.view().sessions.find((r) => r.id === 's').reminder, 'completed');
});

test('auxiliary subagent sessions never become ball rows or completion reminders', async () => {
  const clock = { t: 1000 };
  const agg = createAggregator({ now: () => clock.t });
  const sync = createReadStateSync({
    agg,
    publish: () => {},
    debounceMs: 5,
    isHiddenSession: (id) => id.startsWith('mnemon-review-'),
  });
  sync.handleSessionStatus({
    items: [
      { sessionId: 'main', failed: false },
      { sessionId: 'mnemon-review-v1-1', failed: false },
    ],
    running: ['mnemon-review-v1-1'],
  });
  await tick();
  let rows = agg.view().sessions;
  assert.deepEqual(rows.map((r) => r.id), ['main']);
  assert.equal(rows.find((r) => r.id === 'main').reminder, 'completed');
  assert.equal(agg.snapshot().total, 1);

  // A hidden subagent only completing later must not surface either.
  clock.t = 2000;
  sync.handleSessionStatus({
    items: [{ sessionId: 'mnemon-review-v1-2', failed: true }],
    running: [],
  });
  await tick();
  rows = agg.view().sessions;
  assert.equal(rows.some((r) => r.id.startsWith('mnemon-review-')), false);
  assert.equal(agg.snapshot().error, 0);
  sync.dispose();
});

test('known flips once the status table has been reported', () => {
  const { sync } = setup();
  assert.equal(sync.known, false);
  sync.handleSessionStatus({ items: [], running: [] });
  assert.equal(sync.known, true);
});
