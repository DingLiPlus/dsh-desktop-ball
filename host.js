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
import { createAggregator } from './status.js';

export const name = 'dsh-desktop-ball';
export const inject = ['agents'];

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

function normalizeConfig(raw) {
  const cfg = raw !== null && typeof raw === 'object' ? raw : {};
  const showBubble = readConfigValue(cfg.showBubble);
  return {
    size: clamp(readConfigValue(cfg.size), 48, 96, 50),
    opacity: clamp(readConfigValue(cfg.opacity), 0.3, 1, 0.6),
    showBubble: showBubble === undefined ? true : Boolean(showBubble),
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
  description: 'DSH 桌面悬浮球：调整悬浮球直径、不透明度与悬停气泡。',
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
  showBubble: descriptor({
    type: 'boolean',
    meta: {
      volatile: true, default: true,
      description: '鼠标悬停在球上时是否显示状态气泡，默认开启。',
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
          showBubble: makeVolatile(plain.showBubble),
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
    return JSON.stringify({ type: 'config', ...live }) + '\n';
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
        try { msg = JSON.parse(line); } catch { hostLog('overlay stdout (non-json): ' + line.slice(0, 200)); continue; }
        if (msg?.type === 'ready') {
          hostLog('overlay ready');
          sendLine(proc, configLine());
          if (latestLine !== null) sendLine(proc, latestLine);
        } else if (msg?.type === 'hidden') {
          suppressed = true;
          hostLog('overlay hidden for this run');
        } else if (msg?.type === 'duplicate') {
          hostLog('overlay reported duplicate instance');
        } else {
          hostLog('overlay stdout: ' + line.slice(0, 200));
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

    proc.on('exit', (code, signal) => {
      if (errBuf.trim().length > 0) {
        hostLog('overlay stderr at exit: ' + errBuf.replace(/\s+/g, ' ').slice(0, 600));
        errBuf = '';
      }
      if (child === proc) child = null;
      hostLog(`overlay exited code=${code} signal=${signal} stopping=${stopping} suppressed=${suppressed}`);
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
      const key = JSON.stringify({
        state: snap.state, tone: snap.tone, detail: snap.detail,
        running: snap.running, waiting: snap.waiting, error: snap.error, idle: snap.idle, total: snap.total,
        activity: snap.activity ? [snap.activity.kind, snap.activity.at] : null,
      });
      if (key === lastKey) return;
      lastKey = key;
      latestLine = JSON.stringify(snap) + '\n';
      sendLine(child, latestLine);
    } catch (error) {
      hostLog(`publish failed: ${error?.message ?? error}`);
    }
  }

  // ------------------------------------------------------------ initial state
  try {
    for (const agent of ctx.agents.list()) {
      if (!isTopAgent(agent)) continue;
      agg.ensure(agent.id);
      if (agent.status === 'running') agg.setStatus(agent.id, 'running');
    }
  } catch (error) {
    hostLog(`init from agents.list failed: ${error?.message ?? error}`);
  }

  // ------------------------------------------------------------ event subscriptions
  // All listeners are pass-through or observers: they never prevent or alter DSH work.
  const safe = (fn) => (...args) => { try { fn(...args); } catch (error) { hostLog(`listener failed: ${error?.message ?? error}`); } };

  ctx.on('agent/created', safe(({ agent }) => {
    if (!isTopAgent(agent)) return;
    agg.ensure(agent.id);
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
    agg.setError(agent.id);
    publish();
  }), { global: true });

  ctx.on('agent/disposed', safe(({ agent }) => {
    if (!isTopAgent(agent)) return;
    agg.remove(agent.id);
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

  ctx.on('approval/request', async (req, next) => {
    const id = waitingSessionId(req?.agent);
    if (id !== undefined) {
      try { agg.waitStart(id); publish(); } catch (error) { hostLog(`approval enter failed: ${error?.message ?? error}`); }
    }
    try {
      return await next();
    } finally {
      if (id !== undefined) {
        try { agg.waitEnd(id); publish(); } catch (error) { hostLog(`approval leave failed: ${error?.message ?? error}`); }
      }
    }
  }, { global: true });

  ctx.on('user-questions/request', async (request, next) => {
    const id = waitingSessionId(request?.agent);
    if (id !== undefined) {
      try { agg.waitStart(id); publish(); } catch (error) { hostLog(`question enter failed: ${error?.message ?? error}`); }
    }
    try {
      return await next();
    } finally {
      if (id !== undefined) {
        try { agg.waitEnd(id); publish(); } catch (error) { hostLog(`question leave failed: ${error?.message ?? error}`); }
      }
    }
  }, { global: true });

  ctx.on('subagent/start', safe((info) => {
    if (!info || typeof info.parentSessionId !== 'string') return;
    agg.subagentStart(info.parentSessionId, typeof info.runId === 'string' ? info.runId : undefined);
    publish();
  }), { global: true });

  ctx.on('subagent/end', safe((info) => {
    if (!info || typeof info.parentSessionId !== 'string') return;
    agg.subagentEnd(info.parentSessionId, typeof info.runId === 'string' ? info.runId : undefined);
    publish();
  }), { global: true });

  ctx.on('session/event', safe((session, event) => {
    if (!event || event.type !== 'turn/end') return;
    const id = session?.id ?? session?.header?.id;
    if (typeof id !== 'string' || id.length === 0) return;
    agg.endTurn(id);
    publish();
  }), { global: true });

  // Volatile config edits from the Plugins-page form update the running overlay
  // in place: no remount and no lost status snapshot.
  ctx.on('loader/volatile-update', () => {
    try {
      const next = normalizeConfig(rawLive);
      if (next.size === live.size && next.opacity === live.opacity && next.showBubble === live.showBubble) return;
      live = next;
      hostLog(`config live update size=${live.size} opacity=${live.opacity} showBubble=${live.showBubble}`);
      sendLine(child, configLine());
    } catch (error) {
      hostLog(`config live update failed: ${error?.message ?? error}`);
    }
  });

  // ------------------------------------------------------------ lifecycle
  ctx.effect(() => {
    hostLog('plugin mounted');
    publish();
    startOverlay();
    return () => new Promise((resolve) => {
      hostLog('plugin disposing');
      stopping = true;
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
