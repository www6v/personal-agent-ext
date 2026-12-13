# 从自托管 OSS 到 Team Cloud / 托管工作区：部署方式与接口关系

> 分析对象：`OpenMausBot-main`（`package.json` 版本 0.1.199）
> 分析日期：2026-12-09
> 配套文档：[登录与多租户实现分析](login-and-multi-tenancy.md)
> 关注问题：**现在本地跑的是哪种形态？Team Cloud 和托管工作区怎么部署？它们是 cloud 端的外部接口吗？**

---

## 目录

- [0. 结论速览](#0-结论速览)
- [1. 概念澄清：运行模式，不是"cloud 端的两个接口"](#1-概念澄清运行模式不是cloud-端的两个接口)
- [2. 部署成 Team Cloud](#2-部署成-team-cloud)
- [3. 部署成托管工作区](#3-部署成托管工作区)
- [4. 如果目标只是"自托管多租户"：fleet](#4-如果目标只是自托管多租户fleet)
- [5. 按档位订阅收费该选哪种形态](#5-按档位订阅收费该选哪种形态)
- [6. 关键源码与文档索引](#6-关键源码与文档索引)
- [7. 一句话总结](#7-一句话总结)

---

## 0. 结论速览

**当前 `deploy-local` 是自托管 OSS 形态。** 证据：

- `deploy-local/docker-compose.yml:19-30` 只注入 `OMB_PORT`、`OMB_WEBHOOK_PORT`、两个 Unix socket、`OMB_SERVER_NAME`、`OMB_PUBLIC_URL`、`OMB_PHONE_RELAY` 和空的 `OMB_LICENSE_KEY`；没有任何 `OMB_CLOUD_*` 或 `OMB_ADMIN_*`；
- 运行中的 `GET /api/health/hosted` 返回 **503**，说明托管工作区就绪条件不成立；
- 镜像虽然打包了企业层代码，但没有许可证，`edition` 仍是 `oss`。

**Team Cloud 和托管工作区不是"云端提供的两个 API"**，而是同一个服务器程序的两种托管运行模式：

| 形态 | 跑在哪 | 身份权威 | 本仓库提供什么 |
|---|---|---|---|
| **Team Cloud** | 云厂商为每个团队 provision 的专属机器（`cloud-home` 镜像） | `openmaus-cloud` Admin：邀请、角色、签发配对、下发策略 | 机器侧实现（`OMB_CLOUD_ROLE=team`） |
| **托管工作区** | **你自己的服务器**（普通镜像即可） | 你指定的外部身份服务/门户，实现 handoff v1 契约 | 工作区侧适配器，**不含**控制台 |

```mermaid
flowchart LR
  subgraph team["Team Cloud（云厂商 provision）"]
    ADM["openmaus-cloud Admin<br/>团队 / 成员 / 角色 / 策略"]
    M["Team 机器<br/>OMB_CLOUD_ROLE=team"]
  end
  subgraph hosted["托管工作区（自己的服务器）"]
    IDP["外部身份服务<br/>/connect · handoff/consume · handoff/check"]
    W["工作区服务器<br/>OMB_ADMIN_URL + OMB_ADMIN_WORKSPACE"]
    B["浏览器 / 成员"]
  end
  ADM -->|"签名请求：pairing / health / power / box / member-left"| M
  M -->|"签名请求：team-member / team-policy"| ADM
  B -->|"/api/auth/hosted/start"| W
  W -->|"302 到 /connect?workspace&state&challenge"| IDP
  IDP -->|"回调 callback?state&code"| W
  W -->|"POST /api/handoff/consume 与 check"| IDP
```

两者的共同点：**机器/工作区只做执行和本地隔离，"谁是成员、什么角色"由外部权威回答**。控制面不在这个仓库里（`docs/verification/hosted-workspaces.md` 开头即说明："This repository ships the workspace-side protocol adapter, not a hosted administration console."）。

---

## 1. 概念澄清：运行模式，不是"cloud 端的两个接口"

`server/cloud-home.ts:20` 定义了 Cloud 模式的四个开关：

```ts
export const CLOUD_HOME_KEYS = [
  "OMB_CLOUD_ROLE",
  "OMB_CLOUD_MACHINE_ID",
  "OMB_CLOUD_ADMIN_URL",
  "OMB_CLOUD_BOOTSTRAP_SECRET",
] as const;
```

任意一个出现就进入 Cloud 模式，然后**四个全部必填**，格式错误会在开始服务前退出（`server/cloud-home.ts:89-105`）。托管工作区同理：`server/enterprise.ts:116-127` 里 `OMB_ADMIN_URL` / `OMB_ADMIN_WORKSPACE` / `OMB_ADMIN_MEMBERSHIP` 任意一个出现就进入 hosted 模式，配置不完整则**拒绝远程访问**，绝不回退到配对码或邮件登录。

所以准确的回答是：

- **它们是服务器端的运行模式**（同一套 `dist-server` 代码，不同的启动契约）；
- **cloud 侧是它们依赖的外部身份权威**，双方通过有签名的 HTTP 契约通信；
- **仓库只实现被管理端**：Team Cloud 的机器侧、托管工作区的工作区侧；Admin/门户需要 `openmaus-cloud` 或自建服务。

### 1.1 两条链路的接口方向

**Team Cloud**（`server/cloud-team-roster.ts:16,65`、`server/cloud-team-policy.ts:27,236`、`docs/cloud-pro.md:1701`）：

| 方向 | 端点 | 认证 |
|---|---|---|
| Admin → 机器 | `POST /api/cloud/pairing`、`GET /api/cloud/health`、`/api/cloud/power`、`/api/cloud/box`、`POST /api/cloud/team/member-left`、`POST /api/cloud/team/policy-changed` | `x-omb-cloud-signature: v1=<HMAC-SHA256>`，覆盖 `v1\ntimestamp\nnonce\nmethod\ntarget\nbodyHash`；时钟偏差 300 秒，nonce 重放窗口 10 分钟 |
| 机器 → Admin | `POST {OMB_CLOUD_ADMIN_URL}/api/cloud/machines/team-member`（名册复核） | `omb-team-roster-v1\n<machineId>\n<timestamp>\n<nonce>\n<bodyHash>` |
| 机器 → Admin | `POST {OMB_CLOUD_ADMIN_URL}/api/cloud/machines/team-policy`（策略拉取） | `omb-team-policy-v1\n<machineId>\n<timestamp>\n<nonce>\n<bodyHash>` |

**托管工作区**（`enterprise/server/workspace-access.ts:10-15,59-72,122-143`）：

| 步骤 | 端点 | 说明 |
|---|---|---|
| 1. 发起 | 浏览器 → 工作区 `GET /api/auth/hosted/start` | 生成 `state` + 32 字节 `verifier`，写 `__Host-…_handoff = state.verifier`，302 到 `{OMB_ADMIN_URL}/connect?workspace=&state=&challenge=sha256(verifier)` |
| 2. 回跳 | 身份服务 → 工作区 `GET /api/auth/hosted/callback?state=&code=` | 校验 state、cookie、code；**先消费本地 state 再**发起回程请求 |
| 3. 兑换 | 工作区 → 身份服务 `POST /api/handoff/consume` | 请求 `{workspace, code, verifier, contractVersion: 1}`；响应 `{contractVersion: 1, email, role, grant}` |
| 4. 复核 | 工作区 → 身份服务 `POST /api/handoff/check` | 每个已认证远程请求都检查，另有 10 秒复核节拍；请求 `{workspace, grant, contractVersion: 1}` |

`grant` 是工作区绑定的高熵字符串；`role` 只接受 `admin` / `member`（`admin` → `admin+client`，`member` → `client`）。契约版本不匹配返回 **409 `HOSTED_CONTRACT_MISMATCH`**，不重试、不降级；身份服务不可用返回 **503**，保留会话但关闭流，不把故障当作永久移除（`server/hosted-contract.ts:1-12`）。

---

## 2. 部署成 Team Cloud

### 2.1 前提：先有 Admin

Team Cloud 是**云产品的一部分**，不是本地 compose 的一个开关。`docs/team-cloud.md:4` 写明：Admin（`openmaus-cloud`）"makes it, invites people and signs each person's pairing"。具体地：

- Admin 创建团队和专属机器，provisioner 生成 `OMB_CLOUD_MACHINE_ID` 与 `OMB_CLOUD_BOOTSTRAP_SECRET`；
- 每个成员收到 Admin 签名的配对请求，body 额外带：
  ```json
  { "team": { "id": "<team id>", "name": "Acme" },
    "member": { "email": "mira@example.com", "role": "owner | admin | member" } }
  ```
  没有 `member` 会被拒绝（`member_required`）；My Cloud 上出现 team claim 会被拒绝（`not_a_team`）（`docs/team-cloud.md:475-499`）；
- 成员被移除时，Admin 调用机器上的 `POST /api/cloud/team/member-left`，机器立刻结束该成员的所有会话并删除只属于他的数据（`docs/team-cloud.md:505` 起）。

**没有 Admin，机器自己铸的配对码无法产生 Team 会话**——Team 会话必须携带 Admin 签名的 `member` claim。

### 2.2 镜像与部署位置

使用 **`cloud-home` 目标**构建的镜像，而不是 `deploy-local` 现在的默认 server 镜像：

```bash
docker build --target cloud-home -t omb-cloud-home .
```

该阶段自带（`Dockerfile:185-236`）：

- root supervisor + `cloud-home-start.js`：把 `/data` 交给 `maus` 用户、锁定卷、绑定机器（`.omb-cloud-home.json`）、启动服务器（`127.0.0.1:8799`）和 Caddy（`:8080`）；
- 密钥通过继承的 pipe（`OMB_CLOUD_SECRETS_FD`）交给服务器，不进入子进程环境；
- `/app` 必须是 root 所有且不可被 `maus` 修改，否则拒绝启动；
- `EXPOSE 8080`，`VOLUME ["/data"]`。

Fly 上 Admin 通过 Machines API 创建；手工部署参照 `deploy/fly/fly.toml`（`internal_port = 8080`、强制 HTTPS、不自动停机、卷 `omb_home` 挂 `/data`）。也可以在自己的 VPS 上用 Docker 跑，但**必须有 HTTPS 入口**。

### 2.3 环境变量

| 变量 | 值 / 约束 | 必填 |
|---|---|---|
| `OMB_CLOUD_ROLE` | `team` | 是 |
| `OMB_CLOUD_MACHINE_ID` | Admin 的 machine id；`^[A-Za-z0-9][A-Za-z0-9_-]{2,127}$` | 是 |
| `OMB_CLOUD_ADMIN_URL` | 精确 `https://` origin，无路径 | 是 |
| `OMB_CLOUD_BOOTSTRAP_SECRET` | 43–128 位 base64url（≥256-bit） | 是 |
| `OMB_PUBLIC_URL` | 机器自己的精确 `https://` origin | 是 |
| `OMB_CLOUD_TEAM_ID` | Admin 的团队 id；`^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$` | 是 |
| `OMB_CLOUD_TEAM_NAME` | 1–80 字符，显示为团队名 | 是 |
| `OMB_CLOUD_TEAM_LANGUAGE` | 可选，如 `de`、`pt-br`；非法值忽略而不是拒绝 | 否 |
| `OMB_CLOUD_LEGACY_ORIGINS` | 可选，迁移前用过的精确 https origin，最多 8 个 | 否 |

约束（`server/cloud-home.ts:89-125`、`docs/team-cloud.md:287-297`）：

- **不能**同时设置 `OMB_ADMIN_URL` / `OMB_ADMIN_WORKSPACE` / `OMB_ADMIN_MEMBERSHIP`；
- 桌面端（`OMB_DESKTOP_PARENT=1`）不能跑 Cloud 角色；
- 必须 HTTPS 前置：所有请求带 `X-Forwarded-*`，loopback 永远不会被当作 owner；
- `/data` 是唯一可写卷；一个卷同时只能被一台机器持有；
- 服务器启动时把 bootstrap secret 从自己的环境里移除，引擎和工具都看不到它。

### 2.4 启动后发生什么

- 配对：只有 Admin 用 bootstrap secret 签名的 `POST /api/cloud/pairing` 能开配对窗口；浏览器交接码 TTL ≤ 120 秒，普通配对码 ≤ 600 秒；
- 名册：机器每 5 分钟把活跃成员地址发给 Admin 复核（`TEAM_ROSTER_MAX = 50`）；Admin 返回角色就续，返回 `null` 就撤销会话；Admin 不可达时**不撤销**，会话在自己的 1 小时上限到期；
- 策略：启动时、每 5 分钟、以及 Admin 签名 nudge `POST /api/cloud/team/policy-changed` 时拉取 `team-policy.json`；策略只能**收紧**，未知字段拒绝，最后一次有效策略保留；`requireFreshPolicy` 下 15 分钟未确认则拒绝新 turn；
- 角色：`owner` / `admin` → `admin+client`，`member` → `client`；会话最长 1 小时（`TEAM_SESSION_MAX_MS`）。

### 2.5 只设环境变量、不接 Admin 会怎样？

服务器能通过格式校验并启动，但：

- 没有人能配对（没有 Admin 签名的 `member` claim）；
- 名册复核和策略拉取失败，成员会话无法续期；
- 管理面（health/power/box）也依赖 Admin 签名。

所以它**技术上可启动，实际上不可用**。Team Cloud 的部署主体是 Admin 的 provisioner，机器侧只需要正确接收那几个环境变量。

---

## 3. 部署成托管工作区

这条路可以完全自托管，但需要三样东西：**企业层 + `admin` entitlement、外部身份服务、工作区环境变量**。

### 3.1 企业层与许可证

官方镜像已经打包了 `dist-server/enterprise/`（`scripts/bundle-server.mjs:188-204`），但企业功能需要许可证激活：

```bash
OMB_LICENSE_KEY=omb1.<claims>.<signature>
```

托管工作区**只读 `OMB_LICENSE_KEY` 环境变量，并且在启动时读一次**：`licensePlace()` 对托管工作区返回 `none`（`server/license-source.ts:30-38`），`server/index.ts:14708-14709` 因此传入空 options，不启用 `license.key` 文件，也没有定时重读。更换 key 必须重启。

许可证本身：

- 格式是 `omb1.<base64url JSON claims>.<Ed25519 signature>`；claims 明文可见——`customer`、`features`、`issued`、`expires`（`null` 为永久），可选 `seats`、`plan`、`sub`、`server`、`iat`（`enterprise/server/license.ts:36-63`）；
- 签名由版权方的 Ed25519 私钥生成，公钥硬编码在 `enterprise/server/license.ts:21-25`（手工签发的企业 key；2026-12 起还有 Cloud Admin 签发的 Server plan key）；验证完全离线，不联网、不 phone home；
- 官方构建只信任这两把公钥，**自己生成的 key 无法通过验证**。要让自签 key 生效，只能把公钥加进 `LICENSE_PUBLIC_KEYS` 再重新构建——那是自行修改的构建，不是官方发行版。

`admin` entitlement 解锁 "Settings → Installations and optional hosted sign-in adapter"（`enterprise/FEATURES`）。没有它，`createWorkspaceAccess()` 返回 `null`，所有 hosted 路由返回 503 `Workspace sign-in is unavailable.`（`server/enterprise.ts:135-137`、`server/index.ts:12230`）。许可证过期后有 14 天宽限期（`LICENSE_GRACE_DAYS`）；过期后 `/api/health/hosted` 立即撤销就绪状态，不需要重启。

**获取途径**：许可证由版权方按组织签发——购买 Server plan 后由 Cloud Admin 通过签名 config 交付（connector 写入服务器的 `license.key`），或在 Admin 中下载；企业/白标授权走单独协议。仓库里的 `enterprise/scripts/issue-license.mjs` 是**签发方工具**，依赖仓库外的私钥（默认 `~/.config/openmausbot-enterprise/signing-key.json`），不是客户自助生成器；联系方式见 `enterprise/LICENSE` 末尾。

### 3.2 外部身份服务契约（handoff v1）

服务必须是 HTTPS，机器只认 `OMB_ADMIN_URL` 这个**精确 origin**。三个端点：

| 端点 | 请求 | 成功响应 |
|---|---|---|
| `GET {ADMIN}/connect` | query：`workspace`、`state`、`challenge=sha256(verifier)` | 登录后 302 回 `{OMB_PUBLIC_URL}/api/auth/hosted/callback?state=&code=` |
| `POST {ADMIN}/api/handoff/consume` | `{workspace, code, verifier, contractVersion: 1}` | `{contractVersion: 1, email, role: "admin"\|"member", grant}` |
| `POST {ADMIN}/api/handoff/check` | `{workspace, grant, contractVersion: 1}` | `{contractVersion: 1, email, role}` |

实现要求（`server/hosted-contract.ts`、`docs/verification/hosted-workspaces.md`）：

- 请求和成功响应都带 `contractVersion: 1`；省略版本只在 legacy-v1 窗口内按 v1 解释；显式不支持的版本必须返回 **409**，且在消费一次性 code **之前**拒绝；
- `email` 必须合法、长度 ≤ 320；`role` 只接受 `admin` / `member`；
- `grant` 必须是高熵、工作区绑定的字符串；`check` 时邮箱或 scope 与签发时不一致 → 撤销会话；服务不可用 → 503，保留会话并关闭流；
- 回程请求只用 `OMB_ADMIN_URL`，不带浏览器 cookie，拒绝重定向，5 秒超时；
- 换租户（Host 不匹配）→ 403；契约不匹配 → 409；其余故障 → 503，绝不回退到 loopback owner。

这条契约**不需要特定控制台、编排平台或云厂商**；`openmaus-cloud` 可以是提供者，你也可以自己实现一个身份服务。

### 3.3 工作区环境变量

| 变量 | 约束 | 必填 |
|---|---|---|
| `OMB_ADMIN_URL` | 精确 `https://` origin（身份服务） | 是 |
| `OMB_ADMIN_WORKSPACE` | `^[a-z][a-z0-9-]{1,30}$` | 是 |
| `OMB_PUBLIC_URL` | 工作区自己的精确 `https://` origin | 是 |
| `OMB_ADMIN_MEMBERSHIP` | `local` 或 `portal`；不设等价于本地 allow-list 收窄 | 否 |
| `OMB_LICENSE_KEY` | 含 `admin` entitlement 的许可证 | 是 |

**`portal` 模式的作用**：只有通过门户 grant 交换后内部标记的会话可以跳过本地邮箱 allow-list；普通邮件会话、配对凭据、仅凭 `portal:` 用户 ID 都不行。取消 `portal`（或设为 `local`）会恢复本地收窄，包括已保存的会话。其他值视为配置无效，fail-closed。

### 3.4 生效后的行为

- `/pair` 不再可用，重定向到 `/api/auth/hosted/start`；配对码和邮件登录被关闭（旧接口返回 403 "Sign in through the workspace portal."）；
- loopback 不再等于 owner，而是 `service`：只能读健康、bot 列表、发消息等，**所有管理操作都需要会话**；本地救急用 `OMB_LOOPBACK_TRUST=owner` 重启；
- `GET /api/health/hosted` 只有在"完整配置 + `portal` 成员模式 + 已加载适配器 + 有效 `admin` entitlement"时返回 200，并带 `X-OMB-Hosted-Contract-Version: 1`；普通 `/api/health` 只是可达性探针，不能用来判断托管认证是否就绪；
- 每个认证远程请求都做 grant 复核，另有 10 秒节拍；安静的事件/浏览器流在访问结束后 15 秒内关闭；
- 正常停机会保留邮件/账号会话；非正常停机或会话持久化失败需要重新走账号登录，配对设备会话保留。

### 3.5 在现有 `deploy-local` 上改造的注意点

- `OMB_PUBLIC_URL` 必须是**精确 HTTPS origin**，`http://127.0.0.1:18080` 不满足；需要真实域名 + TLS 终止（Caddy / cloudflared / Tailscale Serve）；
- 需要外部身份服务；没有的话要自己实现上面三个端点；
- 改造后 `./pair.sh` 不再适用于日常管理，loopback 也只是 service；
- 这是认证边界的变化，建议在隔离的数据副本上验证，不要直接改正在使用的实例。

---

## 4. 如果目标只是"自托管多租户"：fleet

如果需求是"一台机器服务多个客户"，而不是接入外部身份权威，核心自带的 `openmausbot fleet` 更贴近：

```bash
openmausbot fleet init --domain example.com
openmausbot fleet create acme --admin owner@acme.test --member @acme.test \
  --brand /root/acme-brand.json --cap 50 --memory 1G
openmausbot fleet users acme add bob@acme.test --chat-only
```

每个工作区（`docs/self-hosting.md:934-1000`）：

- 自己的 OS 用户、`openmausbot@<name>` systemd 服务、回环端口、数据目录、品牌、登录名单和 provider key；
- 通过 `<name>.<domain>` 访问，系统 Caddy 终止 TLS；
- nftables 把各工作区端口限制到自己的用户、Caddy 和 root，bot 之间不能读彼此的文件或 API；
- `fleet suspend / resume / upgrade / delete` 管理生命周期。

fleet **不需要外部身份权威**：管理员就是本机 root/operator，成员通过各工作区自己的邮件 allow-list/配对进入。企业版 `admin` 只是额外解锁 Settings → Installations 的管理界面；CLI 本身在自托管包里。

```mermaid
flowchart TD
  Q{"部署目标是什么?"}
  Q -->|"单人自托管"| OSS["当前 deploy-local<br/>自托管 OSS"]
  Q -->|"单机多客户，无需外部身份"| FL["openmausbot fleet<br/>OS 用户隔离"]
  Q -->|"云厂商托管，一团队一台机器"| TC["Team Cloud<br/>cloud-home 镜像 + Admin 签发"]
  Q -->|"自有服务器 + 外部身份门户"| HW["托管工作区<br/>enterprise/admin + handoff v1"]
```

---

## 5. 按档位订阅收费该选哪种形态

如果目标是把产品做成 Free / Starter / Pro / Max 的月度订阅——按档位给出不同的机器规格、磁盘和额度——**推荐 My Cloud 的 `cloud-home` 形态：每个订阅者一台专属机器，另配一个控制面（Admin）**。Team Cloud 只适合按团队卖；hosted workspace 和 fleet 都不匹配这张价目表。

### 5.1 四种形态的匹配度

| 形态 | 匹配度 | 适合卖什么 | 主要缺口 |
|---|---|---|---|
| **My Cloud / `cloud-home`** | ★★★★★ | 个人/小团队按月订阅，按档位给不同机器、磁盘、额度 | 控制面 Admin 不在本仓库，要自建或与上游合作 |
| **Team Cloud**（`OMB_CLOUD_ROLE=team`） | ★★★☆ | 一个团队一台机器，按团队/席位收费 | 不是个人三档；同样依赖 Admin |
| **fleet** | ★★ | 单机多工作区，低价共享档或 MVP | 没有独立机器/磁盘，无计量计费，噪声邻居 |
| **托管工作区**（`OMB_ADMIN_*`） | ★ | 企业自带服务器 + 自有身份门户 | 不负责 provision、不负责计费、不负责配额 |

截图里的 **Free 档其实就是本地 OSS/桌面端**（"on your own computer"），不是托管服务；Starter/Pro/Max 才是 cloud-home。这个模型天然对应"免费本地 + 付费云端"：Free 档没有基础设施成本，付费档才有机器和配额。

```mermaid
flowchart LR
  FREE["Free 档<br/>本地 OSS / 桌面端"]
  subgraph paid["付费档（Starter / Pro / Max）"]
    CP["控制面 Admin<br/>账户 · 套餐 · 计费 · provision · 计量"]
    H1["cloud-home 机器 A"]
    H2["cloud-home 机器 B"]
    CP -->|"签名：pairing / plan / power"| H1
    CP -->|"签名：pairing / plan / power"| H2
  end
  U1["订阅者 A"] --> FREE
  U1 --> H1
  U2["订阅者 B"] --> H2
```

### 5.2 为什么 cloud-home 对

`docs/cloud-pro.md:3-5` 写得很直接：

> OMB Cloud (the Starter, Pro and Max plans) gives one person an always-on OpenMausBot server of their own. The plans differ in machine size, disk and included allowances.

仓库已经实现了这种形态的机器侧：

- Admin 用 bootstrap secret 签名下发套餐：`POST /api/cloud/plan`，body 形如 `{"v":1,"tier":"starter"}`，机器把 tier 存进 `cloud-plan-tier.json`（`server/host/cloud-plan-tier.ts:1-40`、`server/routes/cloud-signed.ts:32`）；
- Starter 档的硬限制已经存在：5 个 awake bot（`STARTER_AWAKE_LIMIT = 5`，正好对应截图里的 "5 awake"）、每个 bot 1 条线程、全机 2 个 turn、最多 100 个 bot；取消订阅时 routines 暂停（`server/host/starter-awake.ts:23`、`docs/cloud-pro.md:1214-1231`）；
- 机器的健康/电源/休眠握手、名册复核、团队策略等签名契约都已具备；
- 用量条 `cloud.usage` 由 **Admin** 计算，App 只负责显示（`docs/cloud-pro.md:2558-2575`）。

### 5.3 仓库给什么，你必须建什么

这个仓库只是"机器侧"；Admin（`openmaus-cloud`）在另一个仓库，不在开源代码里。要把截图变成生意，需要自建或与上游合作：

| 组件 | 职责 |
|---|---|
| 订阅与计费 | 账户、套餐目录、价格、试用、Stripe/Dodo/Whop checkout、续费/取消/升降级 |
| Provisioner | 按套餐创建机器（Fly Machines API，或自己的 Docker/K8s/VPS）、卷大小、镜像、`OMB_CLOUD_MACHINE_ID`、bootstrap secret、`OMB_PUBLIC_URL`；低价档可配成可休眠机器降成本 |
| 控制面契约 | 用 bootstrap secret 签名调用机器的 pairing/health/power/plan；管理桌面端或 Web 的云端会话 |
| 计量与限额 | computer-hours 来自电源/健康报告，storage 来自卷用量，voice 来自语音中继；按月（UTC 1 号）重置，超额停/睡/计费 |
| 可选服务中继 | 截图里的语音分钟、云电脑、X/研究额度分别依赖 Admin 的 voice relay、Boat relay 等（`OMB_CLOUD_VOICE_URL`、`OMB_CLOUD_BOAT_TOKEN`）。不提供就从套餐文案里删掉——机器侧不会凭空变出这些额度 |

### 5.4 计量与执行边界

机器侧只硬性执行 starter 的少数限制（awake bot、线程、turn、100 bot）。"100/300/800 computer-hours"、"30/100/200 GB"、"30/60/180 分钟语音"这些**不会由机器自动执行**：

| 套餐承诺 | 谁执行 | 怎么做 |
|---|---|---|
| 机器规格 / CPU / 内存 | Provisioner | 按档位选 instance type |
| 磁盘 30/100/200 GB | Provisioner + Admin | 创建对应大小的卷，监控增长 |
| 5 awake bots / 线程 / turn | 机器 | `starter` tier 代码 |
| computer-hours | Admin / 基础设施 | 汇总电源与健康报告，到时停/睡机器或计超额 |
| voice minutes | Admin 中继 | 在 relay 处限额和计数 |
| cloud desktops / X / research | Admin 中继 | 对应 relay 的配额 |

App 里的用量条是**展示**，不负责授予或限制（`docs/cloud-pro.md:2558-2575`）。

### 5.5 为什么不是另外三种

- **Team Cloud**：卖"一个团队一份订阅、多人使用"时才对——一团队一台机器，Admin 签发每个成员的配对（`docs/team-cloud.md:4`）。截图是个人三档，用 Team Cloud 会把模型做重。
- **fleet**：一台机器切多个 OS 用户，便宜、隔离尚可，但没有独立机器/磁盘/公网入口，也没有计量计费；只适合"单一低价共享档"或先做 MVP 验证需求，不适合承诺 "Fastest machine / 200 GB / 800 hours"。
- **托管工作区**：它是"企业已有服务器和身份门户，接进来"的 BYO 模式，不做 provision、不做套餐、不做配额；而且需要 `admin` entitlement，和收费模型是两件事。

### 5.6 许可证与品牌

- **套餐 tier 与 `OMB_LICENSE_KEY` 无关**：tier 来自 Admin 签名的 `/api/cloud/plan`；许可证只解锁企业功能（白标、budgets、billing 等）。只卖 OSS 功能不需要企业许可证；
- OSS 核心是 Apache-2.0，可以托管，但 MausBot 名称/吉祥物是商标，Apache 不授予商标权，对外要用自己的品牌；
- 若要白标或转售 `enterprise/` 功能，按 `enterprise/LICENSE` 第 2、3 条，需要版权方签发的 key 和书面的 partner agreement；单纯托管 OSS 核心不受此限。

### 5.7 落地顺序

1. Free 档直接发本地 OSS 构建；
2. 付费档先上 `cloud-home` + 最小 Admin：套餐 → 机器规格/卷、Stripe、签名下发 tier、按月汇总用量；
3. 需要语音/云电脑/研究额度时再接对应中继，否则不要把额度写进套餐；
4. 预算/人力紧张时，可以先用 `fleet` 跑一个单档试点，等需要"每档独立机器和磁盘"时再迁到 cloud-home。

---

## 6. 关键源码与文档索引

| 主题 | 位置 |
|---|---|
| Cloud 模式开关与校验 | `server/cloud-home.ts:20,89-125` |
| Team 配置（team id/name/language） | `server/cloud-home.ts:116-125` |
| Team Cloud 产品语义与配对 claim | `docs/team-cloud.md:4,287-297,475-510` |
| Cloud 机器 boot contract | `docs/cloud-pro.md:1440-1470` |
| cloud-home 镜像阶段 | `Dockerfile:185-236` |
| 企业层打包 | `scripts/bundle-server.mjs:188-204` |
| entitlement 列表（`admin`） | `enterprise/FEATURES` |
| hosted 配置与适配器门控 | `server/enterprise.ts:116-137` |
| hosted 启动/回调/兑换/复核 | `enterprise/server/workspace-access.ts:10-15,59-72,122-143` |
| handoff 契约版本 | `server/hosted-contract.ts:1-12` |
| 托管工作区协议说明 | `docs/verification/hosted-workspaces.md` |
| fleet 多工作区 | `docs/self-hosting.md:934-1000` |
| Cloud 套餐、tier 与用量 | `docs/cloud-pro.md:3-5,1214-1231,2558-2575` |
| plan tier 持久化 | `server/host/cloud-plan-tier.ts:1-40` |
| Starter 限额（5 awake） | `server/host/starter-awake.ts:23` |
| 签名 plan 路由 | `server/routes/cloud-signed.ts:32` |
| 当前本地部署配置 | `deploy-local/docker-compose.yml:19-30` |
| 名册复核 | `server/cloud-team-roster.ts:16,65` |
| 策略拉取 | `server/cloud-team-policy.ts:27,236` |

---

## 7. 一句话总结

**当前本地是自托管 OSS。** 要变成 Team Cloud，需要 `openmaus-cloud` Admin provision 一台 `cloud-home` 机器并注入 machine id、bootstrap secret、team id/name，由 Admin 签发每个成员的配对——这是云产品路径。要变成托管工作区，需要企业层 + `admin` 许可证 + 一个实现 handoff v1 的外部身份服务，工作区本身可以跑在你自己的 HTTPS 服务器上。两者都不是"cloud 端暴露给本机调用的两个接口"，而是**服务器运行模式 + 双向签名契约**：外部 Admin/门户是身份权威，本机只做执行和隔离。
