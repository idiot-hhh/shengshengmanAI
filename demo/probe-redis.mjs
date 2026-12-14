import { randomUUID } from 'node:crypto';
import { openRedis, planCache } from './cache.mjs';
import { once } from 'node:events';
let client;
try {
  if (!process.env.REDIS_URL) throw Error();
  client = await openRedis(process.env.REDIS_URL);
  if (!client.isReady) await once(client, 'ready', { signal: AbortSignal.timeout(5000) });
  const opts = { redis:client, ttl:60, model:'probe' };
  const id = randomUUID();
  await planCache(opts).put(id,{exercise:'probe'});
  const hit = await planCache(opts).get(id);
  if (hit?.source !== 'redis' || hit.plan.exercise !== 'probe') throw Error();
  console.log('PASS Redis shared cache SET EX / GET, probe expires in 60 seconds');
} catch {
  console.error('FAIL Redis probe. Check REDIS_URL, network, credentials and TLS.');
  process.exitCode = 1;
} finally {
  if (client?.isOpen) client.destroy();
}
