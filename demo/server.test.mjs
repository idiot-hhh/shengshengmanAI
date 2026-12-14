import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';
import { createDemoServer } from './server.mjs';

async function listen(t, provider, options) {
  const server = createDemoServer(provider, options);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise(resolve => server.close(resolve)));
  return 'http://127.0.0.1:' + server.address().port;
}

test('demo serves measured samples and limits AI calls to real note findings', async (t) => {
  const calls = [];
  const origin = await listen(t, async finding => {
    calls.push(finding);
    return { exercise: '先数拍，再唱第六个音。', scope: 'context', percent: 75 };
  });
  const rhythm = await (await fetch(origin + '/rhythm.json')).json();
  assert.deepEqual(await (await fetch(origin + '/healthz')).json(), { status: 'ok', samples: 4 });
  assert.equal(rhythm.notes[5].actual, 6.85);
  assert.equal(rhythm.notes[5].expected, 5.33);
  const quiet = await (await fetch(origin + '/silent.json')).json();
  assert.equal(quiet.points.length, 0);
  for (const path of ['/.env', '/deepseek.mjs', '/.codeartsdoer/']) {
    assert.equal((await fetch(origin + path)).status, 404);
  }
  const post = finding => fetch(origin + '/api/coach', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(finding)
  });
  const finding = { kind: 'rhythm', noteIndex: 6, delta: 1520, guided: false, bpm: 80 };
  assert.equal((await post({ ...finding, delta: 1519 })).status, 400);
  assert.equal((await post({ ...finding, extra: 'x'.repeat(1400) })).status, 413);
  const results = await Promise.all([post(finding), post(finding)]);
  for (const response of results) {
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { exercise: '先数拍，再唱第六个音。', scope: 'context', percent: 75 });
  }
  assert.deepEqual(calls, [{ ...finding, target: 'A3' }]);
  assert.equal((await post(finding)).headers.get('x-coach-source'), 'memory');
});

test('two server instances reuse a coach response through shared storage', async t => {
  const db = new Map();
  const redis = { get: k => db.get(k), set: (k,v) => db.set(k,v) };
  let calls = 0;
  for (const expected of ['model', 'redis']) {
    const origin = await listen(t, async () => {
      calls++;
      return { exercise:'听清第二拍再唱。', scope:'context', percent:75 };
    }, {redis});
    const reply = await fetch(origin + '/api/coach', {
      method:'POST', headers:{'Content-Type':'application/json'},
      body:JSON.stringify({kind:'pitch',noteIndex:3,delta:-283,guided:false,bpm:80})
    });
    assert.equal(reply.headers.get('x-coach-source'),expected);
    assert.equal((await reply.json()).percent,75);
  }
  assert.equal(calls,1);
});

test('charts stay available without credentials or when the provider fails', async t => {
  for (const [provider, expected] of [
    [undefined, 503],
    [async () => { throw new Error('unavailable'); }, 502]
  ]) {
    const origin = await listen(t, provider);
    const response = await fetch(origin + '/api/coach', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ kind: 'pitch', noteIndex: 3, delta: -283, guided: false, bpm: 80 })
    });
    assert.equal(response.status, expected);
    assert.equal((await fetch(origin + '/pitch.json')).status, 200);
  }
});
