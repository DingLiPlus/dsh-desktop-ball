import test from 'node:test';
import assert from 'node:assert/strict';
import { installWaitObservers, createSessionRootMap } from '../src/host.js';
import { createAggregator, buildPanel } from '../src/status.js';

/** Minimal Cordis waterfall: prepended hooks run outermost and next() is optional. */
function createWaterfall() {
  const hooks = [];
  return {
    on(name, callback, options = {}) {
      const hook = { name, callback, options };
      if (options.prepend) hooks.unshift(hook);
      else hooks.push(hook);
      return () => {};
    },
    dispatch(name, thisArg, payload) {
      const matching = hooks.filter((hook) => hook.name === name);
      let index = 0;
      const step = () => {
        const hook = matching[index++];
        if (!hook) return Promise.reject(new Error('no answerer'));
        return hook.callback.call(thisArg, payload, step);
      };
      return step();
    },
  };
}

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

test('nested subagent sessions and their waits resolve to the root user session', () => {
  const rootAgent = { id: 'root', session: { header: { origin: 'user' } } };
  const childA = { id: 'child-a', session: { header: { origin: 'subagent', parentSession: 'root' } } };
  const childB = { id: 'child-b', session: { header: { origin: 'subagent', parentSession: 'child-a' } } };
  const agents = new Map([['root', rootAgent], ['child-a', childA], ['child-b', childB]]);
  const roots = createSessionRootMap({ agents: { get: (id) => agents.get(id) } });
  assert.equal(roots.rootForSession('root'), 'root');
  assert.equal(roots.rootForSession('child-a'), 'root');
  assert.equal(roots.rootForSession('child-b'), 'root');
  assert.equal(roots.waitSessionFor(childB), 'root');
  assert.equal(roots.waitSessionFor(rootAgent), 'root');
  roots.rememberAgentRoot(childB);
  assert.equal(roots.rootForSession('child-b'), 'root');
  assert.equal(roots.rootForSession('missing'), undefined);
  assert.equal(roots.waitSessionFor({ id: 'orphan', session: { header: { origin: 'subagent', parentSession: 'missing' } } }), undefined);
  roots.forget('child-b');
  assert.equal(roots.waitSessionFor(childB), 'root', 'falls back to the live agent lineage after disposal');
});

test('question wait is visible while a claiming answerer is open and clears after it settles', async () => {
  const bus = createWaterfall();
  const agg = createAggregator();
  const pending = deferred();
  let publishes = 0;
  agg.setStatus('s1', 'running');
  agg.toolStart('s1', 'ask_user_question');
  assert.equal(agg.snapshot().tone, 'tool');

  // Mirrors DSH's Client forwarder: it claims the waterfall by returning the
  // user's answer and does not call next() while the dialog is open.
  bus.on('user-questions/request', async () => pending.promise);
  installWaitObservers(bus, agg, () => { publishes += 1; });

  const agent = { id: 's1' };
  const result = bus.dispatch('user-questions/request', agent, { agent, questions: [] });
  assert.equal(agg.snapshot().tone, 'waiting');
  assert.equal(agg.snapshot().waiting, 1);
  const panel = buildPanel(agg.view().sessions, { notifyWaiting: true });
  assert.equal(panel.reminderCount, 1);
  assert.equal(panel.runningCount, 0);
  assert.equal(panel.rows[0].reminder, 'waiting');
  assert.equal(panel.rows[0].waitKind, 'question');
  assert.equal(publishes, 1);

  pending.resolve({ answers: [{ id: 'q', selected: ['ok'] }] });
  await result;
  assert.equal(agg.snapshot().waiting, 0);
  // The tool wrapper is still in flight until the question returns; the next
  // publish from tools/execute finally returns the session to thinking.
  assert.equal(agg.snapshot().tone, 'tool');
  agg.toolEnd('s1');
  agg.setStatus('s1', 'idle');
  assert.equal(agg.snapshot().tone, 'idle');
  assert.equal(publishes, 2);
});

test('approval wait uses the scoped agent receiver and clears even when claimed', async () => {
  const bus = createWaterfall();
  const agg = createAggregator();
  const pending = deferred();
  agg.setStatus('s2', 'running');
  bus.on('approval/request', async function (req, next) { return pending.promise; });
  installWaitObservers(bus, agg, () => {});

  // Approval delivery binds the scoped Agent as `this`; payload need not carry it.
  const result = bus.dispatch('approval/request', { id: 's2' }, {});
  assert.equal(agg.snapshot().tone, 'waiting');
  assert.equal(agg.snapshot().waiting, 1);
  const panel = buildPanel(agg.view().sessions, { notifyWaiting: true });
  assert.equal(panel.rows[0].reminder, 'waiting');
  assert.equal(panel.rows[0].waitKind, 'approval');

  pending.resolve('approved');
  await result;
  assert.equal(agg.snapshot().waiting, 0);
});

test('wait state is released when the dialog is dismissed with an error', async () => {
  const bus = createWaterfall();
  const agg = createAggregator();
  agg.setStatus('s3', 'running');
  bus.on('user-questions/request', async () => { throw new Error('cancelled'); });
  installWaitObservers(bus, agg, () => {});
  await assert.rejects(bus.dispatch('user-questions/request', { id: 's3' }, { agent: { id: 's3' } }), /cancelled/);
  assert.equal(agg.snapshot().waiting, 0);
});
