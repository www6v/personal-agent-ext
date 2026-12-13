# 单机多工作区：fleet

在一台 Linux 服务器上跑多个互相隔离的 OpenMausBot 工作区。每个工作区是一个独立
OS 账号、独立端口、独立数据目录和独立子域名，共用一套 Node/Caddy/nftables。

这是**自托管 OSS 部署**：使用 `openmausbot` 公共 npm 包，不需要
`OMB_LICENSE_KEY`。需要“托管工作区”的账号/计费门户时，请用
`../deploy-local-hosted`（那条路线才需要版权方签发的许可证）。

---

## 架构

```
                    浏览器
                       │  https://<slug>.<domain>
                       ▼
              ┌─────────────────┐
              │  Caddy (80/443) │   系统服务，读取 /etc/caddy/omb.d/*.caddy
              └────────┬────────┘
                       │ 127.0.0.1:<port>  /hooks/* -> <port+1>
       ┌───────────────┼────────────────┐
       ▼               ▼                ▼
 openmausbot@demo  openmausbot@acme  openmausbot@...
   omb-demo          omb-acme          omb-*
   127.0.0.1:8810    127.0.0.1:8820    127.0.0.1:88x0
   /var/lib/...      /var/lib/...      /var/lib/...
       └───────────────┴────────────────┘
                       │
              nftables 回环隔离（openmausbot-fence.service）：
              每个工作区只能访问自己的端口，不能访问兄弟工作区
```

每个工作区：

| 项目 | 值 |
| --- | --- |
| 系统账号 | `omb-<slug>`（`--system`，shell 为 `nologin`） |
| home | `/var/lib/openmausbot/<slug>` |
| 数据 | `/var/lib/openmausbot/<slug>/.openmausbot` |
| 端口 | 从 `8810` 起，每个工作区 +10；webhook = 端口 +1 |
| 子域名 | `<slug>.<FLEET_DOMAIN>` |
| 单元 | `openmausbot@<slug>.service`（systemd 模板） |
| 环境 | `/etc/openmausbot/instances/<slug>.env`（600） |
| 品牌 | 每个工作区自己的 `brand.json` / 管理员名单 |

共享：Node、`openmausbot` npm 包、引擎 CLI、Caddy、nftables。
注册表：`/etc/openmausbot/fleet.json`（600）。
审计：`/var/log/openmausbot/fleet.jsonl`。

---

## 前置条件

- Linux + systemd（Ubuntu 24.04 已验证；Debian 系应可用）
- x86_64 或 aarch64
- root（`useradd`、`/etc/systemd`、`/etc/caddy`、`nft`、`systemctl` 都需要）
- 80/443 空闲；工作区端口（默认从 8810 起）空闲
- 磁盘 ≥ 2 GiB（Node + npm 包 + 引擎约 1 GiB）
- DNS：`*.<FLEET_DOMAIN>` 指向本机
  - 本机试用可用 `lvh.me`：`*.lvh.me` 自动解析到 `127.0.0.1`
  - `lvh.me` 只适合“只在本机浏览器访问”；其他设备需要真实域名和 DNS

先跑预检（不需要 root）：

```bash
cd deploy-local-fleet
./preflight.sh
```

它会检查系统、依赖、sudo、端口、DNS、磁盘和 Node，只报告不改动。

---

## 快速开始

```bash
cd /home/wangwei/wei/workspacePy/personal-agent/personal-agent-ext/OpenMausBot/deploy-local-fleet

# 1. 生成配置并修改（至少确认 FLEET_DOMAIN、FLEET_ADMIN）
cp .env.example .env
chmod 600 .env
$EDITOR .env

# 2. 以 root 部署（会安装 Caddy/nftables/Node，几分钟）
sudo ./deploy.sh

# 3. 查看状态
sudo ./status.sh

# 4. 首次登录：生成一次性配对链接
sudo ./pair.sh demo
```

`deploy.sh` 做的事：

1. `apt-get install caddy nftables ca-certificates curl xz-utils tar python3 jq iproute2`
2. 准备 Node 24 到 `/opt/openmausbot/node`（优先复制本机同版本发行版，否则从
   nodejs.org 下载并校验 SHA256）
3. 把 npm 全局前缀固定为 `/usr/local`，安装 `openmausbot@<版本>`（以及可选的引擎 CLI）
4. 配置系统 Caddy：全局 `local_certs`（本地 TLS）+ `import /etc/caddy/omb.d/*.caddy`
5. `openmausbot fleet init --domain <domain> --yes`
6. 创建 `FLEET_WORKSPACE`（默认 `demo`），管理员为 `FLEET_ADMIN`
7. 回环 + HTTPS 健康检查；把 Caddy 本地 CA 加入系统信任，并给工作区 Node 配置 `NODE_EXTRA_CA_CERTS`

部署完成后：

```bash
sudo ./list.sh
sudo ./status.sh
```

---

## 配置 `.env`

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `FLEET_DOMAIN` | `lvh.me` | 工作区子域名的根域。必须是有 TLD 的 FQDN，不能是 `localhost` |
| `FLEET_LOCAL_CERTS` | `1` | `1` 让 Caddy 用本地 CA 签发证书（本地/内网用）；公网请设 `0` 并确保 80/443 可达 |
| `FLEET_TRUST_CA` | `1` | 部署后把 Caddy 本地 CA 写入系统信任库 |
| `FLEET_NODE_VERSION` | `24.21.0` | 需要下载 Node 时使用的版本 |
| `FLEET_NODE_DIR` | `/opt/openmausbot/node` | fleet 专用 Node 安装目录（不能放在 `/home` 或 `/root`，单元有 `ProtectHome=yes`） |
| `FLEET_NODE_BIN` | 空 | 已有一个不在 home 下的 Node 24 时可直接指定 |
| `FLEET_NODE_SOURCE` | 空 | 本机 Node 发行版目录（含 `bin/node`、`lib/node_modules/npm`） |
| `FLEET_PACKAGE_VERSION` | `0.1.199` | `openmausbot` npm 版本；`latest` 表示最新 |
| `FLEET_ENGINES` | `@anthropic-ai/claude-code @openai/codex` | 装到 `/usr/local/bin` 的引擎 CLI；留空跳过 |
| `FLEET_ENGINES_REQUIRED` | `0` | `1` 时引擎安装失败会中止部署 |
| `FLEET_CREATE_WORKSPACE` | `1` | 部署时是否创建首个工作区 |
| `FLEET_WORKSPACE` | `demo` | 首个工作区 slug |
| `FLEET_ADMIN` | `admin@example.test` | 首个工作区管理员邮箱；逗号分隔可加多个。**请改成真实邮箱** |
| `FLEET_MEMBERS` | 空 | 初始成员邮箱，逗号/空格分隔 |
| `FLEET_CAP` | 空 | 每个工作区的并发/额度上限（传给 `fleet create --cap`） |
| `FLEET_MEMORY` | 空 | systemd `MemoryMax`，例如 `2G` |
| `FLEET_BRAND_FILE` | 空 | 品牌 JSON 路径（传给 `fleet create --brand`） |
| `FLEET_OPERATOR` | 空 | 允许通过 Settings → Installations 管理 fleet 的 Unix 用户（可选） |
| `FLEET_SIGNIN_SMTP_URL` | 空 | 工作区登录码 SMTP 投递地址（可选，写入实例 env） |
| `FLEET_SIGNIN_SMTP_FROM` | 空 | 登录码发件人 |

> `FLEET_ADMIN` 只是“允许登录的邮箱”。没有 SMTP/账号服务时，用 `pair.sh` 配对登录。

---

## 脚本

| 脚本 | 作用 |
| --- | --- |
| `preflight.sh` | 部署前检查，不修改系统 |
| `deploy.sh` | 一键部署（root） |
| `fleet.sh` | 直接透传 `openmausbot fleet ...`（root） |
| `create.sh <slug> <admin> [args]` | 新建工作区 |
| `list.sh` | 列出工作区与运行状态 |
| `status.sh` | 总览：健康、Caddy、fence、CA、磁盘 |
| `logs.sh <slug> [-f]` | 查看工作区日志 |
| `users.sh <slug> add\|remove <email>` | 管理成员 |
| `suspend.sh <slug>` | 暂停（停服务，保留数据/账号/端口） |
| `resume.sh <slug>` | 恢复 |
| `delete.sh <slug> --yes [--keep-data]` | 删除工作区 |
| `upgrade.sh` | 升级 npm 包并重启运行中的工作区 |
| `pair.sh <slug>` | 生成一次性配对链接（只打印在终端） |
| `use-local-claude.sh [slug] [--bots]` | 让工作区 Claude Code 走本机已有端点（cc-switch 等），不用登录 |
| `trust-ca.sh [--remove]` | 信任/撤销 Caddy 本地 CA |
| `uninstall.sh --yes [...]` | 卸载 fleet |

示例：

```bash
sudo ./create.sh acme boss@acme.com --member ops@acme.com --cap 20 --memory 2G
sudo ./users.sh acme add dev@acme.com --chat-only
sudo ./logs.sh acme -f
sudo ./suspend.sh acme
sudo ./resume.sh acme
sudo ./delete.sh acme --yes --keep-data
```

`create.sh` 的额外参数直接传给 `openmausbot fleet create`：

```
--member EMAIL        初始成员（可重复）
--cap N               额度/并发上限
--memory 2G           systemd MemoryMax
--brand brand.json    品牌配置
--chat-only           成员只聊天
--anthropic-key-file  工作区专用 Anthropic key
--license-key         可选，写入实例 env 的 OMB_LICENSE_KEY
```

---

## 登录

fleet 不是“托管工作区”，默认把**本机回环请求**视为 `owner`，所以可以在服务器上
直接生成一次性配对链接：

```bash
sudo ./pair.sh demo
```

命令会把链接打印到你的终端，用浏览器打开即可。链接一次性、默认短时有效。

- 本脚本不捕获、不写文件、不把链接放进日志；请不要把链接贴到聊天/工单里。
- `pair.sh` 只对 `running` 的工作区有效；`suspended` 先 `resume.sh`。
- 远程用户走“邮箱验证码”登录，需要满足其一：
  1. 服务器能访问 OpenMausBot 账号服务；
  2. 在 `.env` 配置 `FLEET_SIGNIN_SMTP_URL`（部署时会写入该工作区的实例 env）。
- 修改 `FLEET_SIGNIN_SMTP_URL` 后重跑 `sudo ./deploy.sh`，或手工追加到
  `/etc/openmausbot/instances/<slug>.env` 后 `systemctl restart openmausbot@<slug>`。

---

## 使用本机 Claude Code（cc-switch 等）

如果这台机器上的 Claude Code 已经通过 **cc-switch** 之类的工具配好了
`ANTHROPIC_BASE_URL`，工作区不用再 `claude auth login`，直接把端点告诉它即可：

```bash
sudo ./use-local-claude.sh demo              # 只配置端点并重启
sudo ./use-local-claude.sh demo --bots       # 顺便把机器人切到 claude-opus-5
sudo ./use-local-claude.sh demo --url http://127.0.0.1:15721 --bots --model claude-sonnet-5
```

脚本做三件事：

1. 从执行 `sudo` 的用户的 `~/.claude/settings.json` 的 `.env.ANTHROPIC_BASE_URL`
   读取端点（读不到则用 `http://127.0.0.1:15721`），并用工作区账号试连一次；
2. 把 `ANTHROPIC_BASE_URL` 和占位符 `ANTHROPIC_AUTH_TOKEN=local-proxy` 写入
   `/etc/openmausbot/instances/<slug>.env` 并重启服务；
3. `--bots` 时调用本机 API，把仍在用其他引擎的机器人改成 `claude`。

为什么是复制端点而不是指向用户的配置目录：

- 单元里有 `ProtectHome=yes`，`omb-<slug>` 读不到 `/home/<user>`；
- Claude Code 只有在 `ANTHROPIC_AUTH_TOKEN` 非空时才认为已登录
  （`claude auth status` 才会返回 `loggedIn: true`）。cc-switch 的本地代理不校验
  这个 token，所以用占位符即可；如果换成了会校验鉴权的服务，把真实 token
  填进 `ANTHROPIC_AUTH_TOKEN`。
- 隔离用 nftables 只拦工作区自己的回环端口（8810/8811），回环上的其他服务
  （如 `127.0.0.1:15721`）不受影响。

验证：

```bash
sudo -u omb-demo env HOME=/var/lib/openmausbot/demo PATH=/usr/local/bin:/usr/bin:/bin \
  ANTHROPIC_BASE_URL=http://127.0.0.1:15721 ANTHROPIC_AUTH_TOKEN=local-proxy \
  claude auth status
# engine-status.json 里 claude 的 snapshot.authenticated 应为 true
sudo cat /var/lib/openmausbot/demo/.openmausbot/providers/engine-status.json
```

注意：端点由本机用户态的进程提供（cc-switch 退出就没了）。长期运行请让它常驻，
或者换成可达的远程端点。

---

## 本地 HTTPS 与 CA

默认 `FLEET_LOCAL_CERTS=1`：Caddy 用内置本地 CA 给 `<slug>.lvh.me` 签发证书。
根证书：

```
/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt
```

`deploy.sh` / `trust-ca.sh` 会把它复制到
`/usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt` 并执行
`update-ca-certificates`，让 `curl` 和系统浏览器信任它。

工作区里的 Node **不读系统信任库**，所以还会额外做两件事：

- 把 CA 复制到 `/etc/openmausbot/caddy-local-ca.crt`（644，工作区账号可读）；
- 写入 systemd drop-in
  `/etc/systemd/system/openmausbot@.service.d/10-local-ca.conf`，设置
  `NODE_EXTRA_CA_CERTS=/etc/openmausbot/caddy-local-ca.crt`。

没有这一步时，工作区访问自己的 `https://<slug>.<domain>` 会在启动日志里报
`Reach ✗ ... UNABLE_TO_GET_ISSUER_CERT_LOCALLY`。`deploy.sh` 和
`trust-ca.sh` 写入配置后会重启正在运行的工作区；新建的工作区自动继承。
`./status.sh` 里的 “Node CA” 一行可确认状态。

- Firefox 可能使用独立证书库，需要在设置中手动导入同一文件。
- 撤销：`sudo ./trust-ca.sh --remove`（只撤销系统信任；工作区 Node 的
  CA 副本会保留，避免工作区访问自身时再次失败）
- 这只影响“本机信任”。别的机器访问 `lvh.me` 仍需自己的 hosts 或真实 DNS。

公网部署建议：

```bash
FLEET_DOMAIN=example.com
FLEET_LOCAL_CERTS=0
FLEET_TRUST_CA=0
```

并确保 80/443 可达、`*.example.com` 指向服务器。Caddy 会自动申请公网证书。

---

## 隔离与安全边界

- **账号隔离**：每个工作区一个 `omb-<slug>` 系统账号，`nologin`。
- **文件隔离**：unit 使用 `ProtectSystem=strict`、`ProtectHome=yes`、
  `ReadWritePaths=/var/lib/openmausbot/<slug>`，只能写自己的 home。
- **端口隔离**：`openmausbot-fence.service` 用 nftables 丢弃跨工作区的回环访问：
  目标端口属于兄弟工作区且源 uid 不是该工作区/Caddy/root 时拒绝。
- **进程边界**：unit 有 `NoNewPrivileges=yes`、`PrivateTmp=yes`。
- **密钥**：每个工作区的 `config.json` 与实例 env 是 600，归 `omb-<slug>` 所有；
  `fleet.json` 是 600 root。脚本不读取、不回显模型密钥。
- **Caddy**：只反代到 `127.0.0.1:<port>`；`/hooks/*` 走独立 webhook 端口。
- **root**：`fleet` 管理命令需要 root；日常运行的工作区不是 root。

不要：

- 把 Node 放在 `/home`/`/root`（unit 的 `ProtectHome=yes` 读不到）；
- 把 `FLEET_DOMAIN` 设为 `localhost`（CLI 会拒绝）；
- 在公网直接暴露 8810+ 端口（只应通过 Caddy）；
- 用 `--purge-data` 前不备份。

---

## 运维

升级：

```bash
sudo ./upgrade.sh
```

它执行 `npm install -g openmausbot@latest` 并重启所有运行中的工作区。fleet 的 npm
全局前缀已固定为 `/usr/local`，所以升级后单元仍能找到
`/usr/local/lib/node_modules/openmausbot/cli.js`。

备份（按工作区）：

```bash
sudo systemctl stop openmausbot@demo
sudo tar -C /var/lib/openmausbot -czf demo-$(date +%F).tgz demo
sudo systemctl start openmausbot@demo
```

注意 `config.json` 含密钥，备份文件要按密钥对待。

日志：

```bash
sudo ./logs.sh demo -n 200
sudo journalctl -u caddy -n 100
sudo journalctl -u openmausbot-fence -n 50
```

端口/注册表：

```bash
sudo ./list.sh
sudo cat /etc/openmausbot/fleet.json   # 600，含端口/主机/状态，不含密钥
```

---

## 故障排查

**`deploy.sh` 提示需要 root**
用 `sudo ./deploy.sh`。本机 `sudo` 需要密码时，在终端里输入；脚本不会绕过 sudo。

**工作区启动失败**
```bash
sudo ./logs.sh demo -n 100
systemctl status openmausbot@demo.service
```
常见原因：Node 在 home 下（`ProtectHome`）、端口被占、`config.json` 权限/属主不对。

**HTTPS 打不开 / 证书错误**
```bash
sudo ./status.sh
curl -k https://demo.lvh.me/api/health
sudo journalctl -u caddy -n 50
```
确认 `FLEET_LOCAL_CERTS` 与 CA 信任；本机 `lvh.me` 应解析到 `127.0.0.1`。

**回环健康但 HTTPS 502**
Caddy 站点文件在 `/etc/caddy/omb.d/<slug>.caddy`，应反代到
`127.0.0.1:<port>`。`caddy validate --config /etc/caddy/Caddyfile` 后
`systemctl reload caddy`。

**登录收不到验证码**
fleet 默认没有 SMTP。用 `sudo ./pair.sh <slug>` 配对，或配置
`FLEET_SIGNIN_SMTP_URL`。

**想彻底重来**
```bash
sudo ./uninstall.sh --yes --purge --purge-data --purge-package
```
再加 `--purge-node` 删除 `/opt/openmausbot/node`。`--purge-data` 不可恢复。

---

## 与 `deploy-local-hosted` 的区别

| | `deploy-local-fleet` | `deploy-local-hosted` |
| --- | --- | --- |
| 形态 | 单机多工作区（每客户一个） | 单个托管工作区 |
| 运行方式 | systemd + 系统 Caddy | Docker Compose |
| 隔离 | OS 账号 + nftables | 容器 + 独立 portal |
| 登录 | 邮箱验证码 / 本机配对 | identity portal（handoff v1） |
| 许可证 | 不需要（OSS） | 需要 admin entitlement 的 `OMB_LICENSE_KEY` |
| 适合 | 自用、小规模多租户、内网 | 演示托管账号/计费/门户契约 |

fleet 不会替代 hosted 的账号、计费和 entitlement 校验；它只是把多个 OSS 工作区
安全地放在一台机器上。
