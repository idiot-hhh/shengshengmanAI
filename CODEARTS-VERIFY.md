# CODEARTS-VERIFY

- 日期：2026-12-14
- 工程：E:/codex/projects/LeYaAI/source（声声慢 AI 赛题 1 网页演示）
- 阶段：部署前本地验收（不部署、不调用云）
- 结论：代码改动已完成，`alignment.test.mjs` 通过；涉及回环网络的 node:test 用例受沙箱 `ENETUNREACH` 阻塞，未能在本环境得到全绿结果，需在放开回环网络的环境另行独立验证。端到端验收未执行。

## 1. 实际调用的 Skill

- 名称：`shengshengman-demo`（项目级技能，`.codeartsdoer/skills/shengshengman-demo/SKILL.md`）
- 依据其「本地检查」要求：用 Node 24 执行 `node alignment.test.mjs` 与 `node --test demo/server.test.mjs coach/deepseek.test.mjs`；执行 `node demo/server.mjs` 后另开终端运行 `node demo/check.mjs`。本次据此组织命令。

## 2. 代码改动

仅改动/新增以下文件，未触碰其他源码、测试或配置：

### 2.1 `demo/check.mjs`（重写，保留原有语义）

保留项：
- 逐文件 SHA256 比对：`index.html`、`style.css`、`app.js`、`normal.json`、`pitch.json`、`rhythm.json`、`silent.json`。
- 仅允许 HTTPS，或本机（`127.0.0.1`/`localhost`/`[::1]`）HTTP。
- 现有命令行：`node demo/check.mjs [origin]`，默认 `http://127.0.0.1:8790`。
- 健康检查断言 `{ status: 'ok', samples: 4 }`；只读 GET，不发凭据、不发 POST、不调用模型。

修复项：
- 超时：统一 `timeoutMs`（默认 8000ms），`fetch` 使用 `AbortSignal.timeout`；捕获 `TimeoutError` 转为带路径的 `CheckError`，原因明确为「请求超时（>N ms 无响应）」；读取响应体超时单独提示。
- 资源不一致提示：SHA256 不符时抛出 `CheckError(file, "部署资源与本地源码不一致（SHA256 期望 <前12位>，实际 <前12位>）")`，明确指出文件名、期望值与实际值。
- 失败路径与原因：新增并导出 `CheckError { where, reason }`；命令行失败打印 `FAIL <路径> - <原因>` 并置 `process.exitCode = 1`，非预期错误打印 `ERROR`。
- 拒绝含账号密码的 URL：`parseOrigin` 检测 `origin.username || origin.password`，命中直接抛 `CheckError`（「URL 含账号或密码，已拒绝」）。
- 可测试性：导出 `parseOrigin`、`check`、`CheckError`，保留 `import.meta.url === pathToFileURL(process.argv[1]).href` 的直接运行入口。

### 2.2 `demo/check.test.mjs`（新增，使用 `node:test`）

覆盖正常与异常共 7 个用例：
1. 正常：以 `createDemoServer` 启动真实服务，`check` 通过，7 个资源均出现 `PASS`。
2. 资源内容不一致：mock 篡改 `app.js`，断言 `CheckError.where === 'app.js'` 且原因含「不一致/期望/实际」。
3. 健康检查不符：`samples: 3`，断言路径 `/healthz` 与期望/实际。
4. 资源非 200：`style.css` 返回 500，断言路径 `/style.css` 与状态码。
5. 健康检查超时：mock 延迟响应 + 小 `timeoutMs`，断言原因含「超时」。
6. URL 含账号/密码：`http://user:secret@...`、`https://admin:pass@...` 均被拒绝。
7. 协议：远程 `http://example.com` 拒绝；本机 HTTP 与 HTTPS 接受；默认地址正确。

测试辅助函数 `demo()`/`mock()` 使用临时回环端口（`listen(0, '127.0.0.1')`），并在 `t.after` 中 `closeAllConnections()` + `close()` 释放自建服务。

### 2.3 `CODEARTS-VERIFY.md`（本文档，新增）

## 3. 实际执行的命令与结果

| 命令 | 结果 |
| --- | --- |
| `node alignment.test.mjs` | 通过。输出多段 `PASS: ...`，末行 `Synthetic single-error trials: 24 max error in cents: 0`，进程正常结束。 |
| `node --test demo/server.test.mjs coach/deepseek.test.mjs` | 部分通过：`pass 1 / fail 2`。`coach/deepseek.test.mjs` 通过；`demo/server.test.mjs` 两个用例失败，报 `TypeError: fetch failed`，底层 `Error: connect ENETUNREACH 127.0.0.1:<port> - Local (0.0.0.0:<port>)`。该文件为既有测试，本次未修改。 |
| `node --test demo/check.test.mjs` | 失败，且失败集中在需要回环 fetch 的用例（正常、不一致、健康不符、非 200、超时）。错误为 `请求失败：fetch failed`，即请求未到达被测服务（底层 ENETUNREACH），断言落空于此连接失败而非业务逻辑。URL 校验类用例不依赖网络。 |
| `node demo/check.test.mjs`（直接运行） | 结果同上，仍为回环 fetch 失败。 |
| `node -e '...'`（CommonJS 顶层回环对照） | 对同一临时回环端口：`http.request OK 200 ok`，`fetch OK 200 ok`。 |
| `node -e '...'`（查询代理环境变量） | `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY/NO_PROXY` 等均为 `undefined`，无代理。 |
| `node --input-type=module -e '...'`（两条 ESM 诊断） | 被沙箱拦截，未执行。 |
| 向 `%TEMP%` 写诊断脚本并运行 | 被沙箱拦截（项目外路径），未执行。 |
| `node -e` 内 `node:test` + `http.request`/`fetch` 对比 | 执行被中止，未取得结果（随后按要求停止诊断）。 |

## 4. 沙箱 ENETUNREACH 阻塞说明

- 现象：在 `node --test` 及测试文件运行上下文内，`fetch` 访问 `127.0.0.1` 上的临时回环端口时，报 `connect ENETUNREACH <ip>:<port> - Local (0.0.0.0:<port>)`，请求未到达自建服务。
- 对照：同一环境下，`node -e`（CommonJS）顶层脚本对临时回环端口的 `http.request` 与 `fetch` 均返回 `200 OK`；且无任何代理环境变量。
- 判断：这是本沙箱对「测试运行上下文中 undici/fetch 回环连接」的限制，而非 `demo/check.mjs` 的业务逻辑缺陷；既有 `demo/server.test.mjs` 同样受影响，说明不是本次改动引入。
- 处置：按用户要求停止进一步网络诊断，不再重试或改动既有测试。

## 5. 未做事项 / 需另行独立验证

以下均未执行或未取得结果，需在无网络限制的环境独立验证：
- 端到端验收：`node demo/server.mjs` 起服后另开终端 `node demo/check.mjs`（临时回环端口自测 + 结束释放）未执行。
- `demo/check.test.mjs` 全部用例的全绿结果未能在本沙箱取得（受 ENETUNREACH 阻塞）。
- 既有 `demo/server.test.mjs`、`coach/deepseek.test.mjs` 的完整通过未能在本沙箱复现（后者已通过，前者受同一网络阻塞）。
- Docker 构建 `docker build -t shengshengman-demo .` 与容器起服复测未执行。
- 华为云资源询价、创建、部署、HTTPS 线上 `node demo/check.mjs https://实际域名` 验收未执行（本阶段不涉及，且需另行授权）。
- 移动端 / 模拟器相关验收未执行。

## 6. 执行边界声明

- 未安装任何依赖；未调用云服务；未推送仓库。
- 未访问凭据或其他项目；未使用含账号密码的 URL。
- 仅允许 HTTPS 或本机 HTTP。
- 仅修改 `demo/check.mjs`、新增 `demo/check.test.mjs` 与本 `CODEARTS-VERIFY.md`，未改动其他既有测试或源码。
