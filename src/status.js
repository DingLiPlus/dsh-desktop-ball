/**
 * Pure aggregation state machine for the DSH desktop status ball.
 *
 * Inputs are the Host events the plugin subscribes to; the outputs are:
 *  - snapshot(): the legacy counts-only snapshot (no session-identifying data);
 *  - view(): rich in-memory rows for the local overlay only;
 *  - buildPanel(): reminder/running rows after applying the user's fixed filters.
 *
 * No IO, no timers, no DSH imports — unit-testable with `node --test`.
 * Priority: waiting > error > running > idle. A successful turn produces a
 * separate "completed, unread" reminder; it is never inferred from going idle.
 */

export const STATE_RANK = Object.freeze({ idle: 0, running: 1, error: 2, waiting: 3 });

/**
 * Text for the optional ball badge: visible notifications only.
 * Running tasks never contribute. Zero hides the badge; counts above 99
 * collapse to the compact "99+" form.
 */
export function formatBadgeCount(notifications) {
  const n = Number(notifications);
  const total = Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
  if (total <= 0) return '';
  return total > 99 ? '99+' : String(total);
}

export const LABELS = Object.freeze({
  idle: '空闲',
  thinking: '思考中',
  tool: '执行工具',
  subagent: '子代理工作中',
  waiting: '等待你处理',
  waitApproval: '等待确认',
  waitQuestion: '等待回答',
  waitGeneral: '等待处理',
  error: '出错',
  completed: '已完成',
  running: '运行中',
});

const WAIT_KINDS = new Set(['approval', 'question', 'general']);
const REMINDER_RANK = Object.freeze({ waiting: 0, error: 1, completed: 2, running: 3 });

function cleanId(id) {
  return typeof id === 'string' && id.length > 0;
}

function cleanTitle(value) {
  if (typeof value !== 'string') return '';
  // Single-line display title only; cap the in-memory copy as a safety bound.
  return value.replace(/\s+/g, ' ').trim().slice(0, 160);
}

/**
 * @param {{ now?: () => number }} [options]
 */
export function createAggregator({ now = () => Date.now() } = {}) {
  /** @type {Map<string, any>} */
  const sessions = new Map();
  /** @type {{kind: string, label: string, at: number} | null} */
  let activity = null;
  function slot(id) {
    let s = sessions.get(id);
    if (s === undefined) {
      const t = now();
      s = {
        status: 'idle', tools: 0, waiting: 0, waitKinds: [], waitMuted: false, waitAt: 0, error: false, errorAt: 0,
        completedAt: 0, completedUnread: false, subagents: new Set(), lastTool: null,
        title: '', createdAt: 0, updatedAt: t, runningAt: 0, disposed: false,
      };
      sessions.set(id, s);
    }
    return s;
  }

  function touch(kind, label) {
    activity = { kind, label, at: now() };
  }

  function ensure(id) {
    if (!cleanId(id)) return false;
    if (sessions.has(id)) return false;
    slot(id);
    return true;
  }

  function remove(id) {
    sessions.delete(id);
  }

  /** Retain a disposed parent's row while background subagents are still active. */
  function markDisposed(id) {
    if (!cleanId(id)) return;
    const s = sessions.get(id);
    if (s !== undefined) s.disposed = true;
  }

  /** Store only the single-line title and creation time; never any message text. */
  function setMeta(id, meta) {
    if (!cleanId(id) || meta === null || typeof meta !== 'object') return false;
    const s = slot(id);
    let changed = false;
    if (meta.title !== undefined) {
      const next = cleanTitle(meta.title);
      if (next !== s.title) { s.title = next; changed = true; }
    }
    if (Number.isFinite(Number(meta.createdAt))) {
      const createdAt = Number(meta.createdAt);
      if (createdAt !== s.createdAt) { s.createdAt = createdAt; changed = true; }
    }
    return changed;
  }

  function setStatus(id, status) {
    if (!cleanId(id)) return;
    const s = slot(id);
    const t = now();
    if (status === 'running') {
      const wasRunning = s.status === 'running';
      s.status = 'running';
      s.disposed = false;
      s.error = false;
      s.errorAt = 0;
      s.completedUnread = false;
      s.completedAt = 0;
      if (!wasRunning) { s.runningAt = t; s.updatedAt = t; }
      if (!wasRunning && s.tools === 0 && s.waiting === 0 && s.subagents.size === 0) {
        touch('thinking', LABELS.thinking);
      }
    } else if (status === 'idle') {
      if (s.status !== 'idle' || s.tools > 0 || s.waiting > 0 || s.subagents.size > 0) s.updatedAt = t;
      s.status = 'idle';
      s.tools = 0;
      s.waiting = 0;
      s.waitKinds = [];
      s.waitMuted = false;
      s.waitAt = 0;
      s.lastTool = null;
    }
  }

  function toolStart(id, toolName) {
    if (!cleanId(id)) return;
    const s = slot(id);
    s.tools += 1;
    s.lastTool = typeof toolName === 'string' && toolName.length > 0 ? toolName : null;
    s.updatedAt = now();
    touch('tool', LABELS.tool);
  }

  function toolEnd(id) {
    if (!cleanId(id)) return;
    const s = sessions.get(id);
    if (s === undefined) return;
    s.tools = Math.max(0, s.tools - 1);
    s.updatedAt = now();
  }

  function waitStart(id, kind) {
    if (!cleanId(id)) return;
    const s = slot(id);
    const normalized = WAIT_KINDS.has(kind) ? kind : 'general';
    s.waitKinds.push(normalized);
    s.waiting = s.waitKinds.length;
    // A newly arrived wait is a new notification, even when an earlier
    // pending wait was cleared while it remained unresolved.
    s.waitMuted = false;
    // Only a new wait refreshes the reminder timestamp. Unrelated activity
    // (tool/subagent updates) must not make the same pending wait look new.
    const t = now();
    s.waitAt = t;
    s.updatedAt = t;
    touch('wait', LABELS.waiting);
  }

  function waitEnd(id, kind) {
    if (!cleanId(id)) return;
    const s = sessions.get(id);
    if (s === undefined) return;
    if (s.waitKinds.length > 0) {
      if (kind === undefined) {
        s.waitKinds.pop();
      } else {
        const wanted = WAIT_KINDS.has(kind) ? kind : 'general';
        const index = s.waitKinds.lastIndexOf(wanted);
        if (index >= 0) s.waitKinds.splice(index, 1);
        else s.waitKinds.pop();
      }
    }
    s.waiting = s.waitKinds.length;
    if (s.waiting === 0) {
      s.waitMuted = false;
      s.waitAt = 0;
    }
    s.updatedAt = now();
  }

  function setError(id) {
    if (!cleanId(id)) return;
    const s = slot(id);
    const t = now();
    s.error = true;
    if (!s.errorAt) s.errorAt = t;
    s.updatedAt = t;
    touch('error', LABELS.error);
  }

  /**
   * A durable turn boundary: in-flight markers cannot survive it.
   * Only an explicit `{ kind: 'completed' }` reason creates a completion
   * reminder; aborted/interrupted/forked/max-tokens/blocked never do.
   * Error stays sticky until the next run clears it.
   */
  function endTurn(id, reason) {
    if (!cleanId(id)) return;
    const s = sessions.get(id);
    if (s === undefined) return;
    const kind = reason !== null && typeof reason === 'object' ? reason.kind : undefined;
    s.tools = 0;
    s.waiting = 0;
    s.waitKinds = [];
    s.waitMuted = false;
    s.waitAt = 0;
    s.lastTool = null;
    const t = now();
    if (kind === 'error') {
      if (!s.error) {
        s.error = true;
        if (!s.errorAt) s.errorAt = t;
        touch('error', LABELS.error);
      }
      s.updatedAt = t;
    } else if (kind === 'completed') {
      s.error = false;
      s.errorAt = 0;
      s.completedAt = t;
      s.completedUnread = true;
      s.updatedAt = t;
      touch('completed', LABELS.completed);
    } else if (kind !== undefined) {
      // A non-completed turn end clears completion state of any previous turn.
      s.completedUnread = false;
      s.completedAt = 0;
      s.updatedAt = t;
    }
  }

  /**
   * User opened this session from the overlay: acknowledge its completion
   * reminder and drop that session's sticky error display — the user has
   * seen the failure by opening it, so it must not pin the ball red until
   * an unlikely re-run. This mirrors clearReminders() scoped to one session.
   * A still-pending wait keeps its reminder: opening the conversation is
   * not an answer to the prompt. A later failure re-reminds as a fresh event.
   */
  function acknowledge(id) {
    if (!cleanId(id)) return false;
    const s = sessions.get(id);
    if (s === undefined) return false;
    const t = now();
    let changed = false;
    if (s.completedUnread) { s.completedUnread = false; changed = true; }
    if (s.error) { s.error = false; s.errorAt = 0; changed = true; }
    if (changed) s.updatedAt = t;
    return changed;
  }

  /**
   * Dismiss every notification currently represented in the panel. Clearing
   * is not acknowledgement of the underlying task state: a still-pending wait
   * remains visible on the ball, and a later wait/error event (or a new run
   * with a new completion) produces a new notification.
   *
   * Errors are different from waits: an error has no completion event of its
   * own and is otherwise sticky until that same session starts another run.
   * An old failed session that never runs again must not pin the whole ball
   * red after the user dismisses its notification, so clearing drops the
   * error display state as well. The real DSH session is never modified.
   */
  function clearReminders() {
    let cleared = 0;
    for (const s of sessions.values()) {
      if (s.waiting > 0 && !s.waitMuted) { s.waitMuted = true; cleared += 1; }
      if (s.error) { s.error = false; s.errorAt = 0; cleared += 1; }
      if (s.completedUnread) { s.completedUnread = false; cleared += 1; }
    }
    return cleared;
  }

  /**
   * Surface the unread completion DSH's session status table reports, shared
   * with the sidebar's green dot. DSH may name sessions the ball has never
   * observed, so unlike subagentStart this creates the row. A failed unread
   * completion surfaces as an error reminder; re-marking a session that is
   * already unread only refreshes its reminder time. Read-state
   * acknowledgement (the existing acknowledge) clears both kinds, keeping the
   * ball and the sidebar in agreement.
   */
  function markCompleted(id, { failed = false } = {}) {
    if (!cleanId(id)) return;
    const s = slot(id);
    const t = now();
    s.completedAt = t;
    s.completedUnread = true;
    if (failed) {
      if (!s.error) {
        s.error = true;
        s.errorAt = t;
      }
    } else if (s.error) {
      // The shared read state is authoritative while it is connected: an
      // unread completion whose latest turn succeeded is no longer an error.
      s.error = false;
      s.errorAt = 0;
    }
    s.updatedAt = t;
    touch(failed ? 'error' : 'completed', failed ? LABELS.error : LABELS.completed);
  }

  /** A subagent run is attributed to its parent session; it never counts as its own session. */
  function subagentStart(parentSessionId, runId) {
    if (!cleanId(parentSessionId)) return;
    // Never create a visible session for an unknown parent: that would turn a
    // nested subagent's direct creator into a ghost top-level session.
    const s = sessions.get(parentSessionId);
    if (s === undefined) return;
    const key = typeof runId === 'string' && runId.length > 0 ? runId : `anon-${s.subagents.size}`;
    if (s.subagents.has(key)) return;
    s.subagents.add(key);
    s.updatedAt = now();
    touch('subagent', LABELS.subagent);
  }

  function subagentEnd(parentSessionId, runId) {
    if (!cleanId(parentSessionId)) return;
    const s = sessions.get(parentSessionId);
    if (s === undefined) return;
    if (typeof runId === 'string' && runId.length > 0) s.subagents.delete(runId);
    else s.subagents.clear();
    if (s.subagents.size === 0 && s.disposed) { sessions.delete(parentSessionId); return; }
    s.updatedAt = now();
  }

  function derive(s) {
    if (s.waiting > 0) return 'waiting';
    if (s.error) return 'error';
    if (s.subagents.size > 0) return 'running';
    if (s.completedUnread) return 'idle';
    if (s.status === 'running' || s.tools > 0) return 'running';
    return 'idle';
  }

  function runningTone(s) {
    if (s.subagents.size > 0) return 'subagent';
    if (s.tools > 0) return 'tool';
    return 'thinking';
  }

  /**
   * Build the legacy counts-only snapshot sent to the overlay bubble.
   * Contains counts and generic labels only — never session titles, ids,
   * prompts, commands or error messages.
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

  /** Rich local-only rows. Never log or persist the returned structure. */
  function view() {
    const rows = [];
    for (const [id, s] of sessions.entries()) {
      const st = derive(s);
      let tone;
      let label;
      let reminder = null;
      let waitKind = null;
      let at = s.updatedAt;
      if (st === 'waiting') {
        tone = 'waiting';
        reminder = s.waitMuted ? null : 'waiting';
        waitKind = s.waitKinds.includes('approval') ? 'approval' : s.waitKinds.includes('question') ? 'question' : 'general';
        label = waitKind === 'approval' ? LABELS.waitApproval : waitKind === 'question' ? LABELS.waitQuestion : LABELS.waitGeneral;
        at = s.waitAt || s.updatedAt;
      } else if (st === 'error') {
        tone = 'error';
        reminder = 'error';
        label = LABELS.error;
        at = s.errorAt || s.updatedAt;
      } else if (st === 'running') {
        tone = runningTone(s);
        label = LABELS[tone];
        at = s.runningAt ? Math.max(s.runningAt, s.updatedAt) : s.updatedAt;
      } else if (s.completedUnread) {
        tone = 'completed';
        reminder = 'completed';
        label = LABELS.completed;
        at = s.completedAt || s.updatedAt;
      } else {
        tone = 'idle';
        label = LABELS.idle;
      }
      rows.push({
        id,
        title: s.title,
        createdAt: s.createdAt,
        state: st,
        tone,
        label,
        reminder,
        waitKind,
        at,
        isRunning: reminder === null && st === 'running',
      });
    }
    return { sessions: rows, at: now() };
  }

  function reset() {
    sessions.clear();
    activity = null;
  }

  /** Read-only introspection for tests. */
  function inspect(id) {
    const s = sessions.get(id);
    if (s === undefined) return undefined;
    return { ...s, waitKinds: [...s.waitKinds], subagents: new Set(s.subagents) };
  }

  return {
    ensure,
    remove,
    markDisposed,
    setMeta,
    setStatus,
    toolStart,
    toolEnd,
    waitStart,
    waitEnd,
    setError,
    endTurn,
    acknowledge,
    markCompleted,
    clearReminders,
    subagentStart,
    subagentEnd,
    snapshot,
    view,
    reset,
    inspect,
  };
}

/**
 * Apply the user's fixed reminder-type filters and build the overlay's
 * disjoint reminder list (first) and running-task list (second).
 */
export function buildPanel(sessions, options = {}) {
  const allow = {
    waiting: options.notifyWaiting !== false,
    error: options.notifyError !== false,
    completed: options.notifyCompleted !== false,
  };
  const items = [];
  let reminderCount = 0;
  let runningCount = 0;
  for (const row of Array.isArray(sessions) ? sessions : []) {
    if (!row || typeof row.id !== 'string' || row.id.length === 0) continue;
    if (row.reminder !== null && row.reminder !== undefined) {
      if (!allow[row.reminder]) continue;
      reminderCount += 1;
      items.push({ ...row, group: 'reminder', rank: REMINDER_RANK[row.reminder] ?? 9 });
    } else if (row.isRunning) {
      runningCount += 1;
      items.push({ ...row, group: 'running', rank: REMINDER_RANK.running });
    }
  }
  items.sort((a, b) => (a.rank - b.rank) || ((Number(b.at) || 0) - (Number(a.at) || 0)));
  return { rows: items, reminderCount, runningCount };
}
