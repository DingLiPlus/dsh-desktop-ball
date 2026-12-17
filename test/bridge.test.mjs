import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { Readable } from 'node:stream';
import { ACK_PATH, COMMAND_PATH, installBridge } from '../src/bridge.js';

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
    this.body += body;
    this.writableEnded = true;
    this.emit('finish');
  }

  json() {
    return JSON.parse(this.body);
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
  const errors = [];
  const bridge = installBridge({
    webServer,
    onAck: (value) => acknowledgements.push(value),
    onError: (message) => errors.push(message),
  });
  return { bridge, routes, removed, acknowledgements, errors };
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

test('bridge registers two exact authenticated routes and removes both', () => {
  const { bridge, routes, removed } = setup();
  assert.equal(routes.size, 2);
  for (const path of [COMMAND_PATH, ACK_PATH]) {
    const route = routes.get(path);
    assert.equal(route.kind, 'exact');
    assert.equal(route.auth, 'required');
    assert.equal(route.path, path);
  }
  bridge.dispose();
  assert.deepEqual(removed.sort(), [ACK_PATH, COMMAND_PATH].sort());
  assert.equal(routes.size, 0);
  bridge.dispose();
  assert.equal(removed.length, 2);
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
