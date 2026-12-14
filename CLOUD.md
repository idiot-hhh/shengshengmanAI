# 声声慢 AI｜华为云部署与费用清单

2026-12-14 · 适用赛题 1 · 交付的是可部署软件包。尚未下单、备案、构建云镜像或对公网发布。

## 先做哪一步

初赛截图明确无需 Demo 链接。建议先用已有的本机演示，再核对学校是否可提供已备案子域名和比赛代金券。需要展示实际华为云关联服务时，优先选同一地区、同一 VPC 的 ECS 和 DCS Redis，按实际演示时长计费。若暂时只部署网页，单机内存缓存足够。

评委浏览器 → HTTPS 网关 → 网页及受限教练接口 → DeepSeek。DCS 仅保存固定样例的建议，默认有效期 24 小时。网页用预分析数据，试听为合成音。鸿蒙端实时跟唱、录音、YIN 和 DTW 保持设备本地。网页接口只接受内置样例摘要，不接收任意手机录音。当前移动端仍经模拟器宿主机 8787 访问教练，不能把这个本机接口直接公开。

## 配置和报价

| 用途 | 选型建议 | 计费与判断 |
| --- | --- | --- |
| 本机初赛 | Node 24，浏览器和模拟器 | 不需要新增云资源。调用模型仍按供应商计费 |
| 推荐的云端联调 | 以华南广州为询价候选。1 台 Linux x86_64 ECS，2 核 2 GiB、40 GiB 系统盘。1 个公网 IPv4，峰值带宽 2 Mbit/s，优先按流量 | 按需先估 8 小时，地域、规格、磁盘、公网 IP、带宽和可用区均须在[华为云价格计算器](https://www.huaweicloud.com/pricing/index.html)确认 |
| 关联云服务 | [DCS Redis](https://support.huaweicloud.com/qs-dcs/index.html) 单机基础版，优先 0.125 GB 或所选区域最小可用单机规格。优先在演示日开通 | 询价时同时核对网络、版本、认证方式、TLS 和按需价格。单机适合可丢弃缓存。服务即使断开也可使用本地练法。未配置 DCS 时不必装 Redis 服务 |
| 仅做单机展示的替代方案 | [Flexus L](https://www.huaweicloud.com/product/flexus-l.html) 2 核 2 GB、40 GB、2 Mbps、月流量 100 GB | 官方产品页列价 329.32 元/年。和 ECS 二选一，年价不能当月付报价。若连接 DCS，先核对[内网连通条件](https://support.huaweicloud.com/flexusl_faq/faq_network_0004.html)，避免额外的网络改造 |
| 域名和证书 | 优先学校授权子域名，解析到服务器。HTTPS 用 Caddy，也可用学校现有网关 | 新域名按实际报价。使用中国大陆节点公开网站前核对[备案条件](https://support.huaweicloud.com/icprb-icp/icp_01_0008.html)。若需新办备案，先确认服务器资格，短时按需方案不可直接当备案资源 |
| AI | 现有 deepseek-flash，代码只提交样例中的音符、偏差和目标音名等摘要 | 按[官方价格](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/)举例，1000 次未命中缓存的生成，每次 500 输入和 100 输出 token，空闲约 0.90 元，高峰约 1.80 元。实际以账单为准，华为云代金券不能直接当作第三方余额 |

8 小时试演总价 = 8 ×（ECS、系统盘、IP 和 DCS 每小时费用之和）+ 出网 GB × 流量单价 + 模型费 + 可能的域名及其他固定费用 − 实际可用抵扣。选择按带宽付费时改用带宽价格，避免重复计算。建议先设定 **20 元试演预算上限** 作为询价筛选条件，此金额只是预算建议。没有账号报价和抵扣结果，不能确认实际合计。不要同时购买两种主机。项目暂时没有账户、长久成绩库等需求，暂不建议购买 RDS。

## 上云操作单

1. 在 CodeArts 里打开完整源码，调用项目 Skill `shengshengman-demo`。先只读核实区域、券、有效期、账号权限和上述报价。记录估价页、工具名称与待创建清单，费用获确认后再由具有权限的华为云资源 Skill 执行创建。当前项目 Skill 负责说明和验收，不包含云账号授权或自动购买能力。
2. 先确认私网。ECS 和 DCS 尽量同 VPC，DCS 只允许应用服务器经内网访问实例的实际端口。公网入站开放 80、443，管理端口仅限管理员来源。不要开放 8787、8790 或 Redis 公网端口。主机需能访问镜像仓库、npm 和模型接口。
3. 将部署包解压到独立目录。Linux 需要 Docker Engine 和支持 `--wait` 的 Compose v2。若使用已有网关，先走 local 模式。上传前不要混入本机配置或其他项目。首次运行以下准备命令。

```sh
umask 077
test -f .env || cp cloud.env.example .env
chmod 600 .env
```

4. 在服务器本地编辑 .env。SITE_DOMAIN 仅填完整主机名。DEEPSEEK_API_KEY 使用轮换后的专用密钥，不要在聊天、源码或屏幕录制中展示。REDIS_URL 可留空，配置时按实例实际方式使用 `redis://:编码后密码@私网主机:端口` 或支持 TLS 的 `rediss://`。用户名和密码需分别进行 URL 编码。使用自签 CA 的实例需另行挂载受信 CA，勿关闭证书校验。RELEASE 每次升级使用新标签，并保留旧镜像用于回退。
5. 先启动仅本机可达的服务。脚本会运行健康检查和九个文件的哈希校验，设置 REDIS_URL 时还会进行带 60 秒过期时间的短暂写入及独立缓存读取测试。

```sh
sh deploy.sh local
docker compose -f compose.yaml ps
```

6. 已获公开授权且完成域名、备案和 DNS 检查后才执行 HTTPS 模式。首次签发需域名解析正确且网关端口可达，参见 [Caddy HTTPS 指南](https://caddyserver.com/docs/quick-starts/https)。容器内检查可能受公网回流限制，另请在外网电脑解压同一版本，执行检查命令并用浏览器复核。证书签发期间可稍后重试检查。

```sh
sh deploy.sh https
# 在有 Node 24 的外网环境，将以下网址替换成实际域名
node demo/check.mjs https://your-domain.example
```

## 验收与留证

- GET /healthz 应为 HTTP 200，包含 status=ok 和 samples=4。九个文件均须 PASS。健康检查不验证 AI 余额或 Redis。
- 实时跟唱要求 HTTPS 或 localhost。反向代理只允许本站请求麦克风。验证允许和拒绝授权、三拍倒数、停声断线、暂停恢复、离开页面释放麦克风。
- 浏览器打开节奏样例，核对第 6 音晚进 1520 毫秒。点生成建议，试听 AI 方案；切换静音后练习按钮禁用。用同一版本的完整源码运行 `node --test demo/*.test.mjs coach/deepseek.test.mjs`。
- 缓存联调先执行 `docker compose -f compose.yaml exec -T demo node demo/probe-redis.mjs`。再看同一请求的 X-Coach-Source 响应头，model 为模型生成，memory 为本机缓存，redis 为共享缓存。已有缓存时可先选尚未请求的音符。联调期间重启 demo 后对同一条目请求，核对 redis。只保存脱敏截图。
- 建议同时保存 CodeArts 调用记录、授权前报价、资源创建及私网配置、镜像标签、实际 HTTPS 地址、外网验收、停机与释放账单。不要把本地验收写成华为云实测。

## 回滚与释放

HTTPS 模式下保持同一工程名和证书卷。将 RELEASE 改回已保留的镜像标签，使用上一版部署文件和配置，执行下列前两条命令。最后一条仅在结束使用时执行。local 模式只指定 compose.yaml。

```sh
docker compose -f compose.yaml -f compose.https.yaml up -d --no-build --wait
docker compose -f compose.yaml -f compose.https.yaml exec -T demo node demo/check.mjs
# 结束演示时停止容器，保留证书数据
docker compose -f compose.yaml -f compose.https.yaml down
```

停止容器不会停止云账单。核对续费设置和保留需求后，按授权释放按需主机、DCS、公网 IP、磁盘与快照，清理旧 DNS，核对剩余费用。
