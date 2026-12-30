import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { Readable } from 'node:stream';
import { ACK_PATH, COMMAND_PATH, SESSION_STATUS_PATH, SOUND_IDS, SOUND_PATH_PREFIX, installBridge } from '../src/bridge.js';

class MockResponse extends EventEmitter {
  constructor() {
    super();
    this.status = null;
    this.headers = {};
    this.body = '';
    this.headersSent = false;
    this.writableEnded = false;
    this.destroyed = false;
  }

  setHeader(name, value) {
    this.headers[name.toLowerCase()] = value;
  }

  writeHead(status, headers = {}) {
    this.status = status;
    for (const [name, value] of Object.entries(headers)) this.headers[name.toLowerCase()] = value;
    this.headersSent = true;
  }

  end(body = '') {
    if (Buffer.isBuffer(body)) {
      const head = Buffer.isBuffer(this.body) ? this.body : Buffer.from(this.body);
      this.body = Buffer.concat([head, body]);
    } else {
      this.body += body;
    }
    this.writableEnded = true;
    this.emit('finish');
  }

  json() {
    return JSON.parse(String(this.body));
  }
}

function setup() {
  const routes = new Map();
  const removed = [];
  const webServer = {
    register(route) {
      routes.set(route.path, route);
      return () => {
        removed.push(route.path);
        if (routes.get(route.path) === route) routes.delete(route.path);
      };
    },
  };
  const acknowledgements = [];
  const sessionStatusUpdates = [];
  const errors = [];
  const bridge = installBridge({
    webServer,
    onAck: (value) => acknowledgements.push(value),
    onSessionStatus: (value) => sessionStatusUpdates.push(value),
    onError: (message) => errors.push(message),
  });
  return { bridge, routes, removed, acknowledgements, sessionStatusUpdates, errors };
}

function get(route, method = 'GET') {
  const req = Readable.from([]);
  req.method = method;
  const res = new MockResponse();
  route.handler(req, res);
  return res;
}

function ack(route, payload, method = 'POST') {
  const body = typeof payload === 'string' ? payload : JSON.stringify(payload);
  const req = Readable.from([Buffer.from(body)]);
  req.method = method;
  const res = new MockResponse();
  return Promise.resolve(route.handler(req, res)).then(() => res);
}

test('bridge registers exact authenticated command, ack and sound routes and removes all', () => {
  const { bridge, routes, removed } = setup();
  const soundPaths = SOUND_IDS.map((id) => SOUND_PATH_PREFIX + id + '.wav');
  const allPaths = [COMMAND_PATH, ACK_PATH, SESSION_STATUS_PATH, ...soundPaths];
  assert.equal(routes.size, allPaths.length);
  for (const path of allPaths) {
    const route = routes.get(path);
    assert.equal(route.kind, 'exact');
    assert.equal(route.auth, 'required');
    assert.equal(route.path, path);
  }
  bridge.dispose();
  assert.deepEqual(removed.sort(), [...allPaths].sort());
  assert.equal(routes.size, 0);
  bridge.dispose();
  assert.equal(removed.length, allPaths.length);
});

test('sound preview routes serve bundled WAV bytes only to authenticated GET requests', () => {
  const { bridge, routes } = setup();
  for (const id of SOUND_IDS) {
    const path = SOUND_PATH_PREFIX + id + '.wav';
    const res = get(routes.get(path));
    assert.equal(res.status, 200);
    assert.equal(res.headers['content-type'], 'audio/wav');
    assert.equal(res.headers['x-content-type-options'], 'nosniff');
    assert.equal(Number(res.headers['content-length']), res.body.length);
    assert.equal(res.body.subarray(0, 4).toString('ascii'), 'RIFF');
    assert.equal(res.body.subarray(8, 12).toString('ascii'), 'WAVE');
  }
  const rejected = get(routes.get(SOUND_PATH_PREFIX + 'soft.wav'), 'POST');
  assert.equal(rejected.status, 405);
  assert.equal(rejected.headers.allow, 'GET');
  bridge.dispose();
  assert.equal(routes.size, 0);
});

test('a held poll wakes with the queued command and never leaks private fields in headers', async () => {
  const { bridge, routes } = setup();
  const res = get(routes.get(COMMAND_PATH));
  assert.equal(res.writableEnded, false);
  assert.equal(bridge.enqueueCommand({ type: 'activate', requestId: 'req-1', sessionId: 'session-1' }), true);
  assert.equal(res.status, 200);
  assert.deepEqual(res.json(), { type: 'activate', requestId: 'req-1', sessionId: 'session-1' });
  assert.match(res.headers['cache-control'], /no-store/);
  assert.equal(res.headers['x-content-type-options'], 'nosniff');
  bridge.dispose();
});

test('a command queued before polling is delivered immediately', () => {
  const { bridge, routes } = setup();
  bridge.enqueueCommand({ type: 'activate', requestId: 'req-a', sessionId: 's-a' });
  bridge.enqueueCommand({ type: 'activate', requestId: 'req-b', sessionId: 's-b' });
  const first = get(routes.get(COMMAND_PATH));
  const second = get(routes.get(COMMAND_PATH));
  assert.equal(first.json().requestId, 'req-a');
  assert.equal(second.json().requestId, 'req-b');
  bridge.dispose();
});

test('rejects unsupported methods and invalid commands without touching the queue', () => {
  const { bridge, routes } = setup();
  const commandRoute = routes.get(COMMAND_PATH);
  const wrongCommandMethod = get(commandRoute, 'POST');
  assert.equal(wrongCommandMethod.status, 405);
  assert.equal(wrongCommandMethod.headers.allow, 'GET');
  for (const invalid of [null, undefined, 'text', 1, []]) assert.equal(bridge.enqueueCommand(invalid), false);
  const res = get(commandRoute);
  assert.equal(res.writableEnded, false);
  bridge.dispose();
  assert.equal(res.status, 204);
});

test('poll timeout and client disconnect release waiters without responses leaking', async () => {
  const { bridge, routes } = setup();
  const route = routes.get(COMMAND_PATH);
  const closed = get(route);
  closed.emit('close');
  bridge.enqueueCommand({ type: 'activate', requestId: 'after-close', sessionId: 's' });
  assert.equal(closed.writableEnded, false);
  const delivered = get(route);
  assert.equal(delivered.json().requestId, 'after-close');
  bridge.dispose();
});

test('acknowledgements are validated, bounded and normalized before reaching the Host', async () => {
  const { bridge, routes, acknowledgements, errors } = setup();
  const route = routes.get(ACK_PATH);
  assert.equal((await ack(route, {})).status, 204);
  assert.deepEqual(acknowledgements.at(-1), { requestId: '', ok: false, reason: '' });

  assert.equal((await ack(route, { requestId: 'r1', ok: true, reason: 'ignored', extra: 'ignored' })).status, 204);
  assert.deepEqual(acknowledgements.at(-1), { requestId: 'r1', ok: true, reason: 'ignored' });

  assert.equal((await ack(route, { requestId: 42, ok: 'yes', reason: 'x'.repeat(100) })).status, 204);
  assert.equal(acknowledgements.at(-1).requestId, '42');
  assert.equal(acknowledgements.at(-1).ok, false);
  assert.equal(acknowledgements.at(-1).reason.length, 40);

  const wrongMethod = await ack(route, {}, 'GET');
  assert.equal(wrongMethod.status, 405);
  assert.equal(wrongMethod.headers.allow, 'POST');
  assert.equal((await ack(route, '{bad json')).status, 400);
  assert.equal((await ack(route, '[]')).status, 400);
  assert.equal((await ack(route, '')).status, 400);
  assert.equal((await ack(route, '{"requestId":"' + 'x'.repeat(5000) + '"}')).status, 413);
  assert.equal(acknowledgements.length, 3);
  assert.equal(errors.length, 1);
  bridge.dispose();
});

test('session-status pushes only unread completions, validated and bounded', async () => {
  const { bridge, routes, sessionStatusUpdates, errors } = setup();
  const route = routes.get(SESSION_STATUS_PATH);
  assert.equal((await ack(route, { items: [{ sessionId: 's1', failed: true }] })).status, 204);
  assert.deepEqual(sessionStatusUpdates.at(-1), { items: [{ sessionId: 's1', failed: true }], running: [] });
  assert.equal((await ack(route, { items: [], running: ['s1', 's2'] })).status, 204);
  assert.deepEqual(sessionStatusUpdates.at(-1), { items: [], running: ['s1', 's2'] });

  assert.equal((await ack(route, { items: [{ sessionId: 's2', failed: 'yes' }] })).status, 400);
  assert.equal((await ack(route, { items: [{ sessionId: 42 }] })).status, 400);
  assert.equal((await ack(route, { items: [{ sessionId: 'x'.repeat(257) }] })).status, 400);
  assert.equal((await ack(route, { items: {} })).status, 400);
  assert.equal((await ack(route, { items: Array.from({ length: 65 }, (_, i) => ({ sessionId: 's' + i })) })).status, 400);
  assert.equal((await ack(route, { sessionId: 's1' })).status, 400);
  assert.equal((await ack(route, { items: [], running: 's1' })).status, 400);
  assert.equal((await ack(route, { items: [], running: [null] })).status, 400);
  assert.equal((await ack(route, { items: [], running: ['x'.repeat(257)] })).status, 400);
  assert.equal((await ack(route, { items: [], running: Array.from({ length: 65 }, (_, i) => 's' + i) })).status, 400);
  assert.equal((await ack(route, {}, 'GET')).status, 405);
  assert.equal((await ack(route, '{bad json')).status, 400);
  assert.equal((await ack(route, '[]')).status, 400);
  assert.equal((await ack(route, '')).status, 400);
  assert.equal((await ack(route, '{"items":[' + '{"sessionId":"s"},'.repeat(3000) + ']}')).status, 413);
  assert.equal(sessionStatusUpdates.length, 2);
  assert.equal(errors.length, 1);
  bridge.dispose();
});
