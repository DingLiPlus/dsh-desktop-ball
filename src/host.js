// DSH desktop status ball — Host half.
//
// Subscribes to Cordis session/agent events, folds them into one global
// snapshot (status.js) and streams that snapshot to a PowerShell/WPF overlay
// child process over stdin (JSON lines). Nothing is written into DSH sessions;
// no HTTP port is opened; no session content leaves the Host.
import { spawn } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createAggregator, buildPanel, formatBadgeCount } from './status.js';
import { installBridge } from './bridge.js';
import { createReadStateSync } from './read-state.js';

export const name = 'dsh-desktop-ball';
export const inject = ['agents', 'webServer'];

const PKG_DIR = dirname(fileURLToPath(import.meta.url));
const OVERLAY = join(PKG_DIR, 'overlay.ps1');
const WINDOWS_POWERSHELL = 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
const STATE_DIR = join(process.env.USERPROFILE || homedir(), '.dsh', 'desktop-ball');
const HOST_LOG = join(STATE_DIR, 'host.log');

const RESTART_WINDOW_MS = 60_000;
const MAX_RESTARTS = 3;
const RESTART_DELAY_MS = 800;
const DUPLICATE_DELAY_MS = 500;

function hostLog(message) {
  try {
    mkdirSync(STATE_DIR, { recursive: true });
    appendFileSync(HOST_LOG, `${new Date().toISOString()} ${message}\n`, 'utf8');
    // Keep the diagnostics file tiny.
    // (Overlay rotations handle the window log; this is only lifecycle lines.)
  } catch { /* diagnostics must never break the plugin */ }
}

function clamp(value, min, max, fallback) {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}

/** Volatile fields arrive as Cordis config references (`{ get() }`); plain values pass through. */
function readConfigValue(value) {
  if (value !== null && typeof value === 'object' && typeof value.get === 'function') {
    try { return value.get(); } catch { return undefined; }
  }
  return value;
}

export function normalizeConfig(raw) {
  const cfg = raw !== null && typeof raw === 'object' ? raw : {};
  const showBubble = readConfigValue(cfg.showBubble);
  const bool = (value, fallback) => {
    const v = readConfigValue(value);
    return v === undefined || v === null ? fallback : Boolean(v);
  };
  const SOUND_IDS = ['none', 'soft', 'crisp', 'ding', 'alert'];
  const sound = (value, fallback) => {
    const v = readConfigValue(value);
    return SOUND_IDS.includes(v) ? v : fallback;
  };
  const rawDuration = Number(readConfigValue(cfg.reminderDuration));
  const reminderDuration = [0, 5, 10, 20, 30].includes(rawDuration) ? rawDuration : 10;
  return {
    size: clamp(readConfigValue(cfg.size), 48, 96, 50),
    opacity: clamp(readConfigValue(cfg.opacity), 0.3, 1, 0.6),
    showCount: bool(cfg.showCount, true),
    showBubble: showBubble === undefined ? true : Boolean(showBubble),
    edgeSnap: bool(cfg.edgeSnap, true),
    reminderEnabled: bool(cfg.reminderEnabled, true),
    notifyWaiting: bool(cfg.notifyWaiting, true),
    notifyError: bool(cfg.notifyError, true),
    notifyCompleted: bool(cfg.notifyCompleted, true),
    reminderDuration,
    waitForInteraction: bool(cfg.waitForInteraction, false),
    soundEnabled: bool(cfg.soundEnabled, false),
    soundWaiting: sound(cfg.soundWaiting, 'soft'),
    soundError: sound(cfg.soundError, 'alert'),
    soundCompleted: sound(cfg.soundCompleted, 'ding'),
  };
}

// Cordis identifies volatile fields through the shared cosmokit reference
// protocol. We implement the tiny protocol locally instead of depending on the
// private @deepseek-ai/cosmokit package, so the bundle stays dependency-free.
const VOLATILE_WRITE = Symbol.for('cosmokit.volatile.write');

function makeVolatile(value) {
  let current = value;
  return Object.freeze({
    get: () => current,
    [VOLATILE_WRITE]: (next) => { current = next; },
  });
}

const CONFIG_META = Object.freeze({
  description: 'DSH 桌面悬浮球：外观、通知浮窗、通知类型与自动收起时长。',
});

// Schemastery JSON descriptor. Every node (root and children) carries toJSON():
// dsh-settings' `volatileForm()` rebuilds each volatile child with
// `new Schema(child.toJSON())`; a child without toJSON makes `describe()` throw
// and breaks the Plugins/Settings configuration mirror.
function descriptor(field) {
  return {
    type: field.type,
    meta: { ...field.meta },
    ...(field.dict
      ? { dict: Object.fromEntries(Object.entries(field.dict).map(([key, child]) => [key, descriptor(child)])) }
      : {}),
    ...(field.inner ? { inner: descriptor(field.inner) } : {}),
    toJSON() {
      return JSON.parse(JSON.stringify({ ...this, toJSON: undefined }));
    },
  };
}

// All three fields are volatile, so the Host applies edits through
// `loader/volatile-update` without remounting the plugin.
const CONFIG_DICT = {
  size: descriptor({
    type: 'number',
    meta: {
      volatile: true, default: 50, min: 48, max: 96, step: 1,
      description: '悬浮球直径（DIP），范围 48–96，默认 50。',
    },
  }),
  opacity: descriptor({
    type: 'number',
    meta: {
      volatile: true, default: 0.6, min: 0.3, max: 1, step: 0.05,
      description: '球体不透明度，范围 0.3–1，默认 0.6（60%）。',
    },
  }),
  showCount: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '是否显示通知数量（运行中任务不计入），默认开启。悬浮球在右上角显示；靠边收成细条后，改为在朝屏幕内侧的一边显示透明底徽标：空心胶囊细描边、内部完全透明，白字保持直立并沿细条方向排列，只显示数字（如「2」；左右侧条逐位竖排，顶部横条横向排列），以深色投影保持清晰、不随透明度变淡。通知数为 0 时隐藏，超过 99 显示 99+；悬停展开浮窗时数量直接显示在浮窗中，徽标暂时让位。',
    },
  }),
  showBubble: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '鼠标悬停在悬浮球、贴边竖条或旁边的透明底数字徽标上时是否显示可点击的通知浮窗，默认开启；徽标本身保持鼠标穿透。关闭后仍可单击打开、双击唤回及使用右键菜单。',
    },
  }),
  edgeSnap: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '将悬浮球拖近屏幕左边缘、右边缘或顶部边缘时是否吸附并收成极细的液态玻璃条（左右为竖条、顶部为横条），默认开启；拖动细条离开边缘可恢复为悬浮球。',
    },
  }),
  reminderEnabled: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '有新通知时是否自动弹出通知浮窗，默认开启。关闭后仍可悬停或单击查看可交互列表、点击图钉图标保持展开（固定后变蓝）和双击唤回 DSH。',
    },
  }),
  notifyWaiting: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '等待确认或回答时计入通知并自动浮出，默认开启。',
    },
  }),
  notifyError: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '会话出错时计入通知并自动浮出，默认开启。',
    },
  }),
  notifyCompleted: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '会话成功完成一轮任务时计入通知并自动浮出，默认开启。',
    },
  }),
  reminderDuration: descriptor({
    type: 'number',
    meta: {
      volatile: true, default: 10, min: 0, max: 30, step: 5,
      description: '自动弹出后多久收起（秒）：5 / 10 / 20 / 30，0 表示不自动收起。默认 10。',
    },
  }),
  waitForInteraction: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: false,
      description: '开启后，通知浮窗自动弹出时不会立刻开始关闭倒计时，而是等检测到系统里有鼠标或键盘活动后才开始倒计时；期间不操作就保持展开。默认关闭。',
    },
  }),
  soundEnabled: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: false,
      description: '是否在出现等待确认、任务出错、任务完成三类通知时播放提示音。默认关闭。',
    },
  }),
  soundWaiting: descriptor({
    type: 'string',
    meta: {
      volatile: true, default: 'soft',
      description: '等待确认 / 回答通知的提示音：none 静音、soft 柔和、crisp 清脆、ding 叮咚、alert 提醒。',
    },
  }),
  soundError: descriptor({
    type: 'string',
    meta: {
      volatile: true, default: 'alert',
      description: '任务出错通知的提示音：none 静音、soft 柔和、crisp 清脆、ding 叮咚、alert 提醒。',
    },
  }),
  soundCompleted: descriptor({
    type: 'string',
    meta: {
      volatile: true, default: 'ding',
      description: '任务完成通知的提示音：none 静音、soft 柔和、crisp 清脆、ding 叮咚、alert 提醒。',
    },
  }),
};

export const Config = descriptor({
  type: 'object',
  meta: { ...CONFIG_META },
  dict: CONFIG_DICT,
});

Config['~standard'] = {
  version: 1,
  vendor: 'schemastery',
  validate(value) {
    try {
      const plain = normalizeConfig(value);
      return {
        value: {
          size: makeVolatile(plain.size),
          opacity: makeVolatile(plain.opacity),
          showCount: makeVolatile(plain.showCount),
          showBubble: makeVolatile(plain.showBubble),
          edgeSnap: makeVolatile(plain.edgeSnap),
          reminderEnabled: makeVolatile(plain.reminderEnabled),
          notifyWaiting: makeVolatile(plain.notifyWaiting),
          notifyError: makeVolatile(plain.notifyError),
          notifyCompleted: makeVolatile(plain.notifyCompleted),
          reminderDuration: makeVolatile(plain.reminderDuration),
          waitForInteraction: makeVolatile(plain.waitForInteraction),
          soundEnabled: makeVolatile(plain.soundEnabled),
          soundWaiting: makeVolatile(plain.soundWaiting),
          soundError: makeVolatile(plain.soundError),
          soundCompleted: makeVolatile(plain.soundCompleted),
        },
      };
    } catch (error) {
      return { issues: [{ message: error instanceof Error ? error.message : String(error) }] };
    }
  },
};

function headerOf(agent) {
  return agent && agent.session && agent.session.header ? agent.session.header : undefined;
}

/** Top-level user sessions only: subagent runs are folded into their parent. */
function isTopAgent(agent) {
  const header = headerOf(agent);
  return Boolean(agent) && header?.origin !== 'subagent';
}

/** A wait raised by a subagent is surfaced on its parent session instead. */
function waitingSessionId(agent) {
  if (!agent) return undefined;
  const header = headerOf(agent);
  if (header?.origin === 'subagent') {
    return typeof header.parentSession === 'string' && header.parentSession.length > 0 ? header.parentSession : undefined;
  }
  return typeof agent.id === 'string' && agent.id.length > 0 ? agent.id : undefined;
}

/**
 * Resolve live subagent sessions to their top-level user session. Subagent
 * lifecycle payloads carry the *direct* creator, which can itself be a
 * subagent when the configured depth allows grandchildren.
 */
export function createSessionRootMap(ctx) {
  const rootBySession = new Map();

  function rootForSession(sessionId, seen = new Set()) {
    if (typeof sessionId !== 'string' || sessionId.length === 0 || seen.has(sessionId)) return undefined;
    if (rootBySession.has(sessionId)) return rootBySession.get(sessionId);
    seen.add(sessionId);
    let agent;
    try { agent = typeof ctx.agents?.get === 'function' ? ctx.agents.get(sessionId) : undefined; } catch { agent = undefined; }
    if (!agent) return undefined;
    const header = headerOf(agent);
    if (header?.origin === 'subagent') {
      const parent = typeof header.parentSession === 'string' ? header.parentSession : '';
      const root = rootForSession(parent, seen);
      if (root) rootBySession.set(sessionId, root);
      return root;
    }
    rootBySession.set(sessionId, sessionId);
    return sessionId;
  }

  function link(sessionId, root) {
    if (typeof sessionId === 'string' && sessionId.length > 0 && typeof root === 'string' && root.length > 0) {
      rootBySession.set(sessionId, root);
    }
  }

  function rememberAgentRoot(agent) {
    if (!agent || typeof agent.id !== 'string' || agent.id.length === 0) return;
    const header = headerOf(agent);
    if (header?.origin === 'subagent') {
      const parent = typeof header.parentSession === 'string' ? header.parentSession : '';
      const root = rootForSession(parent);
      if (root) rootBySession.set(agent.id, root);
    } else {
      rootBySession.set(agent.id, agent.id);
    }
  }

  function forget(sessionId) {
    if (typeof sessionId === 'string') rootBySession.delete(sessionId);
  }

  function waitSessionFor(agent) {
    if (!agent) return undefined;
    const header = headerOf(agent);
    if (header?.origin === 'subagent') {
      const parent = typeof header.parentSession === 'string' ? header.parentSession : '';
      return parent ? rootForSession(parent) : undefined;
    }
    return typeof agent.id === 'string' && agent.id.length > 0 ? agent.id : undefined;
  }

  return { rootForSession, link, rememberAgentRoot, forget, waitSessionFor };
}

/**
 * Observe blocking approvals/questions without claiming them.
 * DSH's Client forwarder is an earlier waterfall listener and can return an
 * answer without calling next(), so these pass-through wrappers must be
 * prepended; a normal append-only observer is skipped while the dialog is open.
 */
export function installWaitObservers(ctx, agg, publish, log = () => {}, resolveSessionId = waitingSessionId) {
  const report = (message) => { try { log(message); } catch { /* diagnostics must not break DSH */ } };
  const observers = [
    ['approval/request', 'approval', 'approval'],
    ['user-questions/request', 'question', 'question'],
  ];
  for (const [event, kind, label] of observers) {
    ctx.on(event, async function (payload, next) {
      const id = resolveSessionId(payload?.agent ?? this);
      if (id !== undefined) {
        try { agg.waitStart(id, kind); publish(); } catch (error) { report(`${label} enter failed: ${error?.message ?? error}`); }
      }
      try {
        return await next();
      } finally {
        if (id !== undefined) {
          try { agg.waitEnd(id, kind); publish(); } catch (error) { report(`${label} leave failed: ${error?.message ?? error}`); }
        }
      }
    }, { global: true, prepend: true });
  }
}

export function apply(ctx, rawConfig) {
  const rawLive = rawConfig !== null && typeof rawConfig === 'object' ? rawConfig : {};
  let live = normalizeConfig(rawLive);
  if (process.platform !== 'win32') {
    ctx.logger?.warn?.('[dsh-desktop-ball] 仅支持 Windows 桌面，已跳过悬浮窗。');
    return;
  }
  if (!existsSync(OVERLAY)) {
    ctx.logger?.warn?.(`[dsh-desktop-ball] 缺少悬浮窗脚本：${OVERLAY}`);
    return;
  }

  const agg = createAggregator();
  const logger = ctx.logger;
  const sessionRoots = createSessionRootMap(ctx);

  // ------------------------------------------------------------ overlay child process
  let child = null;
  let stopping = false;
  let suppressed = false;
  let latestLine = null;
  let lastKey = '';
  let restartTimer = null;
  const restarts = [];

  function safeLog(level, message) {
    try { logger?.[level]?.(message); } catch { /* ignore */ }
  }

  function sendLine(proc, line) {
    if (!proc || !proc.stdin || proc.stdin.destroyed || !proc.stdin.writable) return;
    try { proc.stdin.write(line); } catch { /* the exit handler will supervise a restart */ }
  }

  function configLine() {
    const dshPid = typeof process.ppid === 'number' && process.ppid > 0 ? process.ppid : 0;
    return JSON.stringify({ type: 'config', ...live, dshPid }) + '\n';
  }

  // ------------------------------------------------------------ session activation bridge
  // The overlay only ever sees live top-level rows. A row click sends one
  // validated activation request through the existing authenticated DSH web
  // server to our Client half, which calls uiWorkspace.openSession(id).
  // Request ids and session ids are never written to logs.
  const pendingActivations = new Map();
  let activationCounter = 0;
  let bridge = null;

  function writeOverlay(value) {
    sendLine(child, JSON.stringify(value) + '\n');
  }

  // ------------------------------------------------------------ session status sync
  // DSH keeps subagent and side sessions in its status table, but the sidebar
  // never shows them as rows. They must not become standalone ball reminders:
  // a subagent has no row to jump to and would otherwise appear unnamed.
  function isAuxiliarySession(sessionId) {
    try {
      const agent = typeof ctx.agents?.get === 'function' ? ctx.agents.get(sessionId) : undefined;
      const origin = agent?.session?.header?.origin;
      if (origin === 'subagent' || origin === 'side') return true;
    } catch { /* fall through to the session root cache */ }
    const root = sessionRoots.rootForSession(sessionId);
    return root !== undefined && root !== sessionId;
  }
  const readState = createReadStateSync({ agg, publish, log: hostLog, isHiddenSession: isAuxiliarySession });

  function failOverlayActivation(requestId) {
    writeOverlay({ type: 'activation-result', requestId, ok: false, reason: 'open-failed' });
  }

  function handleOverlayActivation(msg) {
    const requestId = typeof msg.requestId === 'string' && msg.requestId.length > 0 && msg.requestId.length <= 80
      ? msg.requestId : `a${++activationCounter}`;
    const id = typeof msg.id === 'string' ? msg.id : '';
    let known = false;
    try { known = agg.view().sessions.some(row => row.id === id); } catch { known = false; }
    if (!known || !bridge) {
      hostLog(`activation rejected known=${known} bridge=${Boolean(bridge)}`);
      failOverlayActivation(requestId);
      return;
    }
    for (const [, pending] of pendingActivations) {
      if (pending.id === id) {
        // One in-flight request per session prevents double-open races.
        writeOverlay({ type: 'activating', requestId, busy: true });
        return;
      }
    }
    const timer = setTimeout(() => {
      const pending = pendingActivations.get(requestId);
      if (!pending) return;
      pendingActivations.delete(requestId);
      hostLog('activation timed out waiting for client');
      failOverlayActivation(requestId);
    }, 3500);
    if (typeof timer.unref === 'function') timer.unref();
    pendingActivations.set(requestId, { id, timer });
    const queued = bridge.enqueueCommand({ type: 'activate', requestId, sessionId: id });
    if (!queued) {
      clearTimeout(timer);
      pendingActivations.delete(requestId);
      failOverlayActivation(requestId);
    }
  }

  function handleActivationAck(value) {
    if (!value || typeof value.requestId !== 'string') return;
    const pending = pendingActivations.get(value.requestId);
    if (!pending) return;
    pendingActivations.delete(value.requestId);
    clearTimeout(pending.timer);
    if (value.ok) {
      // Opening the conversation acknowledges the completion reminder and
      // drops that session's sticky error display (the user has seen it by
      // opening it). A still-pending wait keeps its reminder until answered.
      try { agg.acknowledge(pending.id); } catch { /* ignore */ }
      readState.dismiss([pending.id]);
      publish();
      hostLog('activation acknowledged by client');
      writeOverlay({ type: 'activation-result', requestId: value.requestId, ok: true });
      // DSH itself acknowledges on open in a focused main view; asking
      // explicitly keeps the sidebar dot in step even when it cannot.
      bridge?.enqueueCommand({ type: 'mark-read', sessionIds: [pending.id] });
    } else {
      hostLog('client reported activation failure');
      writeOverlay({ type: 'activation-result', requestId: value.requestId, ok: false, reason: 'open-failed' });
    }
  }

  function handleClearNotifications() {
    try {
      const reminderIds = agg.view().sessions
        .filter(row => row.reminder === 'completed' || row.reminder === 'error')
        .map(row => row.id);
      // Clearing dismisses every completion the sidebar still shows as
      // unread too, including a debounced one not yet surfaced and an unread
      // hidden behind a higher-priority waiting reminder.
      const markIds = readState.readMarkIds(reminderIds);
      const cleared = agg.clearReminders();
      publish();
      hostLog(`notifications cleared count=${cleared}`);
      if (markIds.length > 0) {
        // The ball dismissed these reminders; clear the sidebar dots too.
        readState.dismiss(markIds);
        bridge?.enqueueCommand({ type: 'mark-read', sessionIds: markIds });
      }
    } catch (error) {
      hostLog(`clear notifications failed: ${error?.message ?? error}`);
    }
  }

  function startOverlay() {
    if (stopping || suppressed) return;
    const now = Date.now();
    while (restarts.length > 0 && now - restarts[0] > RESTART_WINDOW_MS) restarts.shift();
    if (restarts.length >= MAX_RESTARTS) {
      hostLog(`restart limit reached (${MAX_RESTARTS}/${RESTART_WINDOW_MS}ms); giving up`);
      safeLog('warn', '[dsh-desktop-ball] 悬浮窗多次异常退出，已停止重试，请查看 ~/.dsh/desktop-ball/overlay.log');
      return;
    }
    restarts.push(now);

    const exe = existsSync(WINDOWS_POWERSHELL) ? WINDOWS_POWERSHELL : 'powershell.exe';
    let proc;
    try {
      proc = spawn(exe, ['-NoProfile', '-NonInteractive', '-STA', '-ExecutionPolicy', 'Bypass', '-File', OVERLAY], {
        cwd: PKG_DIR,
        stdio: ['pipe', 'pipe', 'pipe'],
        windowsHide: true,
      });
    } catch (error) {
      hostLog(`spawn failed: ${error?.message ?? error}`);
      safeLog('warn', '[dsh-desktop-ball] 无法启动悬浮窗进程（PowerShell 不可用？）');
      return;
    }
    child = proc;
    hostLog(`overlay spawned pid=${proc.pid}`);
    proc.stdin?.on('error', () => { /* EPIPE after exit is handled by the exit listener */ });

    let outBuf = '';
    proc.stdout?.setEncoding('utf8');
    proc.stdout?.on('data', (chunk) => {
      outBuf += chunk;
      let index;
      while ((index = outBuf.indexOf('\n')) >= 0) {
        const line = outBuf.slice(0, index).trim();
        outBuf = outBuf.slice(index + 1);
        if (!line) continue;
        let msg;
        try { msg = JSON.parse(line); } catch { hostLog('overlay stdout: non-json line ignored'); continue; }
        if (msg?.type === 'ready') {
          hostLog('overlay ready');
          sendLine(proc, configLine());
          if (latestLine !== null) sendLine(proc, latestLine);
        } else if (msg?.type === 'hidden') {
          suppressed = true;
          hostLog('overlay hidden for this run');
        } else if (msg?.type === 'duplicate') {
          hostLog('overlay reported duplicate instance');
        } else if (msg?.type === 'activate-session') {
          handleOverlayActivation(msg);
        } else if (msg?.type === 'clear-notifications') {
          handleClearNotifications();
        } else {
          hostLog(`overlay stdout: unexpected type ${String(msg?.type ?? 'unknown').slice(0, 40)}`);
        }
      }
    });

    let errBuf = '';
    proc.stderr?.setEncoding('utf8');
    proc.stderr?.on('data', (chunk) => {
      errBuf += chunk;
      if (errBuf.length > 4000) {
        hostLog('overlay stderr: ' + errBuf.replace(/\s+/g, ' ').slice(0, 600));
        errBuf = '';
      }
    });

    proc.on('error', (error) => {
      hostLog(`overlay process error: ${error?.message ?? error}`);
    });

  // `close` also fires when spawn itself fails (after `error`), whereas `exit`
  // is not guaranteed for a process that never started. Supervise both cases.
  proc.on('close', (code, signal) => {
      if (errBuf.trim().length > 0) {
        hostLog('overlay stderr at exit: ' + errBuf.replace(/\s+/g, ' ').slice(0, 600));
        errBuf = '';
      }
      if (child === proc) child = null;
    hostLog(`overlay closed code=${code} signal=${signal} stopping=${stopping} suppressed=${suppressed}`);
      if (stopping || suppressed) return;
      if (restartTimer) clearTimeout(restartTimer);
      restartTimer = setTimeout(() => {
        restartTimer = null;
        startOverlay();
      }, code === 3 ? DUPLICATE_DELAY_MS : RESTART_DELAY_MS);
      if (typeof restartTimer.unref === 'function') restartTimer.unref();
    });

    // Config and the current snapshot can arrive before the overlay's reader
    // starts; the OS pipe buffers them, and 'ready' sends them again.
    sendLine(proc, configLine());
    if (latestLine !== null) sendLine(proc, latestLine);
  }

  // ------------------------------------------------------------ snapshot publishing
  function publish() {
    try {
      const snap = agg.snapshot();
      const panel = buildPanel(agg.view().sessions, live);
      const key = JSON.stringify({
        state: snap.state, tone: snap.tone, detail: snap.detail,
        running: snap.running, waiting: snap.waiting, error: snap.error, idle: snap.idle, total: snap.total,
        activity: snap.activity ? [snap.activity.kind, snap.activity.at] : null,
        rows: panel.rows, reminderCount: panel.reminderCount, runningCount: panel.runningCount,
        badgeText: formatBadgeCount(panel.reminderCount),
      });
      if (key === lastKey) return;
      lastKey = key;
      // Rich rows (ids + display titles) travel only over the private local
      // stdin pipe to our overlay process; they never enter logs or disk.
      latestLine = JSON.stringify({
        ...snap,
        runningCount: panel.runningCount,
        reminderCount: panel.reminderCount,
        badgeText: formatBadgeCount(panel.reminderCount),
        rows: panel.rows,
      }) + '\n';
      sendLine(child, latestLine);
    } catch (error) {
      hostLog(`publish failed: ${error?.message ?? error}`);
    }
  }

  // ------------------------------------------------------------ initial state
  function refreshMeta(agent, explicitSession) {
    try {
      if (!agent || typeof agent.id !== 'string') return false;
      const session = explicitSession || agent.session;
      let title = '';
      try {
        const titleService = typeof ctx.get === 'function' ? ctx.get('sessionTitle') : undefined;
        title = titleService?.get?.(session)?.title ?? '';
      } catch { title = ''; }
      const createdAt = Number(session?.header?.createdAt);
      return agg.setMeta(agent.id, { title, createdAt: Number.isFinite(createdAt) ? createdAt : undefined });
    } catch {
      return false;
    }
  }

  function refreshSessionMeta(session) {
    try {
      if (!session || typeof session.id !== 'string') return false;
      if (session.header?.origin === 'subagent') return false;
      const agent = typeof ctx.agents.get === 'function' ? ctx.agents.get(session.id) : undefined;
      return refreshMeta(agent || { id: session.id }, session);
    } catch { return false; }
  }

  try {
    for (const agent of ctx.agents.list()) sessionRoots.rememberAgentRoot(agent);
    for (const agent of ctx.agents.list()) {
      if (!isTopAgent(agent)) continue;
      agg.ensure(agent.id);
      refreshMeta(agent);
      if (agent.status === 'running') agg.setStatus(agent.id, 'running');
    }
  } catch (error) {
    hostLog(`init from agents.list failed: ${error?.message ?? error}`);
  }

  // ------------------------------------------------------------ event subscriptions
  // All listeners are pass-through or observers: they never prevent or alter DSH work.
  const safe = (fn) => (...args) => { try { fn(...args); } catch (error) { hostLog(`listener failed: ${error?.message ?? error}`); } };

  ctx.on('agent/created', safe(({ agent }) => {
    sessionRoots.rememberAgentRoot(agent);
    if (!isTopAgent(agent)) return;
    agg.ensure(agent.id);
    refreshMeta(agent);
    if (agent.status === 'running') agg.setStatus(agent.id, 'running');
    publish();
  }), { global: true });

  ctx.on('agent/status', safe(({ agent, status }) => {
    if (!isTopAgent(agent)) return;
    agg.setStatus(agent.id, status === 'running' ? 'running' : 'idle');
    publish();
  }), { global: true });

  ctx.on('agent/error', safe(({ agent }) => {
    if (!isTopAgent(agent)) return;
    // With the read-state link live, an unread failed completion arrives
    // through the shared status table; showing it here too would flash the
    // ball for an error DSH already acknowledges in the foreground view.
    if (readState.known) return;
    agg.setError(agent.id);
    publish();
  }), { global: true });

  ctx.on('agent/disposed', safe(({ agent }) => {
    if (!isTopAgent(agent)) return;
    if (agg.inspect(agent.id)?.subagents.size > 0) {
      agg.markDisposed(agent.id);
    } else {
      if (typeof agent.id === 'string') sessionRoots.forget(agent.id);
      agg.remove(agent.id);
    }
    publish();
  }), { global: true });

  ctx.on('tools/execute', async (exec, next) => {
    let id;
    try {
      const agent = exec?.agent;
      if (isTopAgent(agent)) {
        id = agent.id;
        agg.toolStart(id, exec?.name);
        publish();
      }
    } catch (error) {
      hostLog(`tools/execute enter failed: ${error?.message ?? error}`);
    }
    try {
      return await next();
    } finally {
      if (id !== undefined) {
        try { agg.toolEnd(id); publish(); } catch (error) { hostLog(`tools/execute leave failed: ${error?.message ?? error}`); }
      }
    }
  }, { global: true });

  installWaitObservers(ctx, agg, publish, hostLog, sessionRoots.waitSessionFor);

  ctx.on('subagent/start', safe((info) => {
    if (!info || typeof info.parentSessionId !== 'string') return;
    const root = sessionRoots.rootForSession(info.parentSessionId) || info.parentSessionId;
    if (typeof info.id === 'string' && info.id.length > 0) sessionRoots.link(info.id, root);
    agg.subagentStart(root, typeof info.runId === 'string' ? info.runId : undefined);
    publish();
  }), { global: true });

  ctx.on('subagent/end', safe((info) => {
    if (!info || typeof info.parentSessionId !== 'string') return;
    const root = sessionRoots.rootForSession(info.parentSessionId) || info.parentSessionId;
    agg.subagentEnd(root, typeof info.runId === 'string' ? info.runId : undefined);
    publish();
  }), { global: true });

  ctx.on('session/event', safe((session, event) => {
    if (!event) return;
    // Subagent transcripts never drive user reminders or titles; their runs
    // surface on the owning top-level session through subagent/start|end.
    if (session?.header?.origin === 'subagent') return;
    const id = session?.id ?? session?.header?.id;
    if (typeof id !== 'string' || id.length === 0) return;
    if (event.type === 'turn/end') {
      const reason = event.data?.reason;
      if (readState.known) {
        // Transient hygiene only: neutral reason clears in-flight markers and
        // stale completion without creating a reminder. The read state drives
        // the reminder, so a completion or error the foreground view already
        // acknowledges never flashes the ball.
        agg.endTurn(id, { kind: 'status-driven' });
        refreshSessionMeta(session);
        publish();
      } else if (reason !== null && typeof reason === 'object' && reason.kind === 'completed') {
        agg.endTurn(id);
        refreshSessionMeta(session);
        readState.scheduleCompletion(id, false);
        publish();
      } else {
        agg.endTurn(id, reason);
        refreshSessionMeta(session);
        publish();
      }
      refreshSessionMeta(session);
      publish();
    } else if (event.type === 'session/title') {
      refreshSessionMeta(session);
      publish();
    } else if (event.type === 'user/message' || event.type === 'assistant/message' || event.type === 'turn/start') {
      if (refreshSessionMeta(session)) publish();
    }
  }), { global: true });

  // Volatile config edits from the Plugins-page form update the running overlay
  // in place: no remount and no lost status snapshot.
  ctx.on('loader/volatile-update', () => {
    try {
      const next = normalizeConfig(rawLive);
      if (JSON.stringify(next) === JSON.stringify(live)) return;
      live = next;
      hostLog(`config live update size=${live.size} opacity=${live.opacity} showCount=${live.showCount} showBubble=${live.showBubble} edgeSnap=${live.edgeSnap} reminderEnabled=${live.reminderEnabled} notifyWaiting=${live.notifyWaiting} notifyError=${live.notifyError} notifyCompleted=${live.notifyCompleted} reminderDuration=${live.reminderDuration} waitForInteraction=${live.waitForInteraction} soundEnabled=${live.soundEnabled} soundWaiting=${live.soundWaiting} soundError=${live.soundError} soundCompleted=${live.soundCompleted}`);
      sendLine(child, configLine());
      publish();
    } catch (error) {
      hostLog(`config live update failed: ${error?.message ?? error}`);
    }
  });

  // ------------------------------------------------------------ lifecycle
  ctx.effect(() => {
    hostLog('plugin mounted');
    try {
      bridge = installBridge({
        webServer: ctx.webServer,
        onAck: handleActivationAck,
        onSessionStatus: readState.handleSessionStatus,
        onError: () => { hostLog('bridge request error'); },
      });
      hostLog('session bridge registered');
    } catch (error) {
      bridge = null;
      hostLog(`session bridge unavailable: ${error?.message ?? error}`);
    }
    publish();
    startOverlay();
    return () => new Promise((resolve) => {
      hostLog('plugin disposing');
      stopping = true;
      for (const [, pending] of pendingActivations) clearTimeout(pending.timer);
      pendingActivations.clear();
      readState.dispose();
      try { bridge?.dispose(); } catch { /* ignore */ }
      bridge = null;
      if (restartTimer) { clearTimeout(restartTimer); restartTimer = null; }
      const proc = child;
      if (!proc || proc.exitCode !== null) {
        child = null;
        resolve();
        return;
      }
      let done = false;
      const finish = () => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        resolve();
      };
      const timer = setTimeout(() => {
        try { proc.kill(); } catch { /* ignore */ }
        finish();
      }, 1500);
      proc.once('exit', finish);
      try { proc.stdin.end(); } catch { finish(); }
    });
  });
}
