# OpenMausBot 托管工作区本地部署（deploy-local-hosted）

把 OpenMausBot 以**托管工作区（hosted workspace）**形态跑在本机：

- 服务器启用 `OMB_ADMIN_*`，身份不再由本机配对码决定，而是由外部身份服务签发；
- 本目录自带一个**最小可用的本地身份门户（identity portal）**，实现 handoff v1；
- Caddy 提供 HTTPS，浏览器、workspace 回调、portal 都在同一个 `https://localhost:18443` 上；
- **所有部署内容**（compose、Dockerfile、Caddyfile、portal、证书、数据、脚本、备份）都在本目录内。

> 与 `../deploy-local` 的区别：那边是自托管 OSS（`http://127.0.0.1:8080`、配对码登录）；
> 这边是 hosted 模式（`https://localhost:18443`、门户登录、loopback 只当 service）。
> 两套目录互不影响，可以并存，但不要同时占用同一端口。

---

## 0. 先读：许可证是硬前提

托管工作区需要**版权方签发的、包含 `admin` entitlement 的 `OMB_LICENSE_KEY`**。

- 没有 key 时，服务本身能启动，`GET /api/health` 返回 200，但 `GET /api/health/hosted`
  返回 **503**，所有 hosted 登录路由返回 `Workspace sign-in is unavailable.`；
- key 只在**启动时读一次**（`OMB_LICENSE_KEY` 环境变量），换 key 必须重建容器；
- 官方镜像只信任内置的两把 Ed25519 公钥，**自己生成的 key 无法通过验证**；
- 本目录**不修改** `LICENSE_PUBLIC_KEYS`，也不绕过校验。需要 key 请按
  `OpenMausBot-main/enterprise/LICENSE` 联系版权方，或购买随 Server plan 提供的许可证。

拿到 key 后：

```bash
./set-license.sh          # 交互粘贴（不回显），自动重建并复查
# 或
./set-license.sh /path/to/key.txt
```

`./status.sh` 会显示 `/api/health/hosted` 的状态；200 才代表托管登录真正可用。

---

## 1. 架构

```
                    浏览器
                      │ https://localhost:18443
                      ▼
        ┌─────────────────────────────────────────────┐
        │  omb 容器的网络命名空间（Caddy/portal 共享） │
        │                                             │
        │   Caddy :18443 ──/connect,/api/handoff/*────▶ portal :3000
        │        │                                    （身份门户）
        │        └──其他────────────────────────────▶ omb :8799
        │                                             │
        │   omb 回调 https://localhost:18443/api/handoff/*
        │        └──▶ 同一命名空间内的 Caddy ──▶ portal
        └─────────────────────────────────────────────┘
                      │
               ./data:/data（bind mount）
```

关键点：

- `portal` 和 `caddy` 使用 `network_mode: service:omb`，与 omb 共享网络命名空间；
  portal 直接复用 omb 镜像里的 Node，不需要额外构建或拉取 Node 镜像；
  因此 omb 服务端 `fetch("https://localhost:18443/...")` 与浏览器访问的是同一个入口，
  不需要 `host.docker.internal`，也不依赖容器 DNS；
- Caddy 只把 `/connect`、`/api/handoff/*`、`/people`、`/healthz` 交给 portal，
  其余全部交给 omb；
- `/api/auth/hosted/start` 和 `/api/auth/hosted/callback` 属于 workspace，走 omb；
- omb 通过 `NODE_EXTRA_CA_CERTS=/certs/ca.crt` 信任本地 CA，才能完成回程 HTTPS 请求；
- 宿主端口只发布在 `${OMB_BIND_ADDRESS}:${OMB_HOSTED_HTTPS_PORT}`，默认 `127.0.0.1:18443`。

### 登录流程（handoff v1）

1. 浏览器打开 `https://localhost:18443/`；
2. workspace 302 到 `https://localhost:18443/connect?workspace=local&state=…&challenge=…`；
3. portal 要求输入 `PORTAL_PASSWORD`、邮箱和角色（`admin` / `member`）；
4. portal 302 回 `https://localhost:18443/api/auth/hosted/callback?state=…&code=…`；
5. workspace 服务端 `POST /api/handoff/consume` 兑换 `{email, role, grant}`；
6. 之后每个已认证请求（另加 10 秒节拍）都会 `POST /api/handoff/check` 复核。

portal 的 `code` 一次性、5 分钟过期；`grant` 为 43 字符 base64url，仅保存在 portal 进程内存里，
重启 portal 会让现有会话在下一次复核时失效（重新登录即可）。

---

## 2. 前置条件

| 依赖 | 要求 |
|---|---|
| Docker | Engine 或 Desktop，Linux 容器 |
| Docker Compose | v2 插件（`docker compose`） |
| OpenSSL | 生成/查看本地证书（`gen-certs.sh`、`status.sh`） |
| curl | 健康检查与 portal 自检 |
| python3 | 仅 `set-license.sh` / `verify-portal.sh` 需要 |
| 磁盘 | 约 2–3 GB（镜像 + 数据） |

Linux 上当前用户需在 `docker` 组，或使用 rootless Docker。

## 3. 快速开始

```bash
cd deploy-local-hosted
cp .env.example .env
# 至少修改 .env 里的 PORTAL_PASSWORD
./deploy.sh
```

首次构建会安装引擎 CLI，可能几分钟。启动后：

```bash
./status.sh               # 容器、健康、edition、hosted 就绪状态
./verify-portal.sh        # 可选：自检 /connect → consume → check
```

浏览器打开 `https://localhost:18443/`。证书是本地 CA 自签的，首次会有告警：

```bash
./trust-ca.sh             # Debian/Ubuntu：把 CA 装进系统信任库
```

Chrome/Firefox 可能仍需在浏览器设置里单独导入 `certs/ca.crt`。

如果已经有可用的 `OMB_LICENSE_KEY`，在第一次 `./deploy.sh` 之前写入 `.env`，
或在部署后运行 `./set-license.sh`。

## 4. 配置（`.env`）

| 变量 | 默认 | 说明 |
|---|---|---|
| `COMPOSE_PROJECT_NAME` | `omb-hosted` | compose 项目名 |
| `OMB_HOSTED_HTTPS_PORT` | `18443` | 宿主机 HTTPS 端口 |
| `OMB_BIND_ADDRESS` | `127.0.0.1` | 只绑回环；局域网访问改 `0.0.0.0`（同时信任 CA） |
| `OMB_SERVER_NAME` | `omb-hosted` | 客户端设备列表显示名 |
| `OMB_ADMIN_WORKSPACE` | `local` | 必须匹配 `^[a-z][a-z0-9-]{1,30}$` |
| `OMB_ADMIN_MEMBERSHIP` | `portal` | `portal` 允许门户会话跳过本地邮箱 allow-list |
| `OMB_LICENSE_KEY` | 空 | 含 `admin` entitlement 的许可证 |
| `PORTAL_PASSWORD` | `change-me-local` | portal 登录密码，**必须修改** |
| `PORTAL_DEFAULT_EMAIL` | `admin@example.test` | 表单预填邮箱 |
| `OMB_BASE_IMAGE` | `ghcr.io/milind-soni/openmausbot:latest` | 建议固定版本 |
| `ENGINES` | `@anthropic-ai/claude-code @openai/codex` | 构建时装入的引擎 CLI |
| `CADDY_IMAGE` | `caddy:2` | 边缘代理镜像 |

改端口时**只改** `OMB_HOSTED_HTTPS_PORT`：`OMB_PUBLIC_URL`、`OMB_ADMIN_URL` 和
`WORKSPACE_ORIGIN` 都由它派生，不需要手写。

## 5. 脚本一览

| 脚本 | 作用 |
|---|---|
| `deploy.sh [--no-build] [--timeout N]` | 生成证书、构建、启动、等待健康、打印状态 |
| `start.sh` / `stop.sh` / `restart.sh` | 启停与重启（保留数据） |
| `status.sh` | 容器、`/api/health`、`/api/edition`、`/api/health/hosted`、portal、证书到期 |
| `logs.sh [omb\|portal\|caddy] [行数]` | 跟随日志，默认 omb 最近 100 行 |
| `gen-certs.sh` | 生成本地 CA + `localhost` 证书（已存在则跳过） |
| `trust-ca.sh` | 把本地 CA 装进系统信任库（Debian/Ubuntu） |
| `set-license.sh [文件]` | 安全写入 `OMB_LICENSE_KEY`，强制重建并复查 hosted 状态 |
| `verify-portal.sh` | 自检 handoff v1；不输出 code/grant/密码 |
| `engine.sh <命令>` | 在 omb 容器内执行命令，如 `./engine.sh claude` |
| `pair.sh` | 说明 hosted 模式下配对码已关闭 |
| `update.sh` | 拉新基础镜像、重建、重启 |
| `backup.sh` | 停服务、打包 `./data` 到 `./backups/`、恢复运行 |
| `uninstall.sh [--purge]` | 删容器；`--purge` 连数据/证书/备份一起删（输入 `DELETE`） |

## 6. 数据、备份与升级

- 数据目录：`./data`（bind mount 到容器 `/data`，内部是 `/data/.openmausbot`）。
  包含聊天、记忆、引擎登录态、密钥；`data-init` 会把属主调成 `1001:1001`。
- 备份：

```bash
./backup.sh    # → backups/omb-hosted-data-YYYYMMDD-HHMMSS.tar.gz
```

  归档含引擎凭据和 API key，按敏感文件保管。
- 恢复（离线）：`./stop.sh`，把归档解到 `./data`，再 `./start.sh`。
- 升级：`./update.sh`。要可回滚，请固定 `.env` 里的 `OMB_BASE_IMAGE` 版本号。

## 7. 安全边界

- 默认只绑 `127.0.0.1`。改成 `0.0.0.0` 会把门户暴露给整个网络；portal 只有一个共享密码，
  没有速率限制之外的防爆破能力，**不要直接暴露到公网**。需要远程访问时，用 Tailscale /
  SSH 隧道 / 前置反向代理，并把 `OMB_PUBLIC_URL` 换成真实 HTTPS origin。
- 托管模式下 loopback 不再是 owner，而是 `service`：健康检查、bot 列表、发消息可以，
  **管理操作仍需要门户会话**。紧急本地恢复可用 `OMB_LOOPBACK_TRUST=owner` 重启，
  但会削弱 hosted 边界，恢复后应改回。
- portal 的 `PORTAL_PASSWORD` 是唯一登录门槛；修改后运行 `./restart.sh`。
- `OMB_LICENSE_KEY` 只存在 `.env`（`chmod 600`）和容器环境里；`set-license.sh` 不回显。
- `./certs/ca.key` 是本地 CA 私钥，泄露后可签发被 omb 信任的 `localhost` 证书；不要外传。
- 本部署面向**本机验证/开发**。生产 hosted 工作区应使用真实域名证书、持久化的身份服务
  （不是内存 portal）和正式的许可证。

## 8. 排障

| 现象 | 处理 |
|---|---|
| `/api/health` 200，但 `/api/health/hosted` 503 | 没有有效 `admin` 许可证，或 key 未通过官方公钥验证；`./logs.sh omb 200` 看 `enterprise` 日志 |
| 浏览器证书告警 | `./trust-ca.sh`；或在浏览器里导入 `certs/ca.crt` |
| `/connect` 返回 404 | 请求没有经过 Caddy，或 Caddy 配置未加载；`./logs.sh caddy` |
| 登录后回到登录页 | portal 重启导致 grant 失效，或 `PORTAL_PASSWORD`/邮箱不匹配；重新登录 |
| 用 `127.0.0.1:18443` 打开报错/Host 不匹配 | hosted 的公开 origin 是 `https://localhost:18443`，请统一使用 `localhost`（不要混用 `127.0.0.1`） |
| `verify-portal.sh` 报 `consume 期望 200` | portal 没起、`PORTAL_WORKSPACE` 与 workspace 不一致，或密码为空 |
| 端口被占用 | 改 `.env` 的 `OMB_HOSTED_HTTPS_PORT`，`./deploy.sh` |
| omb 回调 portal 失败 | 检查 `certs/ca.crt` 是否存在、`NODE_EXTRA_CA_CERTS` 是否挂载；`./logs.sh omb` |
| 构建卡在 npm | 首次安装引擎较慢；受限网络可参考 `../deploy-local/README.md` 的代理说明 |

## 9. 目录内容

```
deploy-local-hosted/
├── docker-compose.yml       # data-init + omb + portal + caddy
├── Dockerfile               # 官方镜像 + 引擎 CLI（构建参数 ENGINES）
├── Caddyfile                # 同一 origin 上分流 workspace / portal
├── portal/
│   └── server.mjs           # 零依赖 identity portal（handoff v1，复用 omb 镜像的 Node）
├── .env.example             # 配置模板
├── gen-certs.sh … uninstall.sh
├── lib/common.sh            # .env 读取、compose、健康检查
├── certs/                   # 本地 CA、leaf、fullchain（运行时生成）
├── data/                    # OpenMausBot 数据（运行时生成）
├── caddy/{data,config}/     # Caddy 状态
└── backups/                 # backup.sh 输出
```

## 10. 与 `../deploy-local` 的对应关系

| 项目 | deploy-local（OSS） | deploy-local-hosted（hosted） |
|---|---|---|
| 入口 | `http://127.0.0.1:8080` | `https://localhost:18443` |
| 认证 | 配对码 / 邮件 allow-list | 外部 portal handoff v1 |
| loopback | owner | service |
| 数据 | 命名卷 `omb-local_data` | 本目录 `./data` |
| 许可证 | 可选 | 必需（`admin`） |
| `/pair` | 可用 | 关闭 |

两套部署可以同时运行（端口不同），但 hosted 部署会创建自己的 compose 项目 `omb-hosted`。
