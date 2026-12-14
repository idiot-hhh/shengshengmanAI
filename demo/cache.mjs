import { createHash } from 'node:crypto';

export async function openRedis(url) {
  const { createClient } = await import('@redis/client');
  const client = createClient({
    url, disableOfflineQueue: true, commandsQueueMaxLength: 32,
    socket: { connectTimeout: 1500, reconnectStrategy: retries => Math.min(30000, 1000 * 2 ** retries) }
  });
  let reported = false;
  client.on('error', () => {
    if (!reported) console.warn('Redis unavailable, using in-memory coach cache.');
    reported = true;
  });
  client.on('ready', () => { reported = false; console.info('Redis ready.'); });
  client.connect().catch(() => {});
  return client;
}

async function bounded(fn) {
  let timer;
  try {
    return await Promise.race([Promise.resolve().then(fn),
      new Promise(resolve => { timer = setTimeout(resolve, 250); })]);
  } catch {
    return undefined;
  } finally { clearTimeout(timer); }
}

function decode(raw, now, ttl) {
  try {
    const { plan, expires } = JSON.parse(raw);
    if (!Number.isFinite(expires) || expires <= now || expires > now + ttl * 1000 ||
      typeof plan?.exercise !== 'string' || !plan.exercise.trim() || plan.exercise.length > 120) return;
    const clean = { exercise: plan.exercise };
    if (['single','context'].includes(plan.scope) && [75,90].includes(plan.percent)) {
      clean.scope = plan.scope;
      clean.percent = plan.percent;
    }
    return { plan: clean, expires };
  } catch { return undefined; }
}

// Only the fixed, server-verified sample findings can create entries.
export function planCache({ redis, now = Date.now, ttl = 86400, model = 'deepseek-flash' } = {}) {
  const memory = new Map();
  const name = key => 'ssm:coach:v2:' + createHash('sha256').update(model + ':' + key).digest('hex');
  return {
    async get(key) {
      const entry = memory.get(key);
      if (entry?.expires > now()) return { plan: entry.plan, source: 'memory' };
      memory.delete(key);
      if (!redis || redis.isReady === false) return;
      const raw = await bounded(() => redis.get(name(key)));
      const hit = raw && decode(raw, now(), ttl);
      if (hit) {
        memory.set(key, hit);
        return { plan: hit.plan, source: 'redis' };
      }
    },
    async put(key, plan) {
      const entry = { plan, expires: now() + ttl * 1000 };
      memory.set(key, entry);
      if (redis && redis.isReady !== false) {
        await bounded(() => redis.set(name(key), JSON.stringify(entry), { EX: ttl }));
      }
    }
  };
}
