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
| `pair.sh <slug> [--ttl 24h] [--phone]` | 生成一次性配对链接（只打印在终端） |
| `trust-ca.sh [--remove] [--export DIR]` | 信任/撤销/导出 Caddy 本地 CA |
| `uninstall.sh --yes [--purge-data] [--purge-image]` | 卸载 fleet |

示例：

```bash
sudo ./create.sh acme boss@acme.com --member ops@acme.com --cap 20 --memory 2G
sudo ./users.sh acme add dev@acme.com --chat-only
sudo ./logs.sh acme -f
sudo ./suspend.sh acme
sudo ./resume.sh acme
sudo ./delete.sh acme --yes --keep-data
```

---

## 登录

fleet 不是“托管工作区”，默认把**本机回环请求**视为 `owner`，Caddy 经 socket 进来的
请求则要求已配对会话。所以在服务器上直接生成一次性配对链接：

```bash
sudo ./pair.sh demo
```

命令会把链接打印到你的终端，用浏览器打开即可。链接一次性、默认短时有效。

- 本脚本不捕获、不写文件、不把链接放进日志；请不要把链接贴到聊天/工单里。
- `pair.sh` 只对 `running` 的工作区有效；`suspended` 先 `resume.sh`。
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