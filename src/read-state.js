// Read-state bridge between DSH's shared session status table and the
// aggregator. Completion and error reminders come from the same unread facts
// as the sidebar's dots; the ball's running state stays driven by the agent
// lifecycle events in host.js.

export const READ_STATE_DEBOUNCE_MS = 300;
export const MAX_MARK_READ_IDS = 64;

/**
 * @param {{
 *   agg: ReturnType<import('./status.js').createAggregator>,
 *   publish: () => void,
 *   log?: (message: string) => void,
 *   debounceMs?: number,
 *   isHiddenSession?: (sessionId: string) => boolean,
 * }} options
 */
export function createReadStateSync({ agg, publish, log = () => {}, debounceMs = READ_STATE_DEBOUNCE_MS, isHiddenSession = () => false }) {
  const pendingCompletions = new Map();
  const lastUnread = new Map();
  const dismissedUnread = new Set();
  // Once the Client has reported the session status table, completion and
  // error reminders come from that shared read state (plus its debounce),
  // while turn events only do transient hygiene. Before that first report
  // the event-driven path stays as a fallback.
  let sessionStatusKnown = false;

  function isHidden(sessionId) {
    try { return isHiddenSession(sessionId) === true; } catch { return false; }
  }

  function cancelPending(sessionId) {
    const pending = pendingCompletions.get(sessionId);
    if (!pending) return;
    clearTimeout(pending.timer);
    pendingCompletions.delete(sessionId);
  }

  function scheduleCompletion(sessionId, failed) {
    if (dismissedUnread.has(sessionId)) return;
    const known = agg.inspect(sessionId);
    if (known && (known.completedUnread || known.error)) {
      // Already surfaced: keep its kind in step if DSH's failed flag flips
      // while the session stays unread (for example, another turn finishes).
      if (Boolean(known.error) !== failed && (known.completedUnread || sessionStatusKnown)) {
        agg.markCompleted(sessionId, { failed });
        publish();
      }
      return;
    }
    const existing = pendingCompletions.get(sessionId);
    if (existing) {
      existing.failed = failed;
      return;
    }
    const timer = setTimeout(() => {
      pendingCompletions.delete(sessionId);
      if (dismissedUnread.has(sessionId)) return;
      try {
        agg.markCompleted(sessionId, { failed });
        publish();
        log('unread completion surfaced');
      } catch (error) {
        log(`unread completion failed: ${error?.message ?? error}`);
      }
    }, debounceMs);
    if (typeof timer.unref === 'function') timer.unref();
    pendingCompletions.set(sessionId, { timer, failed });
  }

  function handleSessionStatus({ items, running }) {
    try {
      sessionStatusKnown = true;
      const next = new Map();
      for (const { sessionId, failed } of Array.isArray(items) ? items : []) {
        if (typeof sessionId !== 'string' || sessionId.length === 0 || sessionId.length > 256) continue;
        if (isHidden(sessionId)) continue;
        next.set(sessionId, failed === true);
      }
      const runningNow = new Set();
      for (const sessionId of Array.isArray(running) ? running : []) {
        if (typeof sessionId === 'string' && sessionId.length > 0 && sessionId.length <= 256) runningNow.add(sessionId);
      }
      for (const sessionId of [...runningNow]) {
        if (isHidden(sessionId)) runningNow.delete(sessionId);
      }
      // The shared table's running flag only gates completion reminders here
      // (as the sidebar hides unread behind running). The ball's running state
      // itself stays driven by agent/status events: snapshot pushes can arrive
      // stale after the idle transition and must not revive running state.
      for (const sessionId of runningNow) {
        cancelPending(sessionId);
      }
      // Cancel any debounced completion the read state no longer backs,
      // including timers seeded by the event fallback before the first push
      // or for a session that never entered the unread set.
      for (const sessionId of [...pendingCompletions.keys()]) {
        if (next.has(sessionId)) continue;
        cancelPending(sessionId);
        dismissedUnread.delete(sessionId);
      }
      // A local dismissal (clear or opening a conversation) holds only while
      // DSH still reports the session unread; once it leaves the set, the
      // hold is gone and a later completion notifies normally.
      for (const sessionId of [...dismissedUnread]) {
        if (!next.has(sessionId)) dismissedUnread.delete(sessionId);
      }
      for (const sessionId of [...lastUnread.keys()]) {
        if (next.has(sessionId)) continue;
        // DSH no longer reports this session as unread: it was acknowledged
        // somewhere (sidebar dot, opened conversation, or our own write-back),
        // so the ball reminder drops with it.
        cancelPending(sessionId);
        dismissedUnread.delete(sessionId);
        lastUnread.delete(sessionId);
        if (agg.acknowledge(sessionId)) publish();
      }
      for (const [sessionId, failed] of next) {
        lastUnread.set(sessionId, failed);
        if (!runningNow.has(sessionId)) scheduleCompletion(sessionId, failed);
      }
    } catch (error) {
      log(`session status sync failed: ${error?.message ?? error}`);
    }
  }

  /** Reminder ids to dismiss from the ball, plus every session still unread in DSH. */
  function readMarkIds(reminderIds) {
    return [...new Set([...reminderIds, ...lastUnread.keys()])].slice(0, MAX_MARK_READ_IDS);
  }

  /** Locally dismiss ids while DSH still reports them unread, and drop pending timers. */
  function dismiss(sessionIds) {
    for (const id of sessionIds) {
      if (lastUnread.has(id)) dismissedUnread.add(id);
      cancelPending(id);
    }
  }

  function dispose() {
    for (const pending of pendingCompletions.values()) clearTimeout(pending.timer);
    pendingCompletions.clear();
  }

  return {
    get known() { return sessionStatusKnown; },
    pendingCompletions,
    lastUnread,
    dismissedUnread,
    scheduleCompletion,
    handleSessionStatus,
    readMarkIds,
    dismiss,
    dispose,
  };
}
