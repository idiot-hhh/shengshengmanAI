---
name: shengshengman-demo
description: 声声慢 AI 赛题 1 的网页部署前检查、华为云资源询价、授权后部署与验收。
---

# 声声慢网页交付

在含 PRELIMINARY.md 的源码根目录工作，先看该文件和 Dockerfile。不能把移动端的 8787 教练服务当作公开入口。

## 本地检查

用 Node 24 执行 `node alignment.test.mjs` 和 `node --test demo/server.test.mjs coach/deepseek.test.mjs`。未通过先修复。无网络也应能查看四个样例并试听。执行 `node demo/server.mjs` 后另开终端运行 `node demo/check.mjs`。若端口已在使用，先确认是本工程的服务。

## 华为云准备

1. 仅使用已授权、已安装的华为云工具和 Skills。先只读核对账号可用区域、比赛代金券、资源配额和计价。输出地域、规格、计费方式、试运行时长、流量和模型费用、预计合计、释放方法及计费依据。等待用户确认费用与配置再创建资源或公开发布。
2. 建议从单实例容器和 HTTPS 入口起步。若选用 DCS Redis 存储共享建议，先为 demo/server.mjs 增加带过期时间的缓存适配和断连降级测试，使用同一私网。未实现读写和命中验证前不要为展示开通空实例。
3. 在具备 Docker 的构建机执行 `docker build -t shengshengman-demo .`。仅将 .dockerignore 指定的网页文件和模型适配器放入构建上下文。密钥由运行环境注入，不写入镜像。可在本地执行 `docker run --rm -p 127.0.0.1:8790:8790 shengshengman-demo` 后复测。
4. 获批后根据实际可用的云部署 Skill 发布已验证镜像，映射容器 8790，配置 HTTPS 和 /healthz。保留上一版镜像用于回滚。用 `node demo/check.mjs https://实际域名` 验收，再从浏览器点击节奏样例生成建议。检查第六音 +1520 ms、静音禁用及页面重载。不得用本机截图代替线上验收。
5. 保存实际使用的智能体对话、Skill、构建输出、脱敏资源清单、健康检查、效果截图与回滚步骤。失败时报告具体阻塞及已产生的费用。演示结束时按已确认的保留计划清理计费资源。
