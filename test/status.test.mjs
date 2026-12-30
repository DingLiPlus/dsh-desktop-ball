import test from 'node:test';
import assert from 'node:assert/strict';
import { createAggregator, buildPanel, formatBadgeCount, STATE_RANK, LABELS } from '../src/status.js';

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
  assert.deepEqual([s0.tools, s0.waiting, s0.subagents.size], [0, 0, 1]);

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
  assert.deepEqual([s.status, s.tools, s.waiting, s.subagents.size], ['idle', 0, 0, 1]);
  assert.equal(agg.snapshot().state, 'running');
  assert.equal(agg.snapshot().tone, 'subagent');
  agg.subagentEnd('a', 'run-1');
  assert.equal(agg.snapshot().state, 'idle');
});

test('a running subagent keeps the parent session active after the main turn ends', () => {
  const { agg } = make();
  agg.setStatus('parent', 'running');
  agg.toolStart('parent', 'task');
  agg.subagentStart('parent', 'run-1');
  agg.toolEnd('parent');
  agg.endTurn('parent', { kind: 'completed' });
  agg.setStatus('parent', 'idle');

  const snap = agg.snapshot();
  assert.equal(snap.state, 'running');
  assert.equal(snap.tone, 'subagent');
  assert.equal(snap.detail, LABELS.subagent);
  const row = agg.view().sessions.find(r => r.id === 'parent');
  assert.equal(row.state, 'running');
  assert.equal(row.tone, 'subagent');
  assert.equal(row.isRunning, true);
  assert.equal(row.reminder, null);

  agg.subagentEnd('parent', 'run-1');
  assert.equal(agg.snapshot().state, 'idle');
  const settled = agg.view().sessions.find(r => r.id === 'parent');
  assert.equal(settled.reminder, 'completed');
});

test('disposing the parent agent keeps its row until the background subagent ends', () => {
  const { agg } = make();
  agg.setStatus('parent', 'running');
  agg.subagentStart('parent', 'run-1');
  agg.markDisposed('parent');
  assert.equal(agg.snapshot().total, 1);
  assert.equal(agg.snapshot().tone, 'subagent');
  agg.subagentEnd('parent', 'run-1');
  assert.equal(agg.snapshot().total, 0);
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

test('only an explicit completed turn reason creates a completion reminder', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  for (const kind of ['aborted', 'blocked', 'max-tokens', 'interrupted', 'forked']) {
    agg.ensure('a');
    agg.setStatus('a', 'running');
    clock.t += 100;
    agg.endTurn('a', { kind });
    agg.setStatus('a', 'idle');
    assert.equal(agg.view().sessions[0].reminder, null, kind);
    assert.equal(agg.view().sessions[0].tone, 'idle', kind);
  }
  agg.setStatus('a', 'running');
  clock.t = 3000;
  agg.endTurn('a', { kind: 'completed' });
  agg.setStatus('a', 'idle');
  const row = agg.view().sessions[0];
  assert.equal(row.reminder, 'completed');
  assert.equal(row.tone, 'completed');
  assert.equal(row.isRunning, false);
  assert.equal(row.at, 3000);
  assert.equal(agg.snapshot().state, 'idle');
  assert.equal(agg.snapshot().running, 0);
  assert.equal(agg.snapshot().idle, 1);
});

test('view shows completion immediately at a turn boundary even before idle status', () => {
  const { agg } = make();
  agg.setStatus('a', 'running');
  agg.endTurn('a', { kind: 'completed' });
  assert.equal(agg.view().sessions[0].reminder, 'completed');
  assert.equal(agg.view().sessions[0].isRunning, false);
  assert.equal(agg.snapshot().running, 0);
  // A new run clears the old completion reminder.
  agg.setStatus('a', 'running');
  assert.equal(agg.view().sessions[0].reminder, null);
  assert.equal(agg.view().sessions[0].isRunning, true);
});

test('an error turn reason is recorded even if agent/error was not observed', () => {
  const { agg } = make();
  agg.setStatus('a', 'running');
  agg.endTurn('a', { kind: 'error', error: { message: 'private failure' } });
  agg.setStatus('a', 'idle');
  const row = agg.view().sessions[0];
  assert.equal(row.reminder, 'error');
  assert.equal(row.label, LABELS.error);
  assert.equal(row.isRunning, false);
  assert.equal(agg.snapshot().state, 'error');
  assert.ok(!JSON.stringify(agg.view()).includes('private failure'));
});

test('acknowledge clears the completion reminder and sticky error, leaves a pending wait', () => {
  const { agg } = make();
  agg.setStatus('a', 'running');
  agg.endTurn('a', { kind: 'completed' });
  assert.equal(agg.acknowledge('a'), true);
  assert.equal(agg.acknowledge('a'), false);
  assert.equal(agg.view().sessions[0].reminder, null);
  assert.equal(agg.acknowledge('missing'), false);
  agg.setStatus('b', 'running');
  agg.waitStart('b', 'approval');
  assert.equal(agg.acknowledge('b'), false);
  assert.equal(agg.view().sessions.find(r => r.id === 'b').reminder, 'waiting');
  agg.waitEnd('b', 'approval');
  agg.endTurn('b', { kind: 'error' });
  agg.setStatus('b', 'idle');
  assert.equal(agg.acknowledge('b'), true);
  const cleared = agg.view().sessions.find(r => r.id === 'b');
  assert.equal(cleared.reminder, null);
  assert.equal(cleared.state, 'idle');
  assert.equal(agg.snapshot().error, 0);
  assert.equal(agg.acknowledge('b'), false);
  // A later failure in the same session reminds again as a fresh event.
  agg.setError('b');
  assert.equal(agg.view().sessions.find(r => r.id === 'b').reminder, 'error');
  assert.equal(agg.snapshot().state, 'error');
  assert.equal(agg.acknowledge('b'), true);
  // Opening the session also answers the notification while a prompt is
  // still pending: the wait stays visible, only the error display drops.
  agg.setStatus('d', 'running');
  agg.endTurn('d', { kind: 'error' });
  agg.setStatus('d', 'idle');
  agg.waitStart('d', 'question');
  assert.equal(agg.view().sessions.find(r => r.id === 'd').reminder, 'waiting');
  assert.equal(agg.acknowledge('d'), true);
  assert.equal(agg.view().sessions.find(r => r.id === 'd').reminder, 'waiting');
  agg.waitEnd('d', 'question');
  assert.equal(agg.view().sessions.find(r => r.id === 'd').reminder, null);
  assert.equal(agg.snapshot().error, 0);
});

test('wait kinds label approval, question and generic waits without losing balance', () => {
  const { agg } = make();
  agg.waitStart('a', 'question');
  assert.equal(agg.view().sessions[0].waitKind, 'question');
  assert.equal(agg.view().sessions[0].label, LABELS.waitQuestion);
  agg.waitStart('a', 'approval');
  assert.equal(agg.view().sessions[0].waitKind, 'approval');
  assert.equal(agg.view().sessions[0].label, LABELS.waitApproval);
  agg.waitEnd('a', 'question');
  assert.equal(agg.inspect('a').waiting, 1);
  assert.equal(agg.view().sessions[0].waitKind, 'approval');
  agg.waitEnd('a', 'approval');
  assert.equal(agg.inspect('a').waiting, 0);
  agg.waitEnd('a', 'approval');
  assert.equal(agg.inspect('a').waiting, 0);
  agg.waitStart('a');
  assert.equal(agg.view().sessions[0].waitKind, 'general');
  assert.equal(agg.view().sessions[0].label, LABELS.waitGeneral);
});

test('read state drives completion and error reminders for sessions DSH marks unread', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  // DSH's session status table is authoritative: it may name sessions the
  // ball has never observed, so markCompleted creates the row.
  agg.markCompleted('dsh-only', {});
  let row = agg.view().sessions.find(r => r.id === 'dsh-only');
  assert.equal(row.reminder, 'completed');
  assert.equal(row.tone, 'completed');
  assert.equal(row.at, 1000);
  assert.equal(buildPanel(agg.view().sessions).reminderCount, 1);

  // A failed unread completion surfaces as an error reminder.
  clock.t = 2000;
  agg.markCompleted('dsh-failed', { failed: true });
  row = agg.view().sessions.find(r => r.id === 'dsh-failed');
  assert.equal(row.reminder, 'error');
  assert.equal(row.state, 'error');
  assert.equal(row.at, 2000);
  assert.equal(agg.snapshot().error, 1);

  // Re-marking an already-unread session refreshes its reminder time only.
  clock.t = 3000;
  agg.markCompleted('dsh-only', {});
  row = agg.view().sessions.find(r => r.id === 'dsh-only');
  assert.equal(row.reminder, 'completed');
  assert.equal(row.at, 3000);

  // Read-state acknowledgement (the sidebar dot was cleared) drops both kinds.
  assert.equal(agg.acknowledge('dsh-only'), true);
  assert.equal(agg.acknowledge('dsh-failed'), true);
  assert.equal(agg.acknowledge('dsh-only'), false);
  assert.equal(agg.view().sessions.find(r => r.id === 'dsh-only').reminder, null);
  assert.equal(agg.snapshot().error, 0);

  // Garbage ids are ignored.
  agg.markCompleted('', {});
  agg.markCompleted(null, { failed: true });
  assert.equal(agg.view().sessions.find(r => r.id === 'dsh-only').reminder, null);
});

test('read-state completion does not drop waiting priority or background subagents', () => {
  const { agg } = make();
  agg.setStatus('a', 'running');
  agg.waitStart('a', 'approval');
  agg.markCompleted('a', {});
  assert.equal(agg.view().sessions.find(r => r.id === 'a').reminder, 'waiting');

  agg.setStatus('b', 'running');
  agg.subagentStart('b', 'run-1');
  agg.markCompleted('b', {});
  const row = agg.view().sessions.find(r => r.id === 'b');
  assert.equal(row.state, 'running');
  assert.equal(row.tone, 'subagent', 'completed reminder yields while a background subagent runs');
  assert.equal(row.reminder, null);
  agg.subagentEnd('b', 'run-1');
  assert.equal(agg.view().sessions.find(r => r.id === 'b').reminder, 'completed');
});

test('read-state failure flag flips an already unread reminder in both directions', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.markCompleted('s', {});
  assert.equal(agg.view().sessions.find(r => r.id === 's').reminder, 'completed');

  clock.t = 2000;
  agg.markCompleted('s', { failed: true });
  let row = agg.view().sessions.find(r => r.id === 's');
  assert.equal(row.reminder, 'error');
  assert.equal(row.state, 'error');
  assert.equal(row.at, 2000);

  clock.t = 3000;
  agg.markCompleted('s', { failed: false });
  row = agg.view().sessions.find(r => r.id === 's');
  assert.equal(row.reminder, 'completed');
  assert.equal(row.state, 'idle');
  assert.equal(row.at, 3000);
  assert.equal(agg.snapshot().error, 0);
});

test('titles are normalized metadata and stay out of the legacy snapshot', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.ensure('secret-id');
  assert.equal(agg.setMeta('secret-id', { title: '  第一行\n\t第二行  ', createdAt: 900 }), true);
  clock.t = 5000;
  assert.equal(agg.setMeta('secret-id', { title: '第一行 第二行' }), false);
  const row = agg.view().sessions[0];
  assert.equal(row.id, 'secret-id');
  assert.equal(row.title, '第一行 第二行');
  assert.equal(row.createdAt, 900);
  assert.equal(row.at, 1000, 'title refresh must not reorder by row activity');
  const generic = JSON.stringify(agg.snapshot());
  assert.ok(!generic.includes('secret-id'));
  assert.ok(!generic.includes('第一行'));
});

test('buildPanel filters enabled reminder types and separates reminders from running tasks', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.setStatus('run', 'running');
  agg.toolStart('run', 'secret-tool');
  agg.setStatus('waiting', 'running');
  agg.waitStart('waiting', 'approval');
  agg.setStatus('error', 'running');
  agg.endTurn('error', { kind: 'error' });
  agg.setStatus('done', 'running');
  clock.t = 2000;
  agg.endTurn('done', { kind: 'completed' });
  agg.setStatus('done', 'idle');
  agg.ensure('idle');

  const all = buildPanel(agg.view().sessions);
  assert.equal(all.reminderCount, 3);
  assert.equal(all.runningCount, 1);
  assert.deepEqual(all.rows.map(r => r.tone), ['waiting', 'error', 'completed', 'tool']);
  assert.deepEqual(all.rows.map(r => r.group), ['reminder', 'reminder', 'reminder', 'running']);
  assert.ok(!JSON.stringify(all).includes('secret-tool'));

  const filtered = buildPanel(agg.view().sessions, { notifyWaiting: true, notifyError: false, notifyCompleted: false });
  assert.equal(filtered.reminderCount, 1);
  assert.equal(filtered.runningCount, 1);
  assert.deepEqual(filtered.rows.map(r => r.tone), ['waiting', 'tool']);

  const none = buildPanel(agg.view().sessions, { notifyWaiting: false, notifyError: false, notifyCompleted: false });
  assert.equal(none.reminderCount, 0);
  assert.deepEqual(none.rows.map(r => r.group), ['running']);
});

test('buildPanel sorts same-group reminders newest first and ignores malformed rows', () => {
  const rows = [
    { id: 'old', reminder: 'completed', at: 10, isRunning: false },
    { id: 'new', reminder: 'completed', at: 20, isRunning: false },
    { id: 'run', reminder: null, at: 99, isRunning: true },
    null,
    { id: '' },
  ];
  const result = buildPanel(rows);
  assert.deepEqual(result.rows.map(r => r.id), ['new', 'old', 'run']);
  assert.equal(result.reminderCount, 2);
  assert.equal(result.runningCount, 1);
});

test('clearReminders clears every notification kind and leaves running tasks only', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.setStatus('run', 'running');
  agg.toolStart('run', 'bash');
  agg.waitStart('waiting', 'approval');
  clock.t = 2000;
  agg.setError('error');
  agg.setStatus('done', 'running');
  clock.t = 3000;
  agg.endTurn('done', { kind: 'completed' });
  agg.setStatus('done', 'idle');

  let panel = buildPanel(agg.view().sessions);
  assert.equal(panel.reminderCount, 3);
  assert.equal(panel.runningCount, 1);
  assert.equal(agg.clearReminders(), 3);
  assert.equal(agg.clearReminders(), 0);

  panel = buildPanel(agg.view().sessions);
  assert.equal(panel.reminderCount, 0);
  assert.equal(panel.runningCount, 1);
  assert.deepEqual(panel.rows.map(r => [r.id, r.group, r.isRunning]), [['run', 'running', true]]);

  // Clearing does not pretend an unresolved wait vanished.
  assert.equal(agg.snapshot().state, 'waiting');
  assert.equal(agg.snapshot().error, 0, 'cleared error no longer counts toward the ball');
  assert.equal(agg.view().sessions.find(r => r.id === 'waiting').reminder, null);
  assert.equal(agg.view().sessions.find(r => r.id === 'error').reminder, null);
  assert.notEqual(agg.view().sessions.find(r => r.id === 'error').tone, 'error');
  assert.equal(agg.view().sessions.find(r => r.id === 'done').reminder, null);
});

test('clearing an old error lets a new running task drive the ball again', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.setStatus('failed', 'running');
  clock.t = 2000;
  agg.endTurn('failed', { kind: 'error' });
  agg.setStatus('failed', 'idle');

  // A different session is already running while the failed one stays sticky.
  clock.t = 3000;
  agg.setStatus('next', 'running');
  agg.toolStart('next', 'bash');
  assert.equal(agg.snapshot().state, 'error', 'un-dismissed error still wins priority');

  assert.equal(agg.clearReminders(), 1);
  const snap = agg.snapshot();
  assert.equal(snap.state, 'running');
  assert.equal(snap.tone, 'tool');
  assert.equal(snap.detail, LABELS.tool);
  assert.deepEqual([snap.running, snap.waiting, snap.error], [1, 0, 0]);
  const failed = agg.view().sessions.find(r => r.id === 'failed');
  assert.equal(failed.tone, 'idle', 'cleared failed session is no longer shown as red');
  assert.equal(failed.reminder, null);
  assert.equal(agg.inspect('failed').error, false);
  assert.deepEqual(buildPanel(agg.view().sessions).rows.map(r => r.id), ['next']);

  // Unrelated events or another clear must not resurrect the dismissed error.
  agg.toolEnd('next');
  agg.setStatus('next', 'idle');
  assert.equal(agg.snapshot().state, 'idle');
  assert.equal(agg.snapshot().tone, 'idle');
  assert.equal(agg.clearReminders(), 0);

  // Only a genuinely fresh error turns the ball red again, with its new time.
  clock.t = 4000;
  agg.endTurn('failed', { kind: 'error' });
  assert.equal(agg.snapshot().state, 'error');
  assert.equal(agg.snapshot().tone, 'error');
  assert.equal(agg.view().sessions.find(r => r.id === 'failed').reminder, 'error');
  assert.equal(agg.view().sessions.find(r => r.id === 'failed').at, 4000);
});

test('clearing the only error returns the ball to idle and a new run still works', () => {
  const { agg } = make();
  agg.ensure('only');
  agg.endTurn('only', { kind: 'error' });
  assert.equal(agg.snapshot().state, 'error');
  assert.equal(agg.clearReminders(), 1);
  assert.equal(agg.snapshot().state, 'idle');
  assert.equal(agg.snapshot().tone, 'idle');
  assert.equal(agg.view().sessions.find(r => r.id === 'only').tone, 'idle');
  assert.equal(agg.clearReminders(), 0);
  agg.setStatus('only', 'running');
  assert.equal(agg.snapshot().state, 'running');
  assert.equal(agg.snapshot().tone, 'thinking');
});

test('badge text counts only visible notifications, hiding zero and capping at 99+', () => {
  assert.equal(formatBadgeCount(0), '');
  assert.equal(formatBadgeCount(-2), '');
  assert.equal(formatBadgeCount('bad'), '');
  assert.equal(formatBadgeCount(1), '1');
  assert.equal(formatBadgeCount(2), '2');
  assert.equal(formatBadgeCount(99), '99');
  assert.equal(formatBadgeCount(100), '99+');
  assert.equal(formatBadgeCount(1000), '99+');
  assert.equal(formatBadgeCount(1.9), '1');
  assert.equal(formatBadgeCount(99.9), '99');
  assert.equal(formatBadgeCount('4'), '4');
});

test('running tasks do not contribute to the badge; only notifications do', () => {
  const rows = [
    { id: 'run-a', isRunning: true, reminder: null },
    { id: 'run-b', isRunning: true, reminder: null },
    { id: 'wait', isRunning: true, reminder: 'waiting' },
  ];
  const panel = buildPanel(rows);
  assert.equal(panel.runningCount, 2);
  assert.equal(panel.reminderCount, 1);
  assert.equal(formatBadgeCount(panel.reminderCount), '1');
  const hidden = buildPanel(rows, { notifyWaiting: false });
  assert.equal(hidden.runningCount, 2);
  assert.equal(hidden.reminderCount, 0);
  assert.equal(formatBadgeCount(hidden.reminderCount), '');
});

test('cleared waiting and error notifications return only for fresh events', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.waitStart('w', 'question');
  agg.setError('e');
  agg.clearReminders();
  assert.equal(buildPanel(agg.view().sessions).reminderCount, 0);

  clock.t = 2000;
  agg.waitStart('w', 'approval');
  clock.t = 3000;
  agg.setError('e');
  assert.equal(buildPanel(agg.view().sessions).reminderCount, 2);

  // The older pending wait ending keeps the newly arrived wait visible.
  agg.waitEnd('w', 'question');
  assert.notEqual(agg.view().sessions.find(r => r.id === 'w').reminder, null);
  agg.clearReminders();
  agg.waitEnd('w', 'approval');
  assert.equal(agg.view().sessions.find(r => r.id === 'w').reminder, null);
  // A next run starts a clean notification cycle.
  agg.setStatus('e', 'running');
  agg.setStatus('e', 'idle');
  agg.setError('e');
  assert.equal(agg.view().sessions.find(r => r.id === 'e').reminder, 'error');
});

test('a pending wait keeps its reminder timestamp across unrelated updates', () => {
  const clock = { t: 1000 };
  const { agg } = make(clock);
  agg.ensure('w');
  agg.waitStart('w', 'approval');
  const first = agg.view().sessions.find(r => r.id === 'w');
  assert.equal(first.reminder, 'waiting');
  assert.equal(first.at, 1000);

  clock.t = 3000;
  agg.toolStart('w', 'bash');
  agg.toolEnd('w');
  agg.subagentStart('w', 'run-a');
  const later = agg.view().sessions.find(r => r.id === 'w');
  assert.equal(later.reminder, 'waiting');
  assert.equal(later.at, 1000, 'unrelated activity must not change the reminder key');

  // A genuinely new concurrent wait gets a fresh reminder timestamp.
  clock.t = 4000;
  agg.waitStart('w', 'question');
  assert.equal(agg.view().sessions.find(r => r.id === 'w').at, 4000);
  clock.t = 5000;
  agg.waitEnd('w', 'question');
  assert.equal(agg.view().sessions.find(r => r.id === 'w').at, 4000);
  clock.t = 6000;
  agg.waitEnd('w', 'approval');
  assert.equal(agg.view().sessions.find(r => r.id === 'w').at, 6000);
});

test('subagent updates for an unknown nested parent never create a ghost session', () => {
  const { agg } = make();
  agg.ensure('root');
  agg.setStatus('root', 'running');
  agg.subagentStart('subagent-a', 'run-b');
  agg.endTurn('subagent-a', { kind: 'completed' });
  assert.equal(agg.snapshot().total, 1);
  assert.equal(agg.inspect('subagent-a'), undefined);
  assert.equal(agg.inspect('root').subagents.size, 0);
  assert.equal(agg.view().sessions.filter(r => r.id === 'subagent-a').length, 0);
  assert.equal(buildPanel(agg.view().sessions).reminderCount, 0);
});
