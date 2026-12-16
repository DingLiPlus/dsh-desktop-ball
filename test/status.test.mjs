import test from 'node:test';
import assert from 'node:assert/strict';
import { createAggregator, STATE_RANK, LABELS } from '../status.js';

function make(clock = { t: 1000 }) {
  return { agg: createAggregator({ now: () => clock.t }), clock };
}

test('empty aggregator reports idle with zero counts', () => {
  const { agg } = make();
  const s = agg.snapshot();
  assert.equal(s.state, 'idle');
  assert.equal(s.detail, LABELS.idle);
  assert.deepEqual([s.running, s.waiting, s.error, s.idle, s.total], [0, 0, 0, 0, 0]);
  assert.equal(s.activity, null);
  assert.equal(s.type, 'state');
});

test('priority is waiting > error > running > idle across sessions', () => {
  assert.ok(STATE_RANK.waiting > STATE_RANK.error);
  assert.ok(STATE_RANK.error > STATE_RANK.running);
  assert.ok(STATE_RANK.running > STATE_RANK.idle);

  const { agg } = make();
  agg.ensure('a');
  agg.ensure('b');
  agg.ensure('c');
  agg.ensure('d');
  agg.setStatus('a', 'running');

  let s = agg.snapshot();
  assert.equal(s.state, 'running');
  assert.equal(s.detail, '思考中');
  assert.deepEqual([s.running, s.waiting, s.error, s.idle, s.total], [1, 0, 0, 3, 4]);

  agg.setError('b');
  s = agg.snapshot();
  assert.equal(s.state, 'error');
  assert.equal(s.detail, '出错');
  assert.deepEqual([s.running, s.waiting, s.error, s.idle], [1, 0, 1, 2]);

  agg.waitStart('c');
  s = agg.snapshot();
  assert.equal(s.state, 'waiting');
  assert.equal(s.detail, '等待你处理');
  assert.deepEqual([s.running, s.waiting, s.error, s.idle], [1, 1, 1, 1]);

  agg.waitEnd('c');
  agg.setStatus('a', 'idle');
  agg.setStatus('b', 'running'); // a new run clears the error
  s = agg.snapshot();
  assert.equal(s.state, 'running');
  assert.equal(s.detail, '思考中');
  assert.deepEqual([s.running, s.waiting, s.error, s.idle], [1, 0, 0, 3]);
});

test('running detail distinguishes thinking, tool and subagent', () => {
  const { agg } = make();
  agg.ensure('a');
  agg.setStatus('a', 'running');
  assert.equal(agg.snapshot().detail, '思考中');

  agg.toolStart('a', 'bash');
  assert.equal(agg.snapshot().detail, '执行工具');

  agg.subagentStart('a', 'run-1');
  assert.equal(agg.snapshot().detail, '子代理工作中');

  agg.subagentEnd('a', 'run-1');
  assert.equal(agg.snapshot().detail, '执行工具');

  agg.toolEnd('a');
  assert.equal(agg.snapshot().detail, '思考中');
});

test('tool and wait wrappers are balanced and tolerate extra ends', () => {
  const { agg } = make();
  agg.ensure('a');
  agg.setStatus('a', 'running');
  agg.toolStart('a', 'bash');
  agg.toolStart('a', 'read');
  assert.equal(agg.inspect('a').tools, 2);
  agg.toolEnd('a');
  agg.toolEnd('a');
  agg.toolEnd('a'); // extra end is clamped, never negative
  assert.equal(agg.inspect('a').tools, 0);
  assert.equal(agg.snapshot().state, 'running');

  agg.waitStart('a');
  assert.equal(agg.snapshot().state, 'waiting');
  agg.waitEnd('a');
  agg.waitEnd('a');
  assert.equal(agg.inspect('a').waiting, 0);
  assert.equal(agg.snapshot().state, 'running');

  // Ends for an unknown session are harmless.
  agg.toolEnd('ghost');
  agg.waitEnd('ghost');
  assert.equal(agg.snapshot().total, 1);
});

test('turn end clears transient markers but keeps a sticky error', () => {
  const { agg } = make();
  agg.ensure('a');
  agg.setStatus('a', 'running');
  agg.toolStart('a', 'bash');
  agg.waitStart('a');
  agg.subagentStart('a', 'run-1');
  agg.endTurn('a');
  const s0 = agg.inspect('a');
  assert.deepEqual([s0.tools, s0.waiting, s0.subagents.size], [0, 0, 0]);

  agg.setStatus('a', 'idle');
  agg.setError('a');
  assert.equal(agg.snapshot().state, 'error');
  agg.endTurn('a');
  assert.equal(agg.snapshot().state, 'error', 'error survives a turn boundary');
  agg.setStatus('a', 'idle');
  assert.equal(agg.snapshot().state, 'error', 'error survives going idle');
  agg.setStatus('a', 'running');
  assert.equal(agg.snapshot().state, 'running', 'a new run clears the error');
});

test('idle status clears transient counters, including orphaned wrappers', () => {
  const { agg } = make();
  agg.ensure('a');
  agg.setStatus('a', 'running');
  agg.toolStart('a', 'bash');
  agg.waitStart('a');
  agg.subagentStart('a', 'run-1');
  agg.setStatus('a', 'idle');
  const s = agg.inspect('a');
  assert.deepEqual([s.status, s.tools, s.waiting, s.subagents.size], ['idle', 0, 0, 0]);
  assert.equal(agg.snapshot().state, 'idle');
});

test('remove and reset drop every session and its counts', () => {
  const { agg } = make();
  agg.setStatus('a', 'running');
  agg.setStatus('b', 'running');
  agg.toolStart('b', 'bash');
  agg.remove('a');
  assert.equal(agg.snapshot().total, 1);
  assert.equal(agg.inspect('a'), undefined);
  agg.remove('missing');
  assert.equal(agg.snapshot().total, 1);
  agg.reset();
  assert.equal(agg.snapshot().total, 0);
  assert.equal(agg.snapshot().activity, null);
});

test('subagent runs are attributed to the parent and never add sessions', () => {
  const { agg } = make();
  agg.setStatus('parent', 'running');
  agg.toolStart('parent', 'subagent');
  agg.subagentStart('parent', 'r1');
  agg.subagentStart('parent', 'r1'); // duplicate start ignored
  assert.equal(agg.snapshot().total, 1);
  assert.equal(agg.inspect('parent').subagents.size, 1);
  agg.subagentStart('parent', 'r2');
  assert.equal(agg.inspect('parent').subagents.size, 2);
  agg.subagentEnd('parent', 'r1');
  assert.equal(agg.snapshot().detail, '子代理工作中');
  agg.subagentEnd('parent', 'r2');
  assert.equal(agg.snapshot().detail, '执行工具');
  agg.subagentEnd('ghost', 'r9'); // harmless
  assert.equal(agg.snapshot().total, 1);
});

test('activity tracks the most recent event with its time and generic label', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.setStatus('a', 'running');
  assert.deepEqual(agg.snapshot().activity, { kind: 'thinking', label: '思考中', at: 1000 });
  clock.t = 2000;
  agg.toolStart('a', 'bash');
  assert.deepEqual(agg.snapshot().activity, { kind: 'tool', label: '执行工具', at: 2000 });
  clock.t = 3000;
  agg.waitStart('a');
  assert.deepEqual(agg.snapshot().activity, { kind: 'wait', label: '等待你处理', at: 3000 });
  clock.t = 4000;
  agg.setError('a');
  assert.deepEqual(agg.snapshot().activity, { kind: 'error', label: '出错', at: 4000 });
  agg.setStatus('a', 'idle');
  // Going idle does not erase what happened most recently.
  assert.equal(agg.snapshot().activity.kind, 'error');
  assert.equal(agg.snapshot().activity.label, '出错');
});

test('snapshots never carry session-identifying or message content', () => {
  const { agg } = make();
  agg.setStatus('secret-session-id', 'running');
  agg.toolStart('secret-session-id', 'bash');
  agg.setError('secret-session-id', 'some secret error text');
  agg.waitStart('secret-session-id');
  const json = JSON.stringify(agg.snapshot());
  assert.ok(!json.includes('secret-session-id'));
  assert.ok(!json.includes('secret error text'));
  assert.ok(!json.includes('bash'));
});

test('garbage ids are ignored safely', () => {
  const { agg } = make();
  agg.ensure('');
  agg.ensure(null);
  agg.setStatus(undefined, 'running');
  agg.toolStart(42, 'x');
  agg.waitStart('', undefined);
  agg.subagentStart(undefined, 'r');
  agg.toolEnd(null);
  assert.equal(agg.snapshot().total, 0);
  assert.equal(agg.snapshot().state, 'idle');
});
