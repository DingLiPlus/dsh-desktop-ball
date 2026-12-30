// Same-origin bridge between the Host half and the DSH Web/Desktop renderer.
// It rides the already-running DSH web server: no new listener or port.
// Both routes require a live authenticated DSH Peer (webServer auth default).
// Payloads stay in memory; nothing here writes logs, storage or files.
import { readFileSync } from 'node:fs';

export const COMMAND_PATH = '/__dsh/desktop-ball/commands';
export const ACK_PATH = '/__dsh/desktop-ball/ack';
export const SESSION_STATUS_PATH = '/__dsh/desktop-ball/session-status';
export const SOUND_PATH_PREFIX = '/__dsh/desktop-ball/sounds/';
export const SOUND_IDS = Object.freeze(['soft', 'crisp', 'ding', 'alert']);
const ACK_BODY_BYTES = 4096;
const SESSION_STATUS_BODY_BYTES = 16384;
const MAX_UNREAD_ITEMS = 64;
const POLL_HOLD_MS = 15_000;
const SOUND_DIR = new URL('../assets/sounds/', import.meta.url);

const NO_STORE = Object.freeze({
  'Cache-Control': 'no-store, max-age=0',
  'X-Content-Type-Options': 'nosniff',
});

function sendJson(res, status, value) {
  if (res.destroyed || res.writableEnded) return;
  const body = JSON.stringify(value);
  res.writeHead(status, {
    ...NO_STORE,
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

function sendEmpty(res, status) {
  if (res.destroyed || res.writableEnded) return;
  res.writeHead(status, NO_STORE);
  res.end();
}

async function readBody(req, maxBytes) {
  const chunks = [];
  let total = 0;
  let tooLarge = false;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > maxBytes) {
      tooLarge = true;
      chunks.length = 0;
      continue;
    }
    if (!tooLarge) chunks.push(chunk);
  }
  return tooLarge ? { tooLarge: true } : { text: Buffer.concat(chunks).toString('utf8') };
}

/**
 * @param {{ webServer: any, onAck: (value: any) => void, onSessionStatus?: (value: { items: { sessionId: string, failed: boolean }[] }) => void, onError?: (message: string) => void }} options
 */
export function installBridge({ webServer, onAck, onSessionStatus = () => {}, onError = () => {} }) {
  /** @type {Set<{ respond: (command: any) => void, cancel: () => void }>} */
  const waiters = new Set();
  /** @type {any[]} */
  const queue = [];
  let disposed = false;

  function pump() {
    if (disposed) return;
    for (const waiter of Array.from(waiters)) {
      if (queue.length === 0) break;
      const command = queue.shift();
      waiters.delete(waiter);
      waiter.respond(command);
    }
  }

  function enqueueCommand(command) {
    if (disposed || command === null || typeof command !== 'object' || Array.isArray(command)) return false;
    queue.push(command);
    pump();
    return true;
  }

  function getHandler(req, res) {
    if (disposed) { sendEmpty(res, 204); return; }
    if (req.method !== 'GET') {
      res.setHeader('Allow', 'GET');
      sendJson(res, 405, { error: 'method-not-allowed' });
      return;
    }
    if (queue.length > 0) {
      sendJson(res, 200, queue.shift());
      return;
    }
    let finished = false;
    let timer = null;
    const waiter = {
      respond(command) {
        if (finished) return;
        finished = true;
        if (timer) clearTimeout(timer);
        sendJson(res, 200, command);
      },
      cancel() {
        if (finished) return;
        finished = true;
        if (timer) clearTimeout(timer);
        sendEmpty(res, 204);
      },
    };
    waiters.add(waiter);
    timer = setTimeout(() => {
      if (finished) return;
      finished = true;
      waiters.delete(waiter);
      sendEmpty(res, 204);
    }, POLL_HOLD_MS);
    if (typeof timer.unref === 'function') timer.unref();
    res.on('close', () => {
      // The response closing before respond() means the browser went away.
      if (!finished) {
        finished = true;
        if (timer) clearTimeout(timer);
        waiters.delete(waiter);
      }
    });
  }

  async function ackHandler(req, res) {
    if (req.method !== 'POST') {
      res.setHeader('Allow', 'POST');
      sendJson(res, 405, { error: 'method-not-allowed' });
      return;
    }
    try {
      const body = await readBody(req, ACK_BODY_BYTES);
      if (body.tooLarge) { sendJson(res, 413, { error: 'payload-too-large' }); return; }
      if (typeof body.text !== 'string' || body.text.length === 0) {
        sendJson(res, 400, { error: 'empty-body' });
        return;
      }
      const value = JSON.parse(body.text);
      if (value === null || typeof value !== 'object' || Array.isArray(value)) {
        sendJson(res, 400, { error: 'invalid-body' });
        return;
      }
      onAck({ requestId: String(value.requestId ?? ''), ok: value.ok === true, reason: typeof value.reason === 'string' ? value.reason.slice(0, 40) : '' });
      sendEmpty(res, 204);
    } catch (error) {
      try { onError(error instanceof Error ? error.message : String(error)); } catch { /* stay quiet */ }
      if (!res.headersSent) sendJson(res, 400, { error: 'bad-request' });
    }
  }

  async function sessionStatusHandler(req, res) {
    if (req.method !== 'POST') {
      res.setHeader('Allow', 'POST');
      sendJson(res, 405, { error: 'method-not-allowed' });
      return;
    }
    try {
      const body = await readBody(req, SESSION_STATUS_BODY_BYTES);
      if (body.tooLarge) { sendJson(res, 413, { error: 'payload-too-large' }); return; }
      if (typeof body.text !== 'string' || body.text.length === 0) {
        sendJson(res, 400, { error: 'empty-body' });
        return;
      }
      const value = JSON.parse(body.text);
      if (value === null || typeof value !== 'object' || Array.isArray(value)) {
        sendJson(res, 400, { error: 'invalid-body' });
        return;
      }
      const items = value.items;
      if (!Array.isArray(items) || items.length > MAX_UNREAD_ITEMS) {
        sendJson(res, 400, { error: 'invalid-items' });
        return;
      }
      const unread = [];
      for (const item of items) {
        if (item === null || typeof item !== 'object' || Array.isArray(item)) { sendJson(res, 400, { error: 'invalid-item' }); return; }
        const { sessionId, failed } = item;
        if (typeof sessionId !== 'string' || sessionId.length === 0 || sessionId.length > 256) { sendJson(res, 400, { error: 'invalid-session' }); return; }
        if (typeof failed !== 'boolean') { sendJson(res, 400, { error: 'invalid-failed' }); return; }
        unread.push({ sessionId, failed });
      }
      const running = [];
      if (value.running !== undefined) {
        if (!Array.isArray(value.running) || value.running.length > MAX_UNREAD_ITEMS) {
          sendJson(res, 400, { error: 'invalid-running' });
          return;
        }
        for (const sessionId of value.running) {
          if (typeof sessionId !== 'string' || sessionId.length === 0 || sessionId.length > 256) {
            sendJson(res, 400, { error: 'invalid-running-session' });
            return;
          }
          running.push(sessionId);
        }
      }
      onSessionStatus({ items: unread, running });
      sendEmpty(res, 204);
    } catch (error) {
      try { onError(error instanceof Error ? error.message : String(error)); } catch { /* stay quiet */ }
      if (!res.headersSent) sendJson(res, 400, { error: 'bad-request' });
    }
  }

  const disposeCommand = webServer.register({
    kind: 'exact',
    path: COMMAND_PATH,
    auth: 'required',
    handler: getHandler,
  });
  const disposeAck = webServer.register({
    kind: 'exact',
    path: ACK_PATH,
    auth: 'required',
    handler: ackHandler,
  });
  const disposeSessionStatus = webServer.register({
    kind: 'exact',
    path: SESSION_STATUS_PATH,
    auth: 'required',
    handler: sessionStatusHandler,
  });
  const soundCache = new Map();
  const disposeSounds = SOUND_IDS.map((id) => {
    const soundHandler = (req, res) => {
      if (disposed) { sendEmpty(res, 404); return; }
      if (req.method !== 'GET') {
        res.setHeader('Allow', 'GET');
        sendJson(res, 405, { error: 'method-not-allowed' });
        return;
      }
      try {
        let body = soundCache.get(id);
        if (!body) {
          body = readFileSync(new URL(`${id}.wav`, SOUND_DIR));
          soundCache.set(id, body);
        }
        if (res.destroyed || res.writableEnded) return;
        res.writeHead(200, {
          ...NO_STORE,
          'Content-Type': 'audio/wav',
          'Content-Length': body.length,
        });
        res.end(body);
      } catch (error) {
        try { onError(error instanceof Error ? error.message : String(error)); } catch { /* stay quiet */ }
        sendJson(res, 404, { error: 'sound-not-found' });
      }
    };
    return webServer.register({
      kind: 'exact',
      path: SOUND_PATH_PREFIX + id + '.wav',
      auth: 'required',
      handler: soundHandler,
    });
  });

  function dispose() {
    if (disposed) return;
    disposed = true;
    queue.length = 0;
    for (const waiter of Array.from(waiters)) waiter.cancel();
    waiters.clear();
    try { disposeCommand(); } catch { /* already disposed */ }
    try { disposeAck(); } catch { /* already disposed */ }
    try { disposeSessionStatus(); } catch { /* already disposed */ }
    for (const dispose of disposeSounds) {
      try { dispose(); } catch { /* already disposed */ }
    }
    soundCache.clear();
  }

  return { enqueueCommand, dispose };
}
