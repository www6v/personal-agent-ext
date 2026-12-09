# OpenMausBot 本地部署（deploy-local）

把 OpenMausBot 服务端部署在**本机**：一条命令拉起 OpenMausBot + Caddy，数据、引擎登录和密钥全部落在
Docker 数据卷里，重启/更新不丢。适合在自己电脑、家庭服务器或一台闲置 Linux 机器上长期运行。

- 上游项目：OpenMausBot（`OpenMausBot-main/`，版本 0.1.199，Apache-2.0）
- 部署形态：官方自托管镜像 `ghcr.io/milind-soni/openmausbot:latest` + 本目录构建层（预装引擎 CLI）
- 对外入口：`http://127.0.0.1:8080`（Caddy），服务器真实端口 8799 不暴露到宿主机
- 数据位置：Docker 卷 `omb-local_data` → 容器内 `/data/.openmausbot`

```
浏览器 / 桌面端 / 手机
        │  http://127.0.0.1:8080（或局域网地址）
        ▼
   ┌─────────┐   Unix socket    ┌──────────────────────────┐
   │  Caddy  │ ───────────────▶ │ omb 容器                  │
   │  :80    │  /run/openmausbot│  服务器 127.0.0.1:8799    │
   └─────────┘                  │  bot box（bwrap+socat）   │
        ▲                       │  Chrome / agent-browser   │
        │ 宿主端口               │  claude / codex CLI       │
   ${OMB_BIND_ADDRESS}:${OMB_HTTP_PORT}                      │
                                └──────────┬───────────────┘
                                           │
                                   卷 omb-local_data:/data
                                   （聊天、记忆、登录态、密钥）
```

Caddy 与服务器**不共享网络命名空间**，只通过 tmpfs 卷里的两个 Unix socket
（`http.sock`、`hooks.sock`）通信；因此宿主机上只有 Caddy 映射的那一个端口，
服务器自身的 8799 端口不会被直连（loopback trust 的边界得以保留）。

---

## 1. 前置条件

| 依赖 | 要求 | 检查 |
|---|---|---|
| Docker | Engine 或 Desktop，Linux 容器 | `docker info` |
| Docker Compose | v2 插件（`docker compose`） | `docker compose version` |
| 网络 | 首次构建需访问 ghcr.io 与 npm registry | — |
| 磁盘 | 约 2–3 GB（镜像 + 数据卷） | `df -h` |
| 内存 | 建议 ≥ 4 GB（浏览器/引擎同时跑时 ≥ 8 GB） | `free -g` |

Linux 上当前用户需在 `docker` 组（或使用 rootless Docker）。本机已验证：
Docker 29.9.1 / Compose v2 / x86_64。

## 2. 快速开始

```bash
cd deploy-local
./deploy.sh                 # 构建 + 启动 + 健康检查
./pair.sh                   # 生成一次性配对链接
```

把 `./pair.sh` 打印的链接粘贴到 MausBot 桌面端 **＋ → 连接另一台电脑**，
或手机扫码。第一次没有配对链接也没关系：`./pair.sh` 随时可以重新生成。

在本机（Ubuntu 24.04 / x86_64，Docker 29.9.1）已完整跑通一遍：

```text
omb-local-omb-1    Up (healthy)
omb-local-caddy-1  Up   127.0.0.1:18080->80
GET /api/health    200 {"app":"openmausbot"}
claude 2.1.337 / codex-cli 0.174.0（容器内）
```

宿主机 8080 若已被别的服务占用，把 `.env` 的 `OMB_HTTP_PORT` 与
`OMB_PUBLIC_URL` 一起改掉（本例用了 18080）再 `./deploy.sh` 即可。

如果 Docker 无法从 registry 拉取镜像（典型症状：`deploy.sh` 卡在
`failed to copy … read: connection reset by peer`），先走代理拉取，再部署：

```bash
export HTTPS_PROXY=http://127.0.0.1:7897   # 你的代理地址；没有代理会强制 IPv4
./pull-image.sh                            # 基础镜像（.env 的 OMB_BASE_IMAGE）
./pull-image.sh caddy:2                    # 边缘代理（Docker Hub 也行）
./deploy.sh                                # 全部走本地镜像，不再访问 registry
```

其实 `deploy.sh` 已经会检查：镜像不在本地且设置了 `HTTPS_PROXY` 时自动调
`pull-image.sh`，所以上面两步可以省略。`pull-image.sh` 只依赖 `curl` 与
`python3`，支持 ghcr.io 和 Docker Hub 的任意镜像地址，按
`OMB_PULL_PLATFORM`（默认 `linux/amd64`）选择平台，归档留在 `.pull/`。

另外，如果代理地址是宿主机回环（`127.0.0.1`/`localhost`），构建容器里访问不到它，
`deploy.sh` 会在构建阶段自动忽略这些代理变量（容器本身可直连 npm registry）。

想先看看会启动什么，不实际执行：

```bash
docker compose config
```

## 3. 脚本一览

| 脚本 | 作用 |
|---|---|
| `deploy.sh` | 构建镜像、启动、等待健康检查、打印访问信息。`--no-build` 跳过构建 |
| `start.sh` / `stop.sh` / `restart.sh` | 启停与重启（保留数据） |
| `status.sh` | 容器状态、健康检查、地址与数据卷位置 |
| `logs.sh [omb\|caddy] [行数]` | 跟随日志，默认 `omb` 最近 100 行 |
| `pair.sh [--phone]` | 在容器内执行 `openmausbot pair`，输出链接/二维码 |
| `engine.sh <命令> …` | 在容器内执行任意命令，最常用于登录引擎：`./engine.sh claude` |
| `pull-image.sh [--force] [镜像]` | 受限网络备用：经 `$HTTPS_PROXY`（或强制 IPv4）拉取指定/基础镜像并 `docker load` |
| `update.sh` | 拉新基础镜像 → 重建 → 重启 → 健康检查 |
| `backup.sh` | 停服务、打包数据卷到 `./backups/`、再恢复运行 |
| `uninstall.sh [--purge]` | 删容器；`--purge` 连数据卷一起删（需输入 `DELETE` 确认） |
| `service-install.sh` | 安装为 systemd **用户**服务，开机自启 |
| `service-uninstall.sh` | 移除该服务（不动容器与数据） |

所有脚本共用 `lib/common.sh`：读取 `.env`、定位 compose 项目、健康检查。
`deploy.sh` 在缺少 `.env` 时会自动从 `.env.example` 复制一份。

## 4. 配置（`.env`）

全部可留空，默认值见 `.env.example`。常用项：

```bash
# 换端口
OMB_HTTP_PORT=8080

# 局域网访问（仅限可信网络！）
OMB_BIND_ADDRESS=0.0.0.0
OMB_PUBLIC_URL=http://192.168.1.20:8080

# 固定基础镜像版本，避免跟随 latest
OMB_BASE_IMAGE=ghcr.io/milind-soni/openmausbot:v0.1.199

# 不预装引擎，之后在「设置 → AI → Providers」里安装
ENGINES=
```

改完 `.env` 后重跑 `./deploy.sh`（大多数变量只需 `./restart.sh`，
但构建参数 `ENGINES`、`OMB_BASE_IMAGE` 必须重新构建）。

### 端口与地址

| 变量 | 默认 | 说明 |
|---|---|---|
| `OMB_HTTP_PORT` | `8080` | 宿主机端口，Caddy 对外 |
| `OMB_BIND_ADDRESS` | `127.0.0.1` | 只绑回环；局域网改 `0.0.0.0` 或具体网卡地址 |
| `OMB_PUBLIC_URL` | `http://localhost:8080` | 配对链接使用的地址 |
| `OMB_SERVER_NAME` | `omb-local` | 客户端设备列表里显示的名字 |

服务器内部端口固定为 8799（HTTP）与 8800（webhook），仅存在于容器网络/Unix socket。

## 5. 引擎

镜像构建时默认装入两个引擎 CLI：

- `@anthropic-ai/claude-code` → `claude`
- `@openai/codex` → `codex`

登录在容器内完成，登录态写入数据卷，重建容器不丢：

```bash
./engine.sh claude          # 按提示用浏览器/一次性代码登录
./engine.sh codex login     # Codex 设备码登录
```

其他引擎（Grok Build、Kimi、OpenCode、MiniMax、pi、任意 ACP agent、OpenAI 兼容
端点）可以在 **设置 → AI → Providers** 里安装或添加，不必重建镜像。固定版本：

```bash
ENGINES="@anthropic-ai/claude-code@2.1.0 @openai/codex@0.50.0"
```

## 6. 从别的设备访问

### 局域网

```bash
# .env
OMB_BIND_ADDRESS=0.0.0.0
OMB_PUBLIC_URL=http://192.168.1.20:8080
```

重跑 `./deploy.sh`，然后 `./pair.sh` 得到的链接即可在局域网内使用。
桌面端接受私有网段的明文 `http://`，并会提示「私有网络，未加密」。

### Tailscale（推荐的家庭/远程方式）

1. 宿主机与客户端都加入同一 tailnet；
2. 用 Tailscale Serve 把 `https://<机器>.<tailnet>.ts.net` 转发到 `http://127.0.0.1:8080`；
3. `.env` 设置：

```bash
OMB_PUBLIC_URL=https://<机器>.<tailnet>.ts.net
OMB_HTTPS_HOST=<机器>.<tailnet>.ts.net
```

`OMB_BIND_ADDRESS` 保持 `127.0.0.1`。Caddy 会拒绝「设置了 `OMB_HTTPS_HOST`
但绑定非回环地址且没写 `OMB_TRUSTED_PROXY_CIDRS`」的配置，避免明网请求冒充 HTTPS。

### 自己的域名 + 前置反向代理

在 cloudflared / nginx / 另一台机器的 Caddy 上终止 TLS，转发到本机 `8080`，
`.env` 设置 `OMB_HTTPS_HOST` 与 `OMB_TRUSTED_PROXY_CIDRS`（终止器的地址段），
`OMB_PUBLIC_URL` 设为公开 HTTPS 地址。细节见上游 `docs/self-hosting.md`。

> 不要把 8799 直接映射到宿主机或公网：服务器把 loopback 上的程序视为机器主人，
> 真正的外部入口必须经过 Caddy/配对流程。

## 7. 数据、备份与升级

- 数据卷：`omb-local_data`（`docker volume inspect` 可看挂载点）。
  内含 `~/.openmausbot` 的等价内容：`config.json`、`runtime.db`、`memory/`、
  引擎登录、技能与聊天记录。
- 备份：

```bash
./backup.sh        # → backups/omb-data-YYYYMMDD-HHMMSS.tar.gz
```

  脚本会先停 `omb` 再打包（避免复制运行中的 SQLite），完成后自动恢复。
- 恢复（离线进行）：`./stop.sh`，把归档解到卷挂载点，再 `./start.sh`。
- 升级：`./update.sh`。要可回滚，请在 `.env` 固定 `OMB_BASE_IMAGE` 版本号，
  升级即改版本号；镜像 ID 会打印出来供参考。
- 迁移：`OMB_DATA_EXTERNAL=true OMB_DATA_VOLUME=<旧卷名>` 可直接复用已有数据卷。

## 8. 开机自启

compose 已设置 `restart: unless-stopped`，Docker 守护进程启动后容器自动回来。
若希望由 systemd 管理（并确保 compose 项目按本目录启动）：

```bash
./service-install.sh
systemctl --user status omb-local
# 未登录也运行：
sudo loginctl enable-linger "$USER"
```

## 9. 排障

| 现象 | 处理 |
|---|---|
| `deploy.sh` 构建失败 | 先 `docker compose build` 看完整输出；确认能访问 ghcr.io 与 registry.npmjs.org |
| 卡在 `connection reset by peer`（拉镜像） | 走第 2 节的 `./pull-image.sh`；或给 Docker 守护进程配置代理 |
| 健康检查超时 | `./logs.sh omb 200`；常见原因是端口被占用或基础镜像与宿主架构不符 |
| 端口被占用（如 8080 已有服务） | 同时改 `OMB_HTTP_PORT` 与 `OMB_PUBLIC_URL`，再 `./deploy.sh` |
| 配对链接打不开 | 检查 `OMB_PUBLIC_URL` 是否与客户端实际访问地址一致 |
| 局域网仍连不上 | `OMB_BIND_ADDRESS` 是否改了；宿主机防火墙是否放行该端口 |
| 引擎显示未登录 | `./engine.sh claude` / `./engine.sh codex login`；登录态在卷里 |
| bot box 不可用 | 日志出现 `bot box: off (userns-refused)`：内核/AppArmor 禁止容器内创建用户命名空间（Ubuntu 24.04 的 `kernel.apparmor_restrict_unprivileged_userns=1` 是常见原因）。bot 仍可运行，但沙箱隔离减弱；在单人自托管下可接受。要有沙箱需 root 调整该 sysctl 或改用上游 `deploy/install.sh` 的原生安装 |
| 想看服务器自检 | `./engine.sh openmausbot doctor` |

## 10. 安全边界（务必阅读）

- 默认只绑定 `127.0.0.1`。改成 `0.0.0.0` 等于把服务暴露给整个局域网，
  只应在可信网络中使用。
- 服务器把「本机程序」视为机器主人；不要绕过 Caddy 直接发布 8799/8800。
- 容器内的 bot 默认在 bubblewrap 沙箱里运行（私有 HOME、出网代理）；
  若宿主禁止用户命名空间，服务器会降级为「bot 与服务器同容器运行」并在日志中
  说明（本机即如此，见第 9 节）。无论哪种情况，**能执行命令的 bot 仍按你授予的
  审批级别行事**。默认 Full access 适用于
  单人自托管；多人共用时把默认级别调成 Ask（托管工作区默认如此）。
- 数据卷里有引擎凭据与 API key：`backup.sh` 产出的归档等同敏感文件，注意保管。
- 许可证 / Relay / 签名邮件等可选能力见 `.env.example` 与上游 `docs/self-hosting.md`。

## 11. 不用 Docker 的方式（备选）

机器上已有 Node 24 时，可以直接跑 npm 包（数据在 `~/.openmausbot`，不经过本目录）：

```bash
npx openmausbot@0.1.199 setup
npx openmausbot@0.1.199 serve --lan
```

或用官方安装脚本生成 systemd 服务：

```bash
npx openmausbot@0.1.199 service install --lan
```

源码方式（需要 pnpm，启动的是 `OpenMausBot-main` 的当前代码）：

```bash
cd ../OpenMausBot-main && pnpm install
OMB_DATA_DIR="$HOME/.openmausbot" OMB_PORT=8799 node --experimental-strip-types server/index.ts
```

Docker 方式的优势是：Chrome、bubblewrap、socat、引擎 CLI 一次装好，
宿主只需 Docker；备选方式则需要自行满足这些依赖（例如 `socat` 缺失时
bot box 不可用）。

## 12. 目录内容

```
deploy-local/
├── docker-compose.yml      # omb + caddy 两个服务，数据卷与 socket 卷
├── Dockerfile              # 在官方镜像上追加引擎 CLI（构建参数 ENGINES）
├── Caddyfile               # 边缘代理：Unix socket 反代 + HTTPS 语义判定
├── .env.example            # 全部可配置项与默认值
├── pull-image.sh           # 受限网络的镜像拉取（lib/pull-image.py）
├── deploy.sh … uninstall.sh# 运维脚本（见第 3 节）
├── lib/common.sh           # 共用函数：.env 读取、compose、健康检查
├── systemd/
│   └── omb-local.service.in# 用户服务模板
└── backups/                # backup.sh 的输出（首次备份时创建）
```
