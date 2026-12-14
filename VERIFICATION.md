# 声声慢 AI · 开发、修复和部署验收记录

2026-12-14，分支 feature/shengshengman-integrated。工作目录 E 盘 LeYaAI/source。

## 跟唱与训练计划整合版

- DevEco Studio 26 工具链执行 assembleHap 成功，产物未签名。Node 24 运行 README 中的回归命令，21 项通过。在线模型使用替身响应验证格式与失败处理，历史库使用 SQLite 测试驱动。
- 本机网页服务通过健康检查和 9 个公开文件的 SHA256 校验。Chrome 虚拟麦克风完成暂停、恢复和释放检查。用 48 kHz 单声道合成音阶做独立测试，前置静音 2.31 秒，C4 至 C5，每音 750 毫秒。语音增强开启时一次仅命中 6/8，关闭语音处理并补齐每拍最后一帧的时间权重后复测命中 8/8，得分 100。此结果仅用于功能回归，不代表人声准确率。
- 待验收项目包括真人音频与真机延迟、设备 OCR、合听输出、在线教练和云端部署。以下为本次整合前的历史记录，其中 7 个网页资源对应加入跟唱模块前的版本。

## 华为云码道实际记录

在 CodeArts Agent 26.11.200 中打开 source。对话标题「check.mjs 部署前验收修复与测试补充」。智能体面板显示已调用 SkillTool shengshengman-demo。项目保留 [Skill](.codeartsdoer/skills/shengshengman-demo/SKILL.md) 和 [智能体生成的原始验收记录](CODEARTS-VERIFY.md)。

码道改写 demo/check.mjs，并增加 demo/check.test.mjs 的七项测试。它在测试环境内访问回环地址遇到 ENETUNREACH。诊断阶段码道在 Windows 临时目录创建 ssm-diag.mjs，执行被阻止，未打入交付包。保留了原始失败记录。后续在独立项目终端用真实 Node HTTP 服务复测成功。Codex 另补了错误 URL 不回显原始输入的保护及断言。

## 独立开发与验证

| 项目 | 做法 | 实测结果 |
| --- | --- | --- |
| 对照试听 | 浏览器根据音高和起音测量值合成先实测、后标准的对照 | 第 3 音 −283 音分、第 6 音 +1520 ms 样例可以开始试听，切静音时停止，未启用麦克风 |
| AI 教练 | 点击生成。缺少配置或服务异常时保留本地练法与慢练 | 在无密钥的本地测试服务验证未配置提示。在线服务验证本地和 AI 练法切换 |
| 速度修复 | 实测模型曾将 75% 写作 75 拍速。提示词要求只写动作，返回值过滤常见数字速度表达。速度由播放器计算 | 使用 80 BPM 和 75% 的实际在线响应，页面显示 G3、A3、B3，60 BPM |
| 共享缓存 | @redis/client 5.12.5，固定样例经过验证后缓存建议，过期 24 小时，读写超时后使用内存 | 在线同一请求两次 HTTP 200，先 model 再 memory。双服务共享测试使用内存替身，另测本机 Redis 不可达、过期、损坏值和超时。尚未连接华为云 DCS |
| 网页检查 | 本机启动 8790，调用码道检查程序 | 健康检查及 7 个资源 SHA256 一致 |
| 算法回归 | Node 24.15.0，三处音符 × 两种偏差方向 × 四种速度的合成样本 | 24 例位置和方向均正确。无真人准确率推断 |
| 发布检查 | Node 测试、shell 语法、两份 Compose YAML 解析 | 15 项自动测试通过。当前机没有 Docker，未构建容器、签发证书或实际发布公网 |

## 可复现命令

```sh
npm ci --prefix demo --ignore-scripts
node --check demo/app.js
node --test demo/cache.test.mjs demo/check.test.mjs demo/server.test.mjs coach/deepseek.test.mjs
node alignment.test.mjs
node --env-file-if-exists=coach/.env demo/server.mjs
# 另一个终端
node demo/check.mjs http://127.0.0.1:8790
```

工作记录包内含 node-tests.log、alignment.log、health.log 与修复前后两份模型响应。部署包只提供网页和约束样例的接口，完整工程保留原鸿蒙客户端。云端后续操作见 [上云手册](CLOUD.md)。
