import { test } from 'node:test';
import assert from 'node:assert/strict';
import { planCache, openRedis } from './cache.mjs';

const plan = { exercise: '听清再唱。', scope: 'context', percent: 75 };
test('another instance can read a validated entry until its original expiration', async () => {
  let now = 0, data;
  const redis = {
    get: async k => data?.k === k ? data.v : null,
    set: async (k,v,opts) => { data = { k,v,opts }; }
  };
  const opts = { redis, now: () => now, ttl: 15, model:'flash' };
  const first = planCache(opts);
  await first.put('test',plan);
  assert.equal(data.opts.EX,15);
  assert.ok(!data.k.includes('test'));
  assert.equal((await first.get('test')).source, 'memory');
  now = 14999;
  const next = planCache(opts);
  assert.deepEqual(await next.get('test'), { plan, source:'redis' });
  assert.equal(await planCache({...opts,model:'other'}).get('test'), undefined);
  now++;
  assert.equal(await next.get('test'), undefined);
  assert.equal(await first.get('test'), undefined);
});
test('malformed values, offline and stalled cache leave local advice available', async () => {
  const broken = planCache({ redis: { get: async () => 'bad JSON', set: async () => { throw Error(); } } });
  assert.equal(await broken.get('test'),undefined);
  await broken.put('test',plan);
  assert.deepEqual((await broken.get('test')).plan, plan);
  const stalled = planCache({ redis:{get:()=>new Promise(()=>{})} });
  assert.equal(await stalled.get('test'),undefined);
});
test('an unavailable local Redis endpoint does not stop the web app', async () => {
  const client = await openRedis('redis://127.0.0.1:1');
  try {
    assert.equal(await planCache({redis:client}).get('test'), undefined);
  } finally { if(client.isOpen) client.destroy(); }
});
