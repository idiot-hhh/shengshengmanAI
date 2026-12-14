import { createServer } from 'node:http';
import { generateExercise, dailyEvidence } from './deepseek.mjs';

const MAX_BODY = 1024;
const kinds = new Set(['pitch', 'rhythm', 'duration', 'missing', 'steady']);
const port = Number(process.env.COACH_PORT ?? 8787);
const apiKey = process.env.DEEPSEEK_API_KEY?.trim();
const model = process.env.DEEPSEEK_MODEL?.trim() || 'deepseek-flash';

function send(response, status, body) {
  response.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  response.end(JSON.stringify(body));
}

function validFinding(finding) {
  return finding !== null && typeof finding === 'object' &&
    kinds.has(finding.kind) && Number.isInteger(finding.noteIndex) &&
    (finding.kind === 'steady' ? finding.noteIndex === 0 : finding.noteIndex >= 1 && finding.noteIndex <= 256) &&
    Number.isInteger(finding.delta) && Math.abs(finding.delta) <= 61000 &&
    typeof finding.guided === 'boolean' && Number.isFinite(finding.bpm) && finding.bpm >= 20 && finding.bpm <= 400;
}

createServer(async (request, response) => {
  const daily = request.url === '/api/coach/daily';
  if (request.method !== 'POST' || (!daily && request.url !== '/api/coach')) {
    send(response, 404, { code: 'NOT_FOUND' });
    return;
  }
  let finding;
  try {
    const chunks = [];
    let size = 0;
    for await (const chunk of request.iterator({ destroyOnReturn: false })) {
      size += chunk.length;
      if (size > MAX_BODY) {
        request.resume();
        send(response, 413, { code: 'REQUEST_TOO_LARGE' });
        return;
      }
      chunks.push(chunk);
    }
    finding = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (daily ? !dailyEvidence(finding) : !validFinding(finding)) {
      send(response, 400, { code: 'INVALID_FINDING' });
      return;
    }
  } catch {
    send(response, 400, { code: 'INVALID_JSON' });
    return;
  }
  if (!apiKey) {
    send(response, 503, { code: 'NOT_CONFIGURED' });
    return;
  }
  try {
    if (daily) {
      const result = await generateExercise(dailyEvidence(finding),apiKey,model,true);
      return send(response,200,result);
    }
    const { kind, noteIndex, delta, guided, bpm, target } = finding;
    const input = { kind, noteIndex, delta, guided, bpm };
    if (typeof target === 'string' && /^[A-G]♯?(-1|[0-9])$/.test(target)) input.target = target;
    const plan = await generateExercise(input, apiKey, model);
    send(response, 200, plan);
  } catch (error) {
    console.warn('Coach provider failed:', error.message);
    send(response, 502, { code: 'PROVIDER_UNAVAILABLE' });
  }
}).listen(port, '127.0.0.1', () => {
  console.log(`Coach service ready on 127.0.0.1:${port}`);
});
