/**
 * Pure aggregation state machine for the DSH desktop status ball.
 *
 * Inputs are the Host events the plugin subscribes to; the output is one global
 * snapshot. No IO, no timers, no DSH imports — unit-testable with `node --test`.
 *
 * Priority: waiting > error > running > idle.
 */

export const STATE_RANK = Object.freeze({ idle: 0, running: 1, error: 2, waiting: 3 });

export const LABELS = Object.freeze({
  idle: '空闲',
  thinking: '思考中',
  tool: '执行工具',
  subagent: '子代理工作中',
  waiting: '等待你处理',
  error: '出错',
  running: '运行中',
});

/**
 * @param {{ now?: () => number }} [options]
 */
export function createAggregator({ now = () => Date.now() } = {}) {
  /** @type {Map<string, {status: 'idle'|'running', tools: number, waiting: number, error: boolean, subagents: Set<string>, lastTool: string|null}>} */
  const sessions = new Map();
  /** @type {{kind: string, label: string, at: number} | null} */
  let activity = null;
  /** @type {Set<string>} */
  const seenSubagentRuns = new Set();

  function slot(id) {
    let s = sessions.get(id);
    if (s === undefined) {
      s = { status: 'idle', tools: 0, waiting: 0, error: false, subagents: new Set(), lastTool: null };
      sessions.set(id, s);
    }
    return s;
  }

  function touch(kind, label) {
    activity = { kind, label, at: now() };
  }

  function ensure(id) {
    if (typeof id !== 'string' || id.length === 0) return null;
    if (sessions.has(id)) return false;
    slot(id);
    return true;
  }

  function remove(id) {
    sessions.delete(id);
  }

  function setStatus(id, status) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = slot(id);
    if (status === 'running') {
      const wasRunning = s.status === 'running';
      s.status = 'running';
      s.error = false;
      if (!wasRunning && s.tools === 0 && s.waiting === 0 && s.subagents.size === 0) {
        touch('thinking', LABELS.thinking);
      }
    } else if (status === 'idle') {
      s.status = 'idle';
      s.tools = 0;
      s.waiting = 0;
      s.subagents.clear();
      s.lastTool = null;
    }
  }

  function toolStart(id, toolName) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = slot(id);
    s.tools += 1;
    s.lastTool = typeof toolName === 'string' && toolName.length > 0 ? toolName : null;
    touch('tool', LABELS.tool);
  }

  function toolEnd(id) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = sessions.get(id);
    if (s === undefined) return;
    s.tools = Math.max(0, s.tools - 1);
  }

  function waitStart(id) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = slot(id);
    s.waiting += 1;
    touch('wait', LABELS.waiting);
  }

  function waitEnd(id) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = sessions.get(id);
    if (s === undefined) return;
    s.waiting = Math.max(0, s.waiting - 1);
  }

  function setError(id) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = slot(id);
    s.error = true;
    touch('error', LABELS.error);
  }

  /** A durable turn boundary: in-flight markers cannot survive it. Error stays until the next run. */
  function endTurn(id) {
    if (typeof id !== 'string' || id.length === 0) return;
    const s = sessions.get(id);
    if (s === undefined) return;
    s.tools = 0;
    s.waiting = 0;
    s.subagents.clear();
    s.lastTool = null;
  }

  /** A subagent run is attributed to its parent session; it never counts as its own session. */
  function subagentStart(parentSessionId, runId) {
    if (typeof parentSessionId !== 'string' || parentSessionId.length === 0) return;
    const s = slot(parentSessionId);
    const key = typeof runId === 'string' && runId.length > 0 ? runId : `anon-${s.subagents.size}`;
    if (s.subagents.has(key)) return;
    s.subagents.add(key);
    seenSubagentRuns.add(key);
    touch('subagent', LABELS.subagent);
  }

  function subagentEnd(parentSessionId, runId) {
    if (typeof parentSessionId !== 'string' || parentSessionId.length === 0) return;
    const s = sessions.get(parentSessionId);
    if (s === undefined) return;
    if (typeof runId === 'string' && runId.length > 0) s.subagents.delete(runId);
    else s.subagents.clear();
  }

  function derive(s) {
    if (s.waiting > 0) return 'waiting';
    if (s.error) return 'error';
    if (s.status === 'running') return 'running';
    // A tool already in flight before the status transition still means busy.
    if (s.tools > 0) return 'running';
    return 'idle';
  }

  /**
   * Build the snapshot sent to the overlay. Contains counts and generic labels
   * only — never session titles, prompts, commands or error messages.
   */
  function snapshot() {
    const counts = { idle: 0, running: 0, waiting: 0, error: 0 };
    let toolActive = false;
    let subagentActive = false;
    for (const s of sessions.values()) {
      const st = derive(s);
      counts[st] += 1;
      if (st === 'running') {
        if (s.subagents.size > 0) subagentActive = true;
        if (s.tools > 0) toolActive = true;
      }
    }

    let state = 'idle';
    if (counts.waiting > 0) state = 'waiting';
    else if (counts.error > 0) state = 'error';
    else if (counts.running > 0) state = 'running';

    let detail = LABELS.idle;
    let tone = state;
    if (state === 'waiting') detail = LABELS.waiting;
    else if (state === 'error') detail = LABELS.error;
    else if (state === 'running') {
      if (subagentActive) {
        detail = LABELS.subagent;
        tone = 'subagent';
      } else if (toolActive) {
        detail = LABELS.tool;
        tone = 'tool';
      } else {
        detail = LABELS.thinking;
        tone = 'thinking';
      }
    }

    return {
      type: 'state',
      state,
      tone,
      detail,
      running: counts.running,
      waiting: counts.waiting,
      error: counts.error,
      idle: counts.idle,
      total: sessions.size,
      activity: activity === null ? null : { ...activity },
      ts: now(),
    };
  }

  function reset() {
    sessions.clear();
    seenSubagentRuns.clear();
    activity = null;
  }

  /** Read-only introspection for tests. */
  function inspect(id) {
    const s = sessions.get(id);
    if (s === undefined) return undefined;
    return { ...s, subagents: new Set(s.subagents) };
  }

  return {
    ensure,
    remove,
    setStatus,
    toolStart,
    toolEnd,
    waitStart,
    waitEnd,
    setError,
    endTurn,
    subagentStart,
    subagentEnd,
    snapshot,
    reset,
    inspect,
  };
}
