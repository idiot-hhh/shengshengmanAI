import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { extname } from 'node:path';
import { pathToFileURL } from 'node:url';
import { generateExercise } from '../coach/deepseek.mjs';
import { planCache, openRedis } from './cache.mjs';

const samples = ['normal.json', 'pitch.json', 'rhythm.json', 'silent.json'];
const publicFiles = new Set(['index.html', 'style.css', 'app.js', 'live.js', 'detector.js', ...samples]);
const mime = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.json': 'application/json' };
const findingKey = ({ kind, noteIndex, delta, guided, bpm }) =>
  JSON.stringify([kind, noteIndex, delta, guided, bpm]);

function sampleFindings() {
  const entries = new Map();
  for (const name of samples) {
    const report = JSON.parse(readFileSync(new URL(name, import.meta.url), 'utf8'));
    report.notes.forEach((note, index) => {
      if (!Number.isFinite(note.actual) || !Number.isFinite(note.cents)) return;
      const values = { pitch: Math.round(note.cents), rhythm: Math.round((note.actual - note.expected) * 1000) };
      for (const [kind, delta] of Object.entries(values)) {
        const finding = { kind, noteIndex: index + 1, delta, guided: report.guided, bpm: 80 };
        const pitch = ['C','C♯','D','D♯','E','F','F♯','G','G♯','A','A♯','B'][note.midi % 12];
        entries.set(findingKey(finding), { ...finding, target: pitch + (Math.floor(note.midi / 12) - 1) });
      }
    });
  }
  return entries;
}

function json(res, status, data) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(data));
}

export function createDemoServer(provider, options = {}) {
  const findings = sampleFindings();
  const exercises = planCache(options);
  const pending = new Map();
  let retryAfter = 0;
  return createServer(async (req, res) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    const path = (req.url ?? '').split('?')[0];
    if (req.method === 'GET' && path === '/healthz') {
      return json(res, 200, { status: 'ok', samples: samples.length });
    }
    if (req.method === 'POST' && path === '/api/coach') {
      if (req.headers['content-type']?.split(';')[0].trim().toLowerCase() !== 'application/json') {
        return json(res, 415, { code: 'JSON_REQUIRED' });
      }
      const chunks = [];
      let size = 0;
      let body;
      try {
        for await (const chunk of req.iterator({ destroyOnReturn: false })) {
          size += chunk.length;
          if (size > 1024) {
            req.resume();
            return json(res, 413, { code: 'REQUEST_TOO_LARGE' });
          }
          chunks.push(chunk);
        }
        body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      } catch {
        return json(res, 400, { code: 'INVALID_JSON' });
      }
      const key = findingKey(body ?? {});
      const finding = findings.get(key);
      if (!finding) return json(res, 400, { code: 'INVALID_FINDING' });
      if (!provider) return json(res, 503, { code: 'NOT_CONFIGURED' });
      const saved = await exercises.get(key);
      if (saved) {
        res.setHeader('X-Coach-Source', saved.source);
        return json(res, 200, saved.plan);
      }
      if (!pending.has(key)) {
        if (pending.size >= 3 || Date.now() < retryAfter) return json(res, 429, { code: 'TRY_LATER' });
        pending.set(key, Promise.resolve().then(() => provider(finding)).then(async exercise => {
          await exercises.put(key, exercise);
          return exercise;
        }).catch(error => {
          retryAfter = Date.now() + 5000;
          throw error;
        }).finally(() => pending.delete(key)));
      }
      try {
        const result = await pending.get(key);
        res.setHeader('X-Coach-Source', 'model');
        return json(res, 200, result);
      } catch {
        return json(res, 502, { code: 'PROVIDER_UNAVAILABLE' });
      }
    }
    const name = path === '/' ? 'index.html' : path.slice(1);
    if (!publicFiles.has(name)) return json(res, 404, { code: 'NOT_FOUND' });
    if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { code: 'METHOD_NOT_ALLOWED' });
    try {
      const file = await readFile(new URL(name, import.meta.url));
      res.writeHead(200, { 'Content-Type': mime[extname(name)] + '; charset=utf-8', 'Cache-Control': 'no-cache' });
      res.end(req.method === 'HEAD' ? undefined : file);
    } catch {
      json(res, 404, { code: 'NOT_FOUND' });
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const host = process.env.DEMO_HOST || '127.0.0.1';
  const port = Number(process.env.PORT || 8790);
  const key = process.env.DEEPSEEK_API_KEY?.trim();
  const model = process.env.DEEPSEEK_MODEL?.trim() || 'deepseek-flash';
  const provider = key ? finding => generateExercise(finding, key, model) : undefined;
  let redis;
  if (process.env.REDIS_URL) {
    try { redis = await openRedis(process.env.REDIS_URL); }
    catch { console.warn('Redis initialization failed. Using memory cache.'); }
  }
  const app = createDemoServer(provider, { redis, model });
  app.listen(port, host, () => console.log('Demo listening on http://' + host + ':' + port));
  process.once('SIGTERM', () => app.close(() => {
    if (redis?.isOpen) redis.destroy();
  }));
}
