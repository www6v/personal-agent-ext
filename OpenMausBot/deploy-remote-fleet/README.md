# 远程多工作区：Docker 版 fleet

在一台 Linux 服务器上用 **Docker** 跑多个互相隔离的 OpenMausBot 工作区。每个工作区
是一个独立容器、独立数据目录、独立子域名；所有工作区共用一个边缘 Caddy 容器负责
TLS 和按子域名转发。

这是 `deploy-local-fleet`（systemd + 系统 Caddy + nftables 版）的 Docker 版本：
部署形态不同，用法和概念一致。这是**自托管 OSS 部署**，不需要 `OMB_LICENSE_KEY`。

---

## 架构

```
                    浏览器
                       │  https://<slug>.<FLEET_DOMAIN>
                       ▼
         ┌──────────────────────────────┐
         │  omb-fleet-caddy  (80/443)   │  共享边缘：TLS、按 Host 反代、/hooks/*
         │  /etc/caddy ← /etc/openmausbot/caddy
         │  /sockets    ← /var/lib/openmausbot/edge
         └──────────────┬───────────────┘
                        │ Unix socket：/sockets/<slug>/http.sock、hooks.sock
   ┌────────────────────┼────────────────────┐
   ▼                    ▼                    ▼
 omb-demo           omb-acme             omb-*
 /data → /var/lib/openmausbot/<slug>
 容器内 127.0.0.1:8799（不发布到宿主）
 自己的 /run/openmausbot ← /var/lib/openmausbot/edge/<slug>
```

每个工作区：

| 项目 | 值 |
| --- | --- |
| 容器 | `omb-<slug>`（`--restart unless-stopped`） |
| 数据 | 宿主 `/var/lib/openmausbot/<slug>` → 容器 `/data`（HOME、`.openmausbot`、引擎登录态） |
| socket | 宿主 `/var/lib/openmausbot/edge/<slug>` → 容器 `/run/openmausbot` → Caddy `/sockets/<slug>` |
| 端口 | 只在容器内监听 `127.0.0.1:8799`（及 8800 webhook），**不发布**到宿主 |
| 子域名 | `<slug>.<FLEET_DOMAIN>` |
| 环境 | `/etc/openmausbot/instances/<slug>.env`（600） |
| 站点 | `/etc/openmausbot/caddy/sites/<slug>.caddy` |
| 登录名单/额度/品牌 | `<数据目录>/.openmausbot/config.json`、`brand.json` |

共享：边缘 Caddy 容器、Docker 网络 `omb-fleet`、工作区镜像。
注册表：`/etc/openmausbot/fleet.json`（600 root）。

**为什么用 Unix socket**：OpenMausBot 把“本机回环的请求”视为 owner（这是它的登录
模型）。Caddy 在另一个容器里、经 socket 进入时，请求按“远程请求”处理，必须有已配对
会话；浏览器拿不到 owner 权限。工作区容器之间也互相不可达：彼此只监听各自的
127.0.0.1，宿主上也没有发布任何工作区端口。

---

## 前置条件

- Linux + Docker Engine 20.10+（不需要 docker compose）
- root（`docker`、`/etc/openmausbot`、系统 CA 都需要）
- 80/443 空闲（或改 `FLEET_HTTP_PORT` / `FLEET_HTTPS_PORT`）
- 磁盘 ≥ 10 GiB
- DNS：`*.<FLEET_DOMAIN>` 指向本机公网 IP
  - 默认用 `sslip.io`：`*.111-229-26-170.sslip.io` 自动解析到 `111.229.26.170`，
    不需要自己配置 DNS
  - 本机试用也可以用 `lvh.me`（`*.lvh.me` → `127.0.0.1`，只有本机浏览器能访问）

先跑预检（不需要 root）：

```bash
cd deploy-remote-fleet
./preflight.sh
```

---

## 快速开始

```bash
cd /home/wei/personal-agent-ext/OpenMausBot/deploy-remote-fleet

# 1. 生成配置并修改（至少确认 FLEET_DOMAIN、FLEET_ADMIN、FLEET_BUILD_MODE）
cp .env.example .env
chmod 600 .env
$EDITOR .env

# 2. 以 root 部署（构建/拉取镜像 + 起 Caddy + 建首个工作区）
sudo ./deploy.sh

# 3. 查看状态
sudo ./status.sh

# 4. 首次登录：生成一次性配对链接
sudo ./pair.sh demo
```

`deploy.sh` 做的事：

1. 检查 Docker、架构、依赖
2. 准备镜像（见下一节）
3. 创建目录、Docker 网络 `omb-fleet`，启动共享边缘容器 `omb-fleet-caddy`
   （挂载 `/etc/openmausbot/caddy` 与 `/var/lib/openmausbot/edge`）
4. 初始化注册表 `/etc/openmausbot/fleet.json`
5. 创建 `FLEET_WORKSPACE`（默认 `demo`）：数据目录、`config.json` 登录名单、
   实例 env、容器、Caddy 站点
6. 健康检查（容器内 `/api/health` 与 `https://<slug>.<domain>/api/health`），
   本地 CA 模式还会把 Caddy CA 装进系统信任并让工作区容器加载
   `NODE_EXTRA_CA_CERTS`

---

## 工作区镜像（`FLEET_BUILD_MODE`）

| 模式 | 说明 |
| --- | --- |
| `pull` | 直接 `docker pull $FLEET_IMAGE`（默认 `ghcr.io/milind-soni/openmausbot:latest`）。官方镜像约 3 GiB，自带 Chrome/agent-browser/bubblewrap |
| `npm` | 用本目录的 `Dockerfile.npm` 构建：`node:24-bookworm-slim` + `openmausbot@$FLEET_PACKAGE_VERSION` npm 包 + 常用 CLI 工具，约 1.4 GiB。**国内网络推荐**（可配 `FLEET_APT_MIRROR`、`FLEET_NPM_REGISTRY` 加速） |
| `source` | 用 `FLEET_SOURCE_DIR` 里的项目 `Dockerfile` 构建官方镜像；需要约 6 GiB 内存（vite 构建） |

npm 模式与 `deploy-local-fleet` 在宿主机上跑 `openmausbot` npm 包等价：

- 工作区进程以镜像里的非 root 用户 `maus` 运行（uid 1001），数据目录自动 chown；
- bots 的 **浏览器不可用**（镜像里没有 agent-browser/Chrome）；需要浏览器能力时
  用 `pull`/`source` 模式，或在 `Dockerfile.npm` 里自己 `agent-browser install`；
- `bot box: off (not-cloud)`：bots 的命令直接在工作区容器里跑（和 npm 版 fleet 一样），
  没有额外的 bubblewrap sandbox。

本次这台服务器的网络拉不动 ghcr（`pkg-containers.githubusercontent.com` 反复
TLS 超时），因此 `.env` 里用的是 `FLEET_BUILD_MODE=npm`。

---

## 配置 `.env`

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `FLEET_DOMAIN` | 空 | 工作区子域名的根域。留空时自动探测公网 IPv4，设成 `<ip>.sslip.io`（点换横线） |
| `FLEET_LOCAL_CERTS` | `1` | `1`：Caddy 本地 CA 签发证书（不依赖 ACME；客户端需信任 CA）。`0`：Let's Encrypt 公共证书（80/443 必须公网可达，且域名不能被云厂商拦截） |
| `FLEET_TRUST_CA` | `1` | 部署后把 Caddy 本地 CA 写进系统信任库 |
| `FLEET_ACME_EMAIL` | 空 | 公共证书模式（`FLEET_LOCAL_CERTS=0`）下 ACME 联系邮箱 |
| `FLEET_HTTP_PORT` / `FLEET_HTTPS_PORT` | `80` / `443` | 边缘 Caddy 对外发布的端口 |
| `FLEET_CADDY_IMAGE` | `caddy:2-alpine` | 边缘 Caddy 镜像 |
| `FLEET_BUILD_MODE` | `pull` | `pull` / `npm` / `source` |
| `FLEET_IMAGE` | `ghcr.io/milind-soni/openmausbot:latest` | 工作区镜像名（npm 模式也用它打 tag） |
| `FLEET_PACKAGE_VERSION` | `0.1.199` | npm 模式的 openmausbot 版本 |
| `FLEET_APT_MIRROR` | `mirrors.tencent.com` | npm 模式构建时的 apt 镜像 |
| `FLEET_NPM_REGISTRY` | `https://registry.npmmirror.com` | npm 模式构建时的 registry |
| `FLEET_SOURCE_DIR` | `/home/wei/OpenMausBot` | source 模式的源码目录 |
| `FLEET_ENGINES` | 空 | 打进镜像的引擎 CLI（空格分隔 npm 包，例如 `@anthropic-ai/claude-code @openai/codex`） |
| `FLEET_SHM_SIZE` | `512m` | 每个工作区容器的 `/dev/shm` |
| `FLEET_CREATE_WORKSPACE` | `1` | 部署时是否创建首个工作区 |
| `FLEET_WORKSPACE` | `demo` | 首个工作区 slug |
| `FLEET_ADMIN` | `admin@example.test` | 首个工作区管理员邮箱；逗号分隔可加多个 |
| `FLEET_MEMBERS` | 空 | 初始成员邮箱，逗号分隔 |
| `FLEET_CAP` | 空 | 每月额度（USD），写入 `config.json` 的 `budgets.monthlyUsd` |
| `FLEET_MEMORY` | 空 | 容器内存上限（`docker --memory`），例如 `2G` |
| `FLEET_BRAND_FILE` | 空 | 品牌 JSON 路径，复制为工作区数据目录的 `brand.json` |
| `FLEET_SIGNIN_SMTP_URL` / `FLEET_SIGNIN_SMTP_FROM` | 空 | 登录码 SMTP 投递（可选，写入实例 env） |
| `FLEET_LICENSE_KEY` | 空 | 可选，写入实例 env 的 `OMB_LICENSE_KEY`（OSS 不需要） |

> `FLEET_ADMIN` 只是“允许登录的邮箱”。没有 SMTP/账号服务时，用 `pair.sh` 配对登录。

---

## 脚本

| 脚本 | 作用 |
| --- | --- |
| `preflight.sh` | 部署前检查，不修改系统 |
| `deploy.sh` | 一键部署（root） |
| `create.sh <slug> <admin> [选项]` | 新建工作区（`--member` `--cap` `--memory` `--brand` `--anthropic-key-file` `--license-key`） |
| `list.sh` | 列出工作区与容器状态 |
| `status.sh` | 总览：健康、HTTPS、Caddy、CA、磁盘 |
| `logs.sh <slug> [-f]` | 查看工作区容器日志 |
| `users.sh <slug> list\|add\|remove <email> [--chat-only]` | 管理登录名单（立即生效） |
| `suspend.sh <slug>` | 暂停（停容器，保留数据/配置/域名；站点返回 503） |
| `resume.sh <slug>` | 恢复（也用于修复启动失败的工作区） |
| `delete.sh <slug> --yes [--keep-data]` | 删除工作区 |
| `set-domain.sh <domain>` | 整体换域名（保留工作区与数据，重写注册表/站点/实例 env） |
| `upgrade.sh [--dry-run]` | 按 `FLEET_BUILD_MODE` 刷新镜像并重建运行中的工作区 |
| `pair.sh <slug> [--ttl 24h] [--phone]` | 生成一次性配对链接（只打印在终端；默认有效期 3650 天，`--ttl` 可改） |
| `trust-ca.sh [--remove] [--export DIR]` | 信任/撤销/导出 Caddy 本地 CA |
| `uninstall.sh --yes [--purge-data] [--purge-image]` | 卸载 fleet |
| `claude/install.sh` | 给工作区安装 Claude Code（装进数据目录里的引擎前缀，可固定版本） |
| `claude/configure.sh` | 配置 Claude Code 认证（API key / base URL / 订阅令牌）并合并 settings.json |
| `claude/verify.sh` | 检查 Claude Code 安装、指向与认证；`--live` 实测一次请求 |
| `multi-tenant/add-tenant.sh <slug> [选项]` | 新建租户工作区（独立容器/数据/子域名），可选装好并配置该租户自己的 Claude 终结点 |
| `multi-tenant/add-user.sh add\|remove\|list <email> [--chat-only] [--tenant slug ...]` | 批量管理登录用户（一个 email 加到多个/全部工作区，立即生效） |

示例：

```bash
sudo ./create.sh acme boss@acme.com --member ops@acme.com --cap 20 --memory 2G
sudo ./users.sh acme add dev@acme.com --chat-only
sudo ./logs.sh acme -f
sudo ./suspend.sh acme
sudo ./resume.sh acme
sudo ./delete.sh acme --yes --keep-data
```

## 脚本详解（每个 shell 的作用）

所有脚本都 `source lib/common.sh`（读取同一份 `.env`、复用同一套函数），除
`preflight.sh` 外都以 root 运行（内部 `require_root` 会提示用 `sudo`）。脚本可重复
执行：目录、网络、容器、注册记录已存在的会跳过或重建，不会清掉工作区数据。

### 公共库（被 source，不单独执行）

| 文件 | 作用 |
| --- | --- |
| `lib/common.sh` | 每个入口脚本开头 `source` 它：加载/补全 `.env`（`ensure_env`、`env_get`/`env_set`）、root 检查、注册表封装（`registry`、`workspace_field`、`workspace_slugs`）、`ensure_dirs` 建目录、`write_caddyfile`/`caddy_up`/`caddy_reload` 管理共享 Caddy 容器、`write_site` 生成每个工作区的站点文件、`workspace_up` 重建工作区容器（先 `docker stop -t 30`、清掉数据目录残租约、再 `docker run`）、`wait_health`/`wait_https` 健康检查、`build_image` 按 `FLEET_BUILD_MODE` 拉取或构建镜像、`extract_caddy_ca`/`install_system_ca` 处理本地 CA |
| `lib/registry.py` | `fleet.json` 注册表的读写（`init`/`get`/`list`/`put`/`set-status`/`set-domain`/`delete`），只存 slug、域名、状态、内存，不含任何密钥 |
| `Dockerfile.npm` | `FLEET_BUILD_MODE=npm` 时由 `build_image` 使用（不是脚本，不直接执行） |

### 入口脚本

| 脚本 | 阶段 | 作用 |
| --- | --- | --- |
| `preflight.sh` | 部署前 | **只读体检，不修改系统，不需要 root**：内核/发行版/架构、Docker 与守护进程、依赖（`curl` `python3` `openssl` `ss`）、sudo 是否可用、80/443 是否被占用、`FLEET_DOMAIN` 与工作区子域的泛解析是否指向本机公网 IP、证书模式（本地 CA / 公共证书）、磁盘余量、镜像将从哪来（已有 / `docker pull` / npm 构建 / source 构建），最后列出将要创建的资源。有阻断项时以非 0 退出。 |
| `deploy.sh` | 部署 | 一键部署主流程（6 步）：①检查依赖与架构；②准备镜像——本机已有则跳过（`--pull` 强制刷新），否则按 `FLEET_BUILD_MODE` 拉取/构建，并确保 caddy 镜像存在；③建目录、`FLEET_DOMAIN` 为空时自动探测并写回 `.env`、启动共享边缘容器 `omb-fleet-caddy`（挂载站点目录与 socket 根目录）；④初始化注册表 `/etc/openmausbot/fleet.json`；⑤按 `.env` 的 `FLEET_WORKSPACE`/`FLEET_ADMIN`/`FLEET_MEMBERS`/`FLEET_CAP`/`FLEET_MEMORY` 调 `create.sh` 建首个工作区（`--no-workspace` 跳过）；⑥逐个工作区健康检查（容器内 `/api/health` 与 `https://<host>`）；本地 CA 模式下提取 Caddy CA、装进系统信任库、让工作区容器加载 `NODE_EXTRA_CA_CERTS` 并复查。最后打印工作区列表与登录提示。 |
| `create.sh <slug> <admin-email>` | 部署 / 扩容 | 新建一个工作区：注册表登记（provisioning）→ 建 `/var/lib/openmausbot/<slug>/.openmausbot` 并写种子 `config.json`（管理员、成员、`--cap` 月度额度、`--anthropic-key-file` 工作区专用 key）→ 写实例 env `/etc/openmausbot/instances/<slug>.env`（`OMB_PUBLIC_URL`、端口、可选 SMTP/license）→ `docker run omb-<slug>` 并等 240s 健康 → 写 Caddy 站点、reload、登记 running、等 HTTPS 证书就绪。 |
| `set-domain.sh <new-domain>` | 换域名 | 把整个 fleet 迁到新域名、保留所有工作区与登录态：改 `.env` 的 `FLEET_DOMAIN`、注册表 domain 与每个工作区的 host、实例 env 的 `OMB_PUBLIC_URL`，重写所有 Caddy 站点，按（新）证书模式重启 Caddy；先等新域名证书签发，再重建运行中的工作区并复查健康与 HTTPS。 |
| `list.sh` | 日常 | 只读：打印注册表里每个工作区的 slug、登记状态、域名，以及 `docker inspect` 得到的容器状态（running / healthy …）。 |
| `status.sh` | 日常 | 只读总览：每个工作区一行（登记状态、容器内 `/api/health`、HTTPS 状态码、内存上限、域名）；再列出边缘 Caddy 是否运行、证书模式、Docker 网络、本地 CA 路径/指纹/系统信任状态、镜像、数据与 socket 根目录、磁盘，最后附 Caddy 最近 8 行日志。 |
| `logs.sh <slug> [-f] [-n N]` | 排障 | `docker logs --tail N`（默认 200）工作区容器日志；`-f` 持续跟随（Ctrl-C 退出）。 |
| `users.sh <slug> list\|add\|remove <email> [--chat-only]` | 日常 | 通过 `docker exec … openmausbot access` 直接改 `config.json` 的登录名单，立即生效、不用重建容器；`--chat-only` 只给聊天与审批权限。 |
| `suspend.sh <slug>` | 日常 | 暂停工作区：`docker stop` 容器（数据、实例 env、域名全部保留），注册表置 `suspended`，站点切到暂停页并 reload Caddy（访问返回 503）。 |
| `resume.sh <slug>` | 日常 | 启动/修复工作区：`workspace_up` 重建容器（先 `docker stop -t 30`、清数据目录残租约），等健康 240s，恢复站点、reload、登记 running。启动失败的工作区修好后也用它重试。 |
| `delete.sh <slug> --yes [--keep-data]` | 日常 | 删除工作区：删容器、撤 Caddy 站点、删实例 env；默认连数据目录、socket 目录与注册记录一起删。`--keep-data` 只退役（保留数据，status=retained）。必须显式加 `--yes`。 |
| `pair.sh <slug> [--ttl 24h] [--phone [ios\|android]]` | 登录 | 在容器内执行 `openmausbot pair` 生成一次性配对链接，直接打印到终端；脚本不捕获、不落盘、不进日志。要求工作区 running 且容器内 `/api/health` 正常。 |
| `upgrade.sh [--dry-run]` | 升级 | 按 `FLEET_BUILD_MODE` 刷新镜像（pull 重新拉取；npm/source 重新构建），然后逐个重建 status=running 的工作区并复查健康与 HTTPS；工作区数据不动。`--dry-run` 只列出会做什么。 |
| `trust-ca.sh [--remove] [--export DIR]` | 证书 | 仅本地 CA 模式（`FLEET_LOCAL_CERTS=1`）有意义：提取 Caddy 根证书、装进系统信任库（`/usr/local/share/ca-certificates`）、`--export` 把 `root.crt` 复制到指定目录供客户端导入、`--remove` 撤销系统信任；同时重建运行中的工作区，让 Node 通过 `NODE_EXTRA_CA_CERTS` 加载它。公共证书模式下会直接提示没有本地 CA。 |
| `uninstall.sh --yes [--purge-data] [--purge-image] [--keep-caddy-data]` | 卸载 | 删除所有工作区容器、`omb-fleet-caddy`、`omb-fleet` 网络、Caddy 卷（默认删，`--keep-caddy-data` 保留证书）、系统 CA 信任与 `/etc/openmausbot`；默认保留工作区数据（`--purge-data` 才删），`--purge-image` 删镜像。必须显式加 `--yes`。 |

### Claude Code（`claude/`）

`claude/` 是给工作区装好、配好 Claude Code 的工具包——OpenMausBot 的 Claude 引擎
（`claudeAgent` driver）就是在工作区里启动 `claude` CLI，CLI 装在
`<数据目录>/.openmausbot/tools/npm`，登录态与设置在 `<数据目录>/.claude`。

| 脚本 | 阶段 | 作用 |
| --- | --- | --- |
| `claude/install.sh [slug ...] [--all] [--version X] [--registry URL] [--force]` | 安装 | 把 `@anthropic-ai/claude-code` 装进工作区数据目录（持久化、随备份），必要时补 `config.json` 的 `instances.claude.config.cli` 并重启 |
| `claude/configure.sh <slug\|--all> (--api-key-file F \| --oauth-token-file F \| --clear) [--base-url URL]` | 配置 | 写 `config.json` 的 `anthropic.key`/`anthropic.url`（应用注入 `ANTHROPIC_API_KEY`/`ANTHROPIC_BASE_URL`），把 `claude/settings.json` 合并进工作区，默认重启生效 |
| `claude/verify.sh [slug ...] [--all] [--live]` | 验证 | 检查 CLI 版本、应用指向的路径、认证方式与 settings；`--live` 在容器里真发一次最小请求 |

订阅用户也可以不跑脚本：在浏览器里打开工作区 → Settings → AI → Claude → Sign in，
登录态同样保存在数据目录。细节见 `claude/README.md`。

### 多租户（`multi-tenant/`）

“加用户”分三层，选错层次是最常见的问题：详见 `multi-tenant/README.md`。

| 层次 | 做法 | 隔离 |
| --- | --- | --- |
| 登录用户 | `users.sh <slug> add <email> [--chat-only]`，或 `multi-tenant/add-user.sh` 批量加 | 无（同一工作区共享 bots 与聊天） |
| 租户工作区 | `multi-tenant/add-tenant.sh <slug> [--admin ... --cap ... --claude-endpoint ...]`（内部调 `create.sh`） | 独立容器、数据、子域名 `https://<slug>.<FLEET_DOMAIN>` |
| 系统账号 | 本 Docker 版不用；需要时改用 `deploy-local-fleet` | — |

租户登录仍要过“邮件验证码或配对链接”：没有 SMTP 时用 `sudo ./pair.sh <slug>`。
每个租户的 API key 只存在自己的 `config.json`（600）。

### 部署时实际执行顺序

```
./preflight.sh                    # 1. 只读预检
sudo ./deploy.sh                  # 2. 主部署
  ├─ build_image / docker pull    #    准备工作区镜像
  ├─ ensure_dirs + caddy_up       #    目录、网络、共享 Caddy
  ├─ registry init                #    初始化 fleet.json
  ├─ create.sh demo               #    建首个工作区（内部再调 workspace_up、write_site…）
  ├─ wait_health / wait_https     #    健康检查
  └─ extract_caddy_ca …           #    仅本地 CA 模式：信任 CA 并让容器加载
sudo ./status.sh                  # 3. 复查
sudo ./pair.sh demo               # 4. 首次登录（一次性链接）
```

之后新增工作区用 `create.sh`，换域名用 `set-domain.sh`，升级用 `upgrade.sh`，日常
`list.sh` / `status.sh` / `logs.sh` / `users.sh` / `suspend.sh` / `resume.sh` /
`delete.sh`，全部读同一份 `.env` 与 `/etc/openmausbot/fleet.json`。

---

## 登录

fleet 不是“托管工作区”，默认把**本机回环请求**视为 `owner`，Caddy 经 socket 进来的
请求则要求已配对会话。所以在服务器上直接生成一次性配对链接：

```bash
sudo ./pair.sh demo
```

命令会把链接打印到你的终端，用浏览器打开即可。链接一次性，默认有效期 3650 天（约 10 年；`--ttl` 可改短）；仍然只能用一次，不要贴进聊天或工单。

- 本脚本不捕获、不写文件、不把链接放进日志；请不要把链接贴到聊天/工单里。
- `pair.sh` 只对 `running` 的工作区有效；`suspended` 先 `resume.sh`。
- 默认 3650 天依赖 `FLEET_BUILD_MODE=npm` 构建的镜像（`Dockerfile.npm` 把服务端 24 小时上限放宽到 3650 天）；用官方 `pull` 镜像时仍是 24 小时上限。
- 远程用户走“邮箱验证码”登录，需要满足其一：
  1. 服务器能访问 OpenMausBot 账号服务；
  2. 在 `.env` 配置 `FLEET_SIGNIN_SMTP_URL`（新建工作区时写入实例 env）。
- 修改 `FLEET_SIGNIN_SMTP_URL` 后，对已有工作区可手工追加到
  `/etc/openmausbot/instances/<slug>.env`，然后 `sudo ./resume.sh <slug>`（会重建容器）。

---

## 域名、HTTPS 与 CA

默认 `FLEET_LOCAL_CERTS=1`，`FLEET_DOMAIN` 留空时自动用
`<公网IP 点换横线>.sslip.io`。Caddy 用内置本地 CA 给
`<slug>.<FLEET_DOMAIN>` 签发自签证书，根证书在宿主：

```
/etc/openmausbot/caddy-local-ca.crt        # 644，供容器与客户端导入
/usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt   # 系统信任
```

客户端（浏览器/手机）第一次访问需要信任这个 CA：

```bash
sudo ./trust-ca.sh --export ./      # 导出 openmausbot-fleet-local-ca.crt，发到客户端安装
```

- Firefox 用独立证书库，需要在设置中手动导入同一文件。
- 撤销系统信任：`sudo ./trust-ca.sh --remove`（工作区里的副本保留）。
- 工作区里的 Node 通过 `NODE_EXTRA_CA_CERTS` 读同一个 CA，所以工作区访问自己的
  `https://<slug>.<domain>` 会显示 `Reach ✓`（`./status.sh` 可确认）。

**关于公共证书**：这台服务器上用动态域名（`sslip.io` / `nip.io`）申请
Let's Encrypt 证书会失败——80 端口和 TLS-ALPN 会被云厂商/运营商拦截
（返回 `dnspod.qcloud.com/static/webblock.html` 或连接重置）。换成自己的真实域名
（例如 `buytoken.chat`）后，TLS-ALPN-01 能正常通过，Caddy 自动拿到 Let's Encrypt
证书，浏览器无需导入任何 CA：

```bash
FLEET_DOMAIN=buytoken.chat
FLEET_LOCAL_CERTS=0
FLEET_TRUST_CA=0
FLEET_ACME_EMAIL=fleet@buytoken.chat
```

已经部署过的 fleet 不需要重装，用 `sudo ./set-domain.sh buytoken.chat` 换域名即可
（注册表、实例 env、Caddy 站点、容器都会一起更新，数据不丢）。证书到期前 Caddy
会自动续期（续期走的也是 443 的 TLS-ALPN）。

如果 443 从公网不可达，就保持 `FLEET_LOCAL_CERTS=1`（自签 + 信任 CA），或改用
hosts 文件：客户端加 `111.229.26.170 demo.omb.lan`，`.env` 里 `FLEET_DOMAIN=omb.lan`
重跑 `deploy.sh`（本地 CA 照样可用）。

---

## 隔离与安全边界

- **容器隔离**：每个工作区一个容器，自己的 `/data`、自己的 `/run/openmausbot`。
- **网络隔离**：工作区容器不发布任何端口；只在容器内监听 `127.0.0.1:8799`。
  工作区之间、bots 与宿主其它服务之间都没有可直连的 API。
- **入口唯一**：只有边缘 Caddy 发布的 80/443 对外；`/hooks/*` 走同一工作区的
  `hooks.sock`。
- **认证边界**：经 socket 进入的请求一律按远程请求处理（需要已配对会话），
  不会因为“来自本机”获得 owner 权限。
- **密钥**：每个工作区的 `config.json` 与实例 env 是 600；`fleet.json` 是 600 root。
  脚本不读取、不回显模型密钥（`--anthropic-key-file` 只写进 `config.json`）。
- **root**：管理命令需要 root；工作区进程在容器里以非 root 的 `maus`（uid 1001）运行。

不要：

- 把工作区端口 `-p` 发布到公网；
- 在公网直接暴露 8799/8800；
- 用 `--purge-data` 前不备份。

---

## 运维

升级：

```bash
sudo ./upgrade.sh            # 按 FLEET_BUILD_MODE 刷新镜像并重建运行中的工作区
sudo ./upgrade.sh --dry-run  # 只看会做什么
```

备份（按工作区，先停再打包）：

```bash
sudo ./suspend.sh demo
sudo tar -C /var/lib/openmausbot -czf demo-$(date +%F).tgz demo
sudo ./resume.sh demo
```

注意 `config.json` 含密钥，备份文件要按密钥对待。

日志：

```bash
sudo ./logs.sh demo -n 200
sudo docker logs omb-fleet-caddy --tail 100
```

注册表：

```bash
sudo ./list.sh
sudo cat /etc/openmausbot/fleet.json   # 600，含 slug/host/状态，不含密钥
```

### 数据目录租约

OpenMausBot 在 `<数据目录>/.openmausbot/openmausbot-server.lease` 里记录“谁在用这个
数据目录”。正常停止（SIGTERM）会释放租约；如果进程被 SIGKILL（`docker rm -f`、
宿主掉电、OOM），下一次启动会报 `DataDirLeaseError`。本目录的脚本在重建容器前会
**先 `docker stop -t 30` 再删除容器，并清掉这个数据目录上的残租约**（数据目录只挂给
这一个容器，所以残留一定是旧的），`resume.sh` / `upgrade.sh` / `trust-ca.sh` 都走
同一条路径。

---

## 故障排查

**拉不动 ghcr 镜像**
国内到 `pkg-containers.githubusercontent.com` 经常超时。用
`FLEET_BUILD_MODE=npm`（本目录 `Dockerfile.npm`，1.4 GiB，配 npmmirror），或换成可用的
ghcr 镜像代理后设 `FLEET_BUILD_MODE=pull` + `FLEET_IMAGE`。

**工作区启动失败**
```bash
sudo ./logs.sh demo -n 100
sudo docker inspect --format '{{.State.Health.Status}}' omb-demo
```
常见原因：数据目录属主不对（应为 1001:1001，脚本会自动 chown）、
`DataDirLeaseError`（见上一节，`resume.sh` 会清残租约）、`sites/*.caddy` 写错。

**HTTPS 打不开 / 证书错误**
```bash
sudo ./status.sh
curl -k --resolve demo.<domain>:443:127.0.0.1 https://demo.<domain>/api/health
sudo docker logs omb-fleet-caddy --tail 50
```
本地 CA 模式要信任 CA；公共证书模式确认 80/443 从公网可达、域名未被拦截。

**502 / 空白页**
Caddy 站点在 `/etc/openmausbot/caddy/sites/<slug>.caddy`，应反代到
`unix//sockets/<slug>/http.sock`。确认容器里 socket 存在：

```bash
sudo docker exec omb-demo ls -l /run/openmausbot
```

**登录收不到验证码**
fleet 默认没有 SMTP。用 `sudo ./pair.sh <slug>` 配对，或配置 `FLEET_SIGNIN_SMTP_URL`。

**想彻底重来**
```bash
sudo ./uninstall.sh --yes --purge-data --purge-image
```

---

## 与 `deploy-local-fleet` 的区别

| | `deploy-local-fleet` | `deploy-remote-fleet`（本目录） |
| --- | --- | --- |
| 形态 | 单机多工作区（每客户一个） | 单机多工作区（每客户一个容器） |
| 运行方式 | systemd 模板单元 | Docker 容器 + 共享 Caddy 容器 |
| 隔离 | OS 账号 + nftables 回环围栏 | 容器 + 独立 socket 目录 |
| 入口 | 系统 Caddy → `127.0.0.1:<port>` | Caddy 容器 → `unix` socket |
| 端口 | 每个工作区 8810、8820… | 不占宿主端口 |
| 登录 | 邮箱验证码 / 本机配对 | 邮箱验证码 / 本机配对（`docker exec`） |
| 许可证 | 不需要（OSS） | 不需要（OSS） |

docker 版**不提供** `openmausbot fleet agent`（Settings → Installations 那种
“工作区管理其他工作区”的能力）——它依赖 root 的 systemd 服务；需要时用本目录
的脚本管理，或改用 `deploy-local-fleet`。