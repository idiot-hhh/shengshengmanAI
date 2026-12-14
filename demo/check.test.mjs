import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { check, parseOrigin, CheckError } from './check.mjs';
import { createDemoServer } from './server.mjs';

const quiet = () => {};

async function demo(t) {
  const server = createDemoServer(undefined);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise(resolve => server.close(resolve)));
  return 'http://127.0.0.1:' + server.address().port;
}

async function mock(t, handler) {
  const server = createServer((req, res) => {
    Promise.resolve(handler(req, res)).catch(() => {
      if (!res.writableEnded) { try { res.destroy(); } catch {} }
    });
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise(resolve => { server.closeAllConnections?.(); server.close(resolve); }));
  return 'http://127.0.0.1:' + server.address().port;
}

function json(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(body));
}

const localBody = name => readFile(new URL(name, import.meta.url));

test('正常：健康检查与全部资源 SHA256 一致时通过', async (t) => {
  const origin = await demo(t);
  const lines = [];
  const result = await check(origin, { log: (...args) => lines.push(args.join(' ')) });
  assert.equal(result.origin, origin);
  assert.equal(result.files, 9);
  for (const file of ['index.html', 'style.css', 'app.js', 'live.js', 'detector.js', 'normal.json', 'pitch.json', 'rhythm.json', 'silent.json']) {
    assert.ok(lines.some(line => line.startsWith('PASS ' + file)), 'missing PASS for ' + file);
  }
  assert.ok(lines.at(-1).startsWith('PASS ' + origin), 'missing final origin PASS');
});

test('异常：资源内容不一致时指出文件与期望/实际 SHA256', async (t) => {
  const origin = await mock(t, async (req, res) => {
    const path = (req.url ?? '').split('?')[0];
    if (path === '/healthz') return json(res, 200, { status: 'ok', samples: 4 });
    const name = path === '/' ? 'index.html' : path.slice(1);
    if (name === 'app.js') {
      res.writeHead(200, { 'Content-Type': 'text/javascript' });
      return res.end('/* tampered app.js */');
    }
    try {
      res.writeHead(200);
      res.end(await localBody(name));
    } catch {
      json(res, 404, { code: 'NOT_FOUND' });
    }
  });
  await assert.rejects(() => check(origin, { log: quiet }), (error) => {
    assert.ok(error instanceof CheckError);
    assert.equal(error.where, 'app.js');
    assert.match(error.reason, /不一致/);
    assert.match(error.reason, /期望/);
    assert.match(error.reason, /实际/);
    return true;
  });
});

test('异常：健康检查不符时指出期望与实际', async (t) => {
  const origin = await mock(t, (req, res) => json(res, 200, { status: 'ok', samples: 3 }));
  await assert.rejects(() => check(origin, { log: quiet }), (error) => {
    assert.ok(error instanceof CheckError);
    assert.equal(error.where, '/healthz');
    assert.match(error.reason, /健康检查不符/);
    assert.match(error.reason, /"samples":3/);
    return true;
  });
});

test('异常：资源返回非 200 时指出状态码与路径', async (t) => {
  const origin = await mock(t, async (req, res) => {
    const path = (req.url ?? '').split('?')[0];
    if (path === '/healthz') return json(res, 200, { status: 'ok', samples: 4 });
    if (path === '/style.css') return json(res, 500, { code: 'BOOM' });
    const name = path === '/' ? 'index.html' : path.slice(1);
    try {
      res.writeHead(200);
      res.end(await localBody(name));
    } catch {
      json(res, 404, { code: 'NOT_FOUND' });
    }
  });
  await assert.rejects(() => check(origin, { log: quiet }), (error) => {
    assert.ok(error instanceof CheckError);
    assert.equal(error.where, '/style.css');
    assert.match(error.reason, /500/);
    return true;
  });
});

test('异常：健康检查超时时给出超时原因', async (t) => {
  const origin = await mock(t, async (req, res) => {
    await new Promise(resolve => setTimeout(resolve, 400));
    if (!res.writableEnded && !res.destroyed) json(res, 200, { status: 'ok', samples: 4 });
  });
  await assert.rejects(() => check(origin, { timeoutMs: 50, log: quiet }), (error) => {
    assert.ok(error instanceof CheckError);
    assert.equal(error.where, '/healthz');
    assert.match(error.reason, /超时/);
    return true;
  });
});

test('异常：URL 含账号或密码时拒绝', () => {
  assert.throws(() => parseOrigin('http://user:secret@['), error => !error.message.includes('secret'));
  for (const target of ['http://user:secret@127.0.0.1:8790', 'https://admin:pass@demo.example.com']) {
    assert.throws(() => parseOrigin(target), (error) => {
      assert.ok(error instanceof CheckError);
      assert.match(error.reason, /账号或密码/);
      return true;
    });
  }
});

test('异常：远程 HTTP 拒绝，本机 HTTP 与 HTTPS 接受', () => {
  assert.throws(() => parseOrigin('http://example.com'), /HTTPS/);
  assert.equal(parseOrigin(undefined).origin, 'http://127.0.0.1:8790');
  assert.equal(parseOrigin('http://127.0.0.1:8790').origin, 'http://127.0.0.1:8790');
  assert.equal(parseOrigin('http://localhost:8790').hostname, 'localhost');
  assert.equal(parseOrigin('http://[::1]:8790').hostname, '[::1]');
  assert.equal(parseOrigin('https://demo.example.com').origin, 'https://demo.example.com');
});
