import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';

// 对已部署的演示做只读验收：不发送凭据、不发 POST、不调用模型，只读 GET 与本地比对。
const DEFAULT_ORIGIN = 'http://127.0.0.1:8790';
const DEFAULT_TIMEOUT_MS = 8000;
const LOCAL_HOSTS = ['127.0.0.1', 'localhost', '[::1]'];
const PUBLIC_FILES = ['index.html', 'style.css', 'app.js', 'live.js', 'detector.js', 'normal.json', 'pitch.json', 'rhythm.json', 'silent.json'];
const EXPECTED_HEALTH = { status: 'ok', samples: 4 };

// 统一的验收失败类型，携带失败路径与原因，便于命令行和测试精确定位。
export class CheckError extends Error {
  constructor(where, reason) {
    super(`${where}: ${reason}`);
    this.name = 'CheckError';
    this.where = where;
    this.reason = reason;
  }
}

export function parseOrigin(input) {
  let origin;
  try {
    origin = new URL(input ?? DEFAULT_ORIGIN);
  } catch {
    throw new CheckError('origin', 'URL 无法解析');
  }
  if (origin.username || origin.password) {
    throw new CheckError(origin.origin, 'URL 含账号或密码，已拒绝');
  }
  const isHttps = origin.protocol === 'https:';
  const isLocalHttp = origin.protocol === 'http:' && LOCAL_HOSTS.includes(origin.hostname);
  if (!isHttps && !isLocalHttp) {
    throw new CheckError(origin.origin, '远程部署必须使用 HTTPS（仅 127.0.0.1/localhost/[::1] 允许 HTTP）');
  }
  return origin;
}

const sha = data => createHash('sha256').update(data).digest('hex');

async function request(requestPath, origin, timeoutMs) {
  let response;
  try {
    response = await fetch(new URL(requestPath, origin), {
      redirect: 'error',
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (error) {
    if (error?.name === 'TimeoutError') {
      throw new CheckError(requestPath, `请求超时（>${timeoutMs} ms 无响应）`);
    }
    throw new CheckError(requestPath, `请求失败：${error?.message ?? error}`);
  }
  if (response.status !== 200) {
    throw new CheckError(requestPath, `HTTP 状态码 ${response.status}，期望 200`);
  }
  return response;
}

export async function check(input, { timeoutMs = DEFAULT_TIMEOUT_MS, log = console.log } = {}) {
  const origin = parseOrigin(input);

  const health = await request('/healthz', origin, timeoutMs);
  let healthBody;
  try {
    healthBody = await health.json();
  } catch {
    throw new CheckError('/healthz', '响应不是合法 JSON');
  }
  const healthOk = healthBody && healthBody.status === EXPECTED_HEALTH.status && healthBody.samples === EXPECTED_HEALTH.samples;
  if (!healthOk) {
    throw new CheckError('/healthz', `健康检查不符，期望 ${JSON.stringify(EXPECTED_HEALTH)}，实际 ${JSON.stringify(healthBody)}`);
  }

  for (const file of PUBLIC_FILES) {
    const requestPath = file === 'index.html' ? '/' : '/' + file;
    const response = await request(requestPath, origin, timeoutMs);
    let actual;
    try {
      actual = sha(Buffer.from(await response.arrayBuffer()));
    } catch (error) {
      if (error?.name === 'TimeoutError') {
        throw new CheckError(file, `读取响应体超时（>${timeoutMs} ms）`);
      }
      throw new CheckError(file, `读取响应体失败：${error?.message ?? error}`);
    }
    let expected;
    try {
      expected = sha(await readFile(new URL(file, import.meta.url)));
    } catch (error) {
      throw new CheckError(file, `无法读取本地基准文件：${error?.message ?? error}`);
    }
    if (actual !== expected) {
      throw new CheckError(file, `部署资源与本地源码不一致（SHA256 期望 ${expected.slice(0, 12)}，实际 ${actual.slice(0, 12)}）`);
    }
    log('PASS', file, actual.slice(0, 12));
  }
  log('PASS', origin.origin, 'health and public asset integrity');
  return { origin: origin.origin, files: PUBLIC_FILES.length };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    await check(process.argv[2]);
  } catch (error) {
    if (error instanceof CheckError) {
      console.error('FAIL', error.where, '-', error.reason);
    } else {
      console.error('ERROR', error?.message ?? error);
    }
    process.exitCode = 1;
  }
}
