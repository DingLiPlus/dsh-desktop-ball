// Manual driver for the WPF overlay: spawns src/overlay.ps1, then polls
// tools/.drive-command.txt for commands so the window can be driven from
// another terminal / agent step:
//   state <tone>         send a sample snapshot for idle|thinking|tool|subagent|waiting|error
//   raw <json>           send one raw protocol line
//   close                close overlay stdin (same as DSH exiting)
//   quit                 kill overlay and stop the driver
//   counts <tone> ...    same as state (kept for readability)
import { spawn } from 'node:child_process';
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { formatBadgeCount } from '../src/status.js';

const here = dirname(fileURLToPath(import.meta.url));
const pkg = dirname(here);
const cmdFile = join(here, '.drive-command.txt');

function sample(tone) {
  const now = Date.now();
  const base = { type: 'state', tone, ts: now };
  const row = (id, title, rowTone, label, reminder, extra = {}) => ({
    id, title, createdAt: now - 600000, state: reminder ? (reminder === 'error' ? 'error' : reminder === 'waiting' ? 'waiting' : 'idle') : 'running',
    tone: rowTone, label, reminder, waitKind: null, at: now - 8000, isRunning: !reminder, group: reminder ? 'reminder' : 'running', rank: 0, ...extra,
  });
  switch (tone) {
    case 'idle':
      return { ...base, state: 'idle', detail: '空闲', running: 0, waiting: 0, error: 0, idle: 2, total: 2, activity: null, runningCount: 0, reminderCount: 0, rows: [] };
    case 'thinking':
      return { ...base, state: 'running', detail: '思考中', running: 1, waiting: 0, error: 0, idle: 2, total: 3, activity: { kind: 'thinking', label: '思考中', at: now - 4000 }, runningCount: 1, reminderCount: 0,
        rows: [row('demo-run-1', '整理 0.2.0 版本发布说明与变更记录', 'thinking', '思考中', null, { at: now - 4000 })] };
    case 'tool':
      return { ...base, state: 'running', detail: '执行工具', running: 2, waiting: 0, error: 0, idle: 1, total: 3, activity: { kind: 'tool', label: '执行工具', at: now - 8000 }, runningCount: 2, reminderCount: 0,
        rows: [row('demo-run-2', '构建 Windows 桌面版安装包', 'tool', '执行工具', null, { at: now - 8000 }), row('demo-run-1', '整理 0.2.0 版本发布说明与变更记录', 'thinking', '思考中', null, { at: now - 4000 })] };
    case 'subagent':
      return { ...base, state: 'running', detail: '子代理工作中', running: 1, waiting: 0, error: 0, idle: 1, total: 2, activity: { kind: 'subagent', label: '子代理工作中', at: now - 12000 }, runningCount: 1, reminderCount: 0,
        rows: [row('demo-run-3', '探索会话切换接口与键盘导航', 'subagent', '子代理工作中', null, { at: now - 12000 })] };
    case 'waiting':
      return { ...base, state: 'waiting', detail: '等待你处理', running: 2, waiting: 1, error: 0, idle: 1, total: 4, activity: { kind: 'wait', label: '等待你处理', at: now - 3000 }, runningCount: 2, reminderCount: 1,
        rows: [row('demo-wait-1', '发布前确认：覆盖云端配置并同步更新到 npm', 'waiting', '等待确认', 'waiting', { waitKind: 'approval', at: now - 3000 }), row('demo-run-2', '整理 0.2.0 版本发布说明与变更记录', 'tool', '执行工具', null, { at: now - 8000 }), row('demo-run-1', '审查会话切换桥接实现', 'thinking', '思考中', null, { at: now - 4000 })] };
    case 'error':
      return { ...base, state: 'error', detail: '出错', running: 1, waiting: 0, error: 1, idle: 1, total: 3, activity: { kind: 'error', label: '出错', at: now - 65000 }, runningCount: 1, reminderCount: 2,
    rows: [row('demo-error-1', '构建 Windows 桌面版安装包', 'error', '出错', 'error', { at: now - 65000 }), row('demo-done-1', '完善液态玻璃通知浮窗的交互体验', 'completed', '已完成', 'completed', { at: now - 120000 }), row('demo-run-1', '整理 0.2.0 版本发布说明与变更记录', 'thinking', '思考中', null, { at: now - 4000 })] };
    default:
      return null;
  }
}

const ps = process.env.DSH_BALL_POWERSHELL || 'powershell.exe';
const child = spawn(ps, ['-NoProfile', '-NonInteractive', '-STA', '-ExecutionPolicy', 'Bypass', '-File', join(pkg, 'src', 'overlay.ps1')], {
  stdio: ['pipe', 'pipe', 'pipe'],
  windowsHide: true,
});

let ready = false;
let currentState = null;
let currentDshPid = 0;
function send(obj) {
  child.stdin.write(JSON.stringify(obj) + '\n');
}
function sendState(obj) {
  currentState = obj;
  send(obj && obj.type === 'state'
    ? { ...obj, badgeText: formatBadgeCount(obj.reminderCount) }
    : obj);
}
function sendConfig(showCount = true, edgeSnap = true, reminderEnabled = true, dshPid = 0) {
  send({ type: 'config', size: 50, opacity: 0.6, showCount, showBubble: true, edgeSnap, reminderEnabled, notifyWaiting: true, notifyError: true, notifyCompleted: true, reminderDuration: 10, dshPid });
}
let outBuf = '';
child.stdout.setEncoding('utf8');
child.stdout.on('data', (chunk) => {
  outBuf += chunk;
  let i;
  while ((i = outBuf.indexOf('\n')) >= 0) {
    const line = outBuf.slice(0, i).trim();
    outBuf = outBuf.slice(i + 1);
    if (!line) continue;
    console.log('[overlay]', line);
    if (line.includes('"ready"') && !ready) {
      ready = true;
      sendConfig();
      sendState(sample('idle'));
    }
    try {
      const msg = JSON.parse(line);
      if (msg.type === 'clear-notifications') {
        const rows = (currentState?.rows || []).filter(row => row && row.reminder === null && row.isRunning === true);
        console.log('[driver] clear-notifications acknowledged');
        setTimeout(() => sendState({ ...currentState, rows, runningCount: rows.length, reminderCount: 0 }), 60);
      } else if (msg.type === 'activate-session' && typeof msg.id === 'string') {
        // Mirror the fixed host: a successful open acknowledges the completion
        // reminder and drops that session's sticky error display, while a
        // still-pending wait keeps its reminder. Then publish a new snapshot.
        const rows = (currentState?.rows || []).map((row) => {
          if (!row || row.id !== msg.id) return row;
          if (row.reminder !== 'error' && row.reminder !== 'completed') return row;
          return { ...row, reminder: null, state: 'idle', tone: 'idle', label: '空闲', isRunning: false };
        });
        const reminderRows = rows.filter((row) => row && row.reminder);
        const errorCount = rows.filter((row) => row && row.reminder === 'error').length;
        const waitingCount = rows.filter((row) => row && row.reminder === 'waiting').length;
        const runningRows = rows.filter((row) => row && row.isRunning);
        let tone = 'idle';
        let detail = '空闲';
        if (errorCount > 0) { tone = 'error'; detail = '出错'; }
        else if (waitingCount > 0) { tone = 'waiting'; detail = '等待你处理'; }
        else if (runningRows.length > 0) {
          tone = runningRows[0].tone || 'thinking';
          detail = runningRows[0].label || '任务运行中';
        }
        console.log('[driver] activate-session acknowledged id=' + msg.id);
        setTimeout(() => {
          sendState({
            ...currentState, tone, state: tone === 'idle' ? 'idle' : tone, detail,
            running: runningRows.length, waiting: waitingCount, error: errorCount,
            idle: Math.max(0, (currentState?.total ?? rows.length) - runningRows.length - reminderRows.length),
            total: currentState?.total ?? rows.length,
            activity: errorCount > 0 ? { kind: 'error', label: '出错', at: Date.now() - 8000 }
              : waitingCount > 0 ? { kind: 'wait', label: '等待你处理', at: Date.now() - 8000 }
              : runningRows.length > 0 ? { kind: runningRows[0].tone === 'tool' ? 'tool' : runningRows[0].tone === 'subagent' ? 'subagent' : 'thinking', label: detail, at: Date.now() - 8000 }
              : null,
            rows, runningCount: runningRows.length, reminderCount: reminderRows.length,
          });
          send({ type: 'activation-result', requestId: msg.requestId, ok: true });
        }, 60);
      }
    } catch { /* not an overlay JSON message */ }
  }
});
child.stderr.setEncoding('utf8');
child.stderr.on('data', (c) => process.stderr.write('[overlay-err] ' + c));
child.on('exit', (code, signal) => {
  console.log('[driver] overlay exit', code, signal);
  if (!stopping) process.exit(0);
});

let stopping = false;
let busy = false;
const timer = setInterval(() => {
  if (busy || !existsSync(cmdFile)) return;
  let text = '';
  try { text = readFileSync(cmdFile, 'utf8'); } catch { return; }
  if (!text.trim()) return;
  busy = true;
  writeFileSync(cmdFile, '', 'utf8');
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    try {
      if (line.startsWith('state ') || line.startsWith('counts ')) {
        const tone = line.split(/\s+/)[1];
        const snap = sample(tone);
        if (snap) sendState(snap); else console.log('[driver] unknown tone', tone);
      } else if (line.startsWith('raw ')) {
        sendState(JSON.parse(line.slice(4)));
      } else if (line === 'config') {
        sendConfig();
      } else if (line === 'showcount off' || line === 'showcount on') {
        sendConfig(line.endsWith('on'));
      } else if (line === 'edgesnap off' || line === 'edgesnap on') {
        sendConfig(true, line.endsWith('on'));
      } else if (line === 'reminder off' || line === 'reminder on') {
        sendConfig(true, true, line.endsWith('on'));
      } else if (line.startsWith('dshpid ')) {
        const pid = Number.parseInt(line.slice(7).trim(), 10);
        if (Number.isInteger(pid) && pid > 0) {
          currentDshPid = pid;
          sendConfig(true, true, true, pid);
          console.log('[driver] dshpid set to', pid);
        } else {
          console.log('[driver] invalid dshpid', line);
        }
      } else if (line === 'close') {
        console.log('[driver] closing stdin');
        child.stdin.end();
      } else if (line === 'quit') {
        stopping = true;
        child.kill();
        clearInterval(timer);
        setTimeout(() => process.exit(0), 300);
      } else {
        console.log('[driver] unknown command', line);
      }
    } catch (err) {
      console.log('[driver] command failed', line, err.message);
    }
  }
  busy = false;
}, 100);

setTimeout(() => { if (!ready) sendConfig(); }, 2500);
console.log('[driver] started, pid', child.pid);
