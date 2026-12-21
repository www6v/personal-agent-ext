# OpenMausBot 登录与多租户实现分析

> 分析对象：`OpenMausBot-main`（`package.json` 版本 0.1.199）
> 分析日期：2026-12-08
> 关注问题：**系统中的"登录"是怎么做的？有没有多租户实现？**
> 读法建议：第 0 章给结论；第 1–3 章讲清"谁能进来、怎么进来、进来后凭据如何存活"；第 4 章回答多租户；第 5–7 章给边界、索引与核对方法。

---

## 目录

- [0. 速读结论](#0-速读结论)
  - [0.1 登录模型：不是"账号密码"，而是"机器主人 + 配对设备"](#01-登录模型不是账号密码而是机器主人--配对设备)
  - [0.2 多租户结论：自托管是"单所有者"，Team Cloud/托管工作区才是"组织多租户"](#02-多租户结论自托管是单所有者team-cloud托管工作区才是组织多租户)
- [1. 信任模型：登录之前，先分清"你是谁"](#1-信任模型登录之前先分清你是谁)
  - [1.1 两类身份来源](#11-两类身份来源)
  - [1.2 loopback 信任的判定表](#12-loopback-信任的判定表)
  - [1.3 一个请求如何被认证](#13-一个请求如何被认证)
  - [1.4 本仓库部署形态下的实际含义](#14-本仓库部署形态下的实际含义)
  - [1.5 作用域与默认拒绝](#15-作用域与默认拒绝)
  - [1.6 CSRF 与"浏览器会话不能用 Bearer"](#16-csrf-与浏览器会话不能用-bearer)
- [2. 登录方式全览](#2-登录方式全览)
  - [2.1 配对码：所有"非主人"入口的共同底座](#21-配对码所有非主人入口的共同底座)
  - [2.2 浏览器登录](#22-浏览器登录)
  - [2.3 CLI / headless 登录](#23-cli--headless-登录)
  - [2.4 邮件 OTP：唯一的"传统登录"，但默认关闭](#24-邮件-otp唯一的传统登录但默认关闭)
  - [2.5 伴侣端、手机与共享电脑](#25-伴侣端手机与共享电脑)
  - [2.6 托管工作区门户（概览）](#26-托管工作区门户概览)
- [3. 会话生命周期](#3-会话生命周期)
  - [3.1 会话记录里有什么](#31-会话记录里有什么)
  - [3.2 TTL、续期与上限](#32-ttl续期与上限)
  - [3.3 撤销路径](#33-撤销路径)
  - [3.4 流票据](#34-流票据)
  - [3.5 限速与锁死](#35-限速与锁死)
- [4. 多租户：实现到什么程度](#4-多租户实现到什么程度)
  - [4.1 四种部署形态](#41-四种部署形态)
  - [4.2 自托管：单所有者 + 多设备，不是多租户](#42-自托管单所有者--多设备不是多租户)
  - [4.3 My Cloud：单主人，启动即清算](#43-my-cloud单主人启动即清算)
  - [4.4 Team Cloud：代码里真正的组织多租户层](#44-team-cloud代码里真正的组织多租户层)
  - [4.5 托管工作区：外部门户 + 每请求复核](#45-托管工作区外部门户--每请求复核)
  - [4.6 一张表看清"单租户"与"组织多租户"的差别](#46-一张表看清单租户与组织多租户的差别)
    - [4.6.1 本仓库已落地的三个部署目录](#461-本仓库已落地的三个部署目录)
- [5. 与经典多租户 SaaS 的差异](#5-与经典多租户-saas-的差异)
  - [5.1 概念对照](#51-概念对照)
  - [5.2 fail-closed 清单](#52-fail-closed-清单)
- [6. 关键源码索引](#6-关键源码索引)
- [7. 如何自行核对](#7-如何自行核对)
- [8. 一句话总结](#8-一句话总结)

## 0. 速读结论

### 0.1 登录模型：不是"账号密码"，而是"机器主人 + 配对设备"

OpenMausBot **没有传统的用户名/密码账号体系**。它把"身份"拆成两个独立问题：

1. **这台机器的主人是谁？** —— 由 `loopback` 信任回答。桌面应用、本机进程直接访问 `127.0.0.1:8799`，只要请求满足"Host/Origin 都是回环、没有经过代理、不是浏览器页面"，就被当作机器主人（`owner`），直接拥有 `admin + client` 两个作用域。
2. **这台设备/这个人是否被这台服务器接纳？** —— 由**配对会话**回答。任何来自局域网、公网、浏览器、手机、CLI 的请求，都必须先用一次性**配对码**（pairing code）换一个长期会话令牌（`omb_sess_…`），之后每个请求携带 Bearer token、Cookie 或 5 分钟流票据。

除此之外还有三种"可选入口"：

- **邮件 OTP**：仅当服务器显式配置了邮箱 allow-list 时启用；
- **CLI/无头登录**：终端向服务器申请一张"Allow 卡片"，人在 App/浏览器里核对 8 位码后放行；
- **托管工作区门户**：当设置了 `OMB_ADMIN_URL` / `OMB_ADMIN_WORKSPACE` / `OMB_ADMIN_MEMBERSHIP` 时，服务器关闭配对码与邮件登录，所有人一律走外部 Admin 门户。

### 0.2 多租户结论：自托管是"单所有者"，Team Cloud/托管工作区才是"组织多租户"

| 形态 | 是不是多租户 | 准确说法 |
|---|---|---|
| 自托管 OSS（桌面 / headless） | **否** | 单所有者 + 多设备 + 访客/只聊天设备 + 邮件 allow-list 用户；所有人共享同一套 bot、记忆和配置，只有 `admin` / `client` 两级作用域，没有租户边界 |
| My Cloud（`OMB_CLOUD_ROLE=home`） | **否**（单租户） | 一个主人的个人 Cloud；启动时撤销所有非主人会话，Admin 控制面本身不持有会话 |
| Team Cloud（`OMB_CLOUD_ROLE=team`） | **是**，组织级 | 一台 Cloud 机器服务一个团队；`owner/admin/member` 三角色、成员名册复核、部门/Lead、角色分层、签名策略、席位/许可证；身份权威在外部 `openmaus-cloud` Admin |
| 托管工作区（任意 `OMB_ADMIN_*`） | **是**，组织级 | 门户证明身份与成员资格，本地服务器签发 `portal:<grant>` 会话，并在**每个请求**上向门户复核 |

更精确地说，它实现的是 **"每租户一台专属实例 + 外部控制面"的 silo 多租户**（instance-per-tenant），而不是"共享数据库 + 每行带 tenant_id"的 pool 多租户。代码里出现的 `tenant` 字段（`hostedWorkspaceConfiguration(...).tenant`）指的就是这个工作区自己的源站。

---

## 1. 信任模型：登录之前，先分清"你是谁"

### 1.1 两类身份来源

`server/request-auth.ts` 顶部用一句话概括了整个模型：

> "Loopback requests (Host and Origin both loopback) or paired sessions (bearer, cookie, stream ticket); a session swaps the loopback rule for same-origin (CSRF) and a scope check. **Browsers never get loopback trust: a page a bot opens is a browser on this machine too.**"

对应的类型只有两种：

```ts
export type RequestAuth =
  | { kind: "loopback"; scopes: readonly Scope[]; trust?: "service"; companionDevice?: string; desktopMain?: true; desktopViewer?: true }
  | { kind: "session"; session: SessionRecord; via: "bearer" | "cookie" | "ticket"; scopes: readonly Scope[] };
```

`loopback` 的作用域固定为 `["admin", "client"]`；`session` 的作用域来自会话记录（普通设备默认也是 `admin+client`，Team Cloud 的 member 只有 `client`）。

### 1.2 loopback 信任的判定表

`resolveLoopbackTrust()` 的优先级是固定的，任何非法输入都 **fail-closed 到 `service`**：

| 场景 | 结果 trust | 说明 |
|---|---|---|
| 打包桌面应用（`desktopManaged`） | `owner` | `OMB_LOOPBACK_TRUST` 被忽略 |
| 自托管 headless（默认） | `owner` | "self-hosted default" |
| My Cloud / Team Cloud home（`cloudHome`） | `service` | Cloud 的网络流量经过边缘代理，裸回环只可能是 bot 的 shell |
| 托管工作区（任意 `OMB_ADMIN_*`） | `service` | "hosted workspace" |
| 显式 `OMB_LOOPBACK_TRUST=owner` 或 `service` | 同值 | 在 Cloud home / 桌面端会被忽略；在共享工作区设为 `owner` 会打印警告 |
| `OMB_LOOPBACK_TRUST` 是其他非空值 | `service` + 警告 | 不认识的值不当作 owner |

`service` 不是"另一种登录"，而是**收窄后的本机信任**：本机程序（包括每个 bot 的 shell）仍然能免会话访问，但只能命中 `SERVICE_ALLOW` 里列出的路由；其余一律 403。

### 1.3 一个请求如何被认证

`resolveRequestAuth()` 的完整决策可以画成下面这张图：

```mermaid
flowchart TD
  R["HTTP 请求"] --> C{"带会话凭据?<br/>Bearer omb_sess_ / Cookie / 流票据"}
  C -->|是| A["校验 token<br/>sha256 命中且未过期"]
  A -->|失败| E401["401 sessionExpired<br/>绝不回退到 loopback"]
  A -->|成功| CSRF{"cookie 方式?<br/>同源校验"}
  CSRF -->|否| E403A["403 crossOrigin"]
  CSRF -->|是| RESTR{"restricted 钩子<br/>link / move-in 限制"}
  RESTR -->|拒绝| E403B["403"]
  RESTR -->|通过| SCOPE{"所需 scope 在<br/>会话 scopes 内?"}
  SCOPE -->|否| E403C["403 lacksScope"]
  SCOPE -->|是| OK["放行并 renew"]
  C -->|否| P{"isProxied?<br/>代理头 / IPC / 非回环 TCP"}
  P -->|是| E403D["403 必须配对"]
  P -->|否| H{"Host 是回环<br/>且 Origin 合法?"}
  H -->|否| E403E["403"]
  H -->|是| B{"来自浏览器页面?"}
  B -->|是且无桌面令牌| E401B["401 browserNotSignedIn"]
  B -->|否/桌面自身页面| T{"loopbackTrust"}
  T -->|owner| OWN["owner: admin + client"]
  T -->|service| SVC{"命中 SERVICE_ALLOW?"}
  SVC -->|否| E403F["403 sharedServerServiceOnly"]
  SVC -->|是| CL["service: client 受限"]
```

几个容易忽略但很关键的细节：

- **凭据优先于回环**。只要请求带了 Bearer/Cookie/票据，就先按会话校验；会话失效返回 401，**不会**因为源地址是回环就降级成 owner。代码注释写得很直接："A removed member's invalid credential must not fall back to loopback owner."
- **`isProxied()` 的判定很宽**：只要出现 `x-forwarded-*`、`forwarded`、`x-real-ip`、`cf-connecting-ip`、`true-client-ip`、`x-client-ip` 中任意一个；或者 socket 是 IPC（`remoteAddress`/`remoteFamily` 都是 undefined）；或者 TCP 对端不是回环地址，都算"远程"。这直接决定了本仓库 `deploy-local` 的行为（见 1.6）。
- **浏览器永远拿不到回环信任**。`fromBrowser()` 通过 `Sec-Fetch-Site` / `Sec-Fetch-Dest` 或 WebSocket 的 `Origin` 识别浏览器。唯一例外是桌面应用自己的页面：它携带每次启动生成的 `x-openmausbot-desktop-owner` 令牌，且请求来自自己的页面（`fromOwnPage`）；对"有副作用的公开路由"（`mutatingPublicRoute`）必须带这个令牌，否则 403。开发期的 `OMB_DEV_TRUST_LOCAL_BROWSER=1` 只对"从源码启动、owner 信任"的服务器生效，打包/托管/服务信任时会被忽略并给出警告。

### 1.4 本仓库部署形态下的实际含义

`deploy-local/` 使用 Caddy 通过 **Unix socket** 反代到容器里的 8799/8800。对服务器来说，来自 Caddy 的连接是 IPC peer（没有 `remoteAddress`），因此 `isProxied()` 为真，**所有请求都不是 loopback 信任**——即使你就在宿主机上打开 `http://127.0.0.1:18080`。

这不是部署缺陷，而是安全边界的一部分：服务器真实端口 8799 不发布到宿主机，外部只能经 Caddy 进入；于是"机器主人"这条捷径被主动关掉，所有人都必须走 `./pair.sh` 生成的一次性配对链接。README 里"不要把 8799 直接映射到宿主机或公网"的警告，正是这个模型的要求。

### 1.5 作用域与默认拒绝

会话只有两个作用域：`admin` 与 `client`。`ownerOrAdmin()` 的定义是：

```ts
return auth.kind === "loopback" ? auth.trust !== "service" : auth.scopes.includes("admin");
```

即：owner 信任的回环、或带 admin 的会话，才算"主人/管理员"。

在此之上是两张**默认拒绝**的白名单：

- **`CLIENT_ALLOW`**：一个 `client` 会话能访问的路由。新路由默认是 admin-only，必须显式列进来才会对 member/guest 开放。列表里能清楚看到"成员能做什么"：读自己的会话、通知、更新检查、流票据、登出、主题、自己的引擎登录状态、自己的手机配对、共享电脑特性、bot 列表、房间/线程消息、任务、审批、草稿、搜索等——但**不能**改服务器设置、不能管理其他 bot、不能铸配对码。
- **`SERVICE_ALLOW`**：`service` 信任的本机程序能访问的路由。只有健康检查、引擎计数、`/api/auth/session`、edition、brand、seats、bots 列表、线程消息、附件、`POST tasks`、`guarded` 消息、请求读取/中断、队列删除、`respond`（且只允许 decline）、`/api/internal/*` 等。源码在这里留了一段坦诚的风险说明：**bot 的 shell 也是回环调用者**，因此共享服务器上它能做 Slack worker 能做的事；计划中的修复是给 Slack worker 一个只有它持有的 relay token，让这些路由不再响应"无会话的回环"。

### 1.6 CSRF 与"浏览器会话不能用 Bearer"

会话认证和回环认证走两套规则：

- **Cookie 会话**：每个请求必须同源（`isSameOrigin`）；`cookieOnly` 会话（浏览器登录产生的）还禁止用 Bearer 使用，且有副作用的请求必须 `provesSameOrigin`——防止别的页面借用户浏览器打本地服务器。
- **Bearer 会话**：给 CLI、伴侣进程、手机等非浏览器客户端用，不做同源限制（它们本来就没有 Origin）。
- **流票据**：只能用于 `/api/events`，放在 query `?ticket=`；兑换票据**不会**续期会话，避免一个长期打开的 SSE 流把会话永久保活。

---

## 2. 登录方式全览

| 入口 | 谁使用 | 凭据 | 结果 | 主要代码 |
|---|---|---|---|---|
| 配对码（链接/二维码） | 桌面端、手机、另一台电脑 | 一次性 60-bit code 或 `omb_pair_` credential | 长期 bearer token / Cookie | `sessions.openPairing/exchange`、`server/index.ts` |
| 浏览器登录 | 本机或远程浏览器 | 同一个配对码 | `HttpOnly` Cookie 会话 | `/api/auth/pair` + `browser: true` |
| CLI 卡片登录 | 终端 `openmausbot login` | verifier + 8 位显示码 | token 存 Keychain/0600 文件 | `server/routes/cli-login.ts`、`server/headless/login.ts` |
| CLI 直连登录 | 本机 `openmausbot serve`（非桌面） | 本机配对（无需打印码） | 同上 | `signInDirectly()` |
| 邮件 OTP | allow-list 中的邮箱 | 邮箱验证码 | 普通本地会话 | `server/account-signin.ts`、`server/routes/email-sign-in.ts` |
| 伴侣端/手机 | MausBot 伴侣 App | `/api/pair` 返回的 token | 伴侣会话 | `/api/pair`、`companion/` |
| 共享电脑链接 | 访客或主人的另一台设备 | 分享链接 | `audience: guest|own` 的会话 | `server/routes/share-computer.ts` |
| 托管工作区门户 | 组织成员 | 门户 OAuth/交接码 | `portal:<grant>` 会话 | `enterprise/server/workspace-access.ts` |

### 2.1 配对码：所有"非主人"入口的共同底座

**铸码**：`POST /api/auth/pairing`。该路由不在 `CLIENT_ALLOW` 里，因此默认需要 **admin** 作用域；`service` 信任的本机进程只有在持有 `openmausbot serve` 通过 stdin 下发的 per-launch `cliOwnerToken` 时才能铸码（`CLI_OWNER_ROUTE` 正是这条路由）。响应包含：

- `code`：给人看/输入的格式化码（`ABCD-EFGH` 风格）；
- `credential`：真正用于兑换的秘密；
- `expiresAt`、`url`（`<base>/pair#code=…`，code 放在 fragment，不会发给服务器）、`inviteUrl`（伴侣 App 的自定义 scheme）、`serverName`。

`code` 是给人输入/念出来的显示码：12 个符号、约 **60-bit**，默认 **10 分钟**（`PAIRING_CODE_TTL_MS`），调用方最多可申请 **24 小时**（`PAIRING_CODE_MAX_TTL_MS`）；`credential` 是 `omb_pair_` + 32 字节随机数（256-bit），二维码/`inviteUrl` 携带的是它，伴侣 App 直接用它兑换。两者都是一次性，服务器只存 `codeHash` / `credentialHash`，不存明文。铸码时还可传 `tokenTtlMs`（1 分钟–180 天），让兑换出的会话成为**固定期限 access token**（`fixedTerm`，不续期），适合 CI 或一次性自动化。

**兑换**：`POST /api/auth/pair`（JSON-only）或伴侣端的 `POST /api/pair`。`exchange()` 的关键步骤：

1. 对呈递的凭据做摘要，按 `browser` 标志和摘要找到配对记录；
2. **单次消费**：先用后删，重放靠 `attemptId` 在 **60 秒**窗口内识别；
3. 未命名来源的失败会**烧掉**所有打开的非浏览器码，防止有人拿自己的失败去撞别人的码；
4. 按来源做锁定：配对失败 **5 次 / 5 分钟** → 锁 5 分钟；其他认证失败 **10 次 / 60 秒** → 锁 60 秒；
5. 生成 256-bit token：`omb_sess_${randomBytes(32).toString("base64url")}`，会话记录里只存 `sha256(token)`；
6. Team Cloud 的 member 会话到期时间由 `teamSessionExpiresAt` 封顶（见 4.4）。

```mermaid
sequenceDiagram
  autonumber
  participant U as 管理员
  participant S as 服务器 8799
  participant D as 新设备/浏览器
  U->>S: POST /api/auth/pairing（admin 会话）
  S->>S: openPairing：60-bit 码，默认 10 分钟
  S-->>U: code / url / inviteUrl / serverName
  U->>D: 粘贴链接或扫码（一次性码）
  D->>S: POST /api/auth/pair {code, label, attemptId}
  S->>S: exchange：摘要匹配、单次消费、60s 重放窗口、锁定检查
  S-->>D: token omb_sess_…（浏览器另发 Set-Cookie）
  D->>S: 之后每个请求 Bearer 或 Cookie
```

配对链接的 base 由 `pairingLinkBase()` 决定：优先使用配置的公开源站；否则只接受 HTTPS 或**私有网段**的明文 HTTP；**公网 HTTP 和回环地址都不会被写进链接**。这就是为什么没有 `OMB_PUBLIC_URL` 时，服务器宁可在响应里提示"打开 /pair 手动输码"，也不生成一个可能把人带到错误地址的链接。

### 2.2 浏览器登录

浏览器用的是同一条配对路由，只是 `browser: true`。兑换成功后服务器下发 Cookie：

- 名称 `omb_session_<port>_<environmentId 前 12 位>`。Cookie 按 host 作用域、不区分端口，把端口和环境 id 放进名字，避免重装后的服务器读到前任的 Cookie；
- 属性 `Path=/; HttpOnly; SameSite=Lax; Max-Age=…`，HTTPS 时再加 `Secure`；
- 该会话标记为 `cookieOnly`：拒绝 Bearer 使用，有副作用的请求必须同源（见 1.6）；
- 每次 Cookie 请求都会重新 `Set-Cookie`，让到期时间随使用滑动。

浏览器也可以走邮件 OTP 或托管门户，但都不会走回环信任——浏览器永远得先有一个真正的会话。

### 2.3 CLI / headless 登录

`openmausbot login` 支持两种路径（`server/headless/login.ts`）：

**直连路径**（本机、非桌面管理的服务器）：CLI 在 `127.0.0.1` 的 `8799 / 18799 / 28799` 探测服务器；如果源站是回环且服务器不是桌面托管，就直接 `POST /api/auth/pairing` 铸码、再 `POST /api/auth/pair` 兑换，**不打印任何码**——因为本机进程已经在 owner 信任下。`service` 信任的服务器会拒绝这条路（"run openmausbot login on your own computer"）。

**卡片路径**（远程服务器、桌面托管的服务器）：

1. CLI 生成 32 字节 `verifier`，计算 `verifierHash = sha256(verifier).base64url`；
2. `POST /api/auth/cli-login {label, scope, verifierHash}` → `201 {id, code, expiresAt, intervalMs}`；
3. 终端把 8 位 `code` 打到 **stderr**，并提示"在 App/浏览器里核对 code 后按 Allow"；
4. 人在一个已登录的 admin 窗口里按 Allow（这是一个普通 admin 路由，仍受认证门保护）；
5. CLI 轮询 `POST /api/auth/cli-login/:id {verifier}`：`202` 继续等、`200` 拿 token、`denied` 失败；
6. token 存进 Keychain，或一个仅本人可读（0600）的文件；**从不打印、从不从命令行参数接收**。

```mermaid
sequenceDiagram
  participant T as 终端 CLI
  participant S as 服务器
  participant P as 人（App/浏览器）
  T->>S: POST /api/auth/cli-login {label, scope, verifierHash}
  S-->>T: 201 {id, code, expiresAt, intervalMs}
  T-->>P: 显示 code（仅 stderr）
  P->>S: 在 admin 会话中核对 code 并按 Allow
  loop 轮询
    T->>S: POST /api/auth/cli-login/:id {verifier}
    S-->>T: 202 等待 / 200 token / denied
  end
  T->>T: token 存 Keychain 或 0600 文件
```

安全设计上有几个明确的取舍：**申请本身不授予任何权限**（任何本机程序、包括 bot 的 shell 都能申请）；边界是"人 + 两处显示一致的 code"；等待队列最多 5 个、每个来源最多 2 个；请求 10 分钟过期；已 Allow 但 2 分钟内没被终端取走的会话会被撤销。

### 2.4 邮件 OTP：唯一的"传统登录"，但默认关闭

邮件登录只在 allow-list 非空时存在（`server/account-signin.ts`）：

- `OMB_SIGNIN_EMAILS`：管理员邮箱，验证后得到 `["admin", "client"]`；
- `OMB_SIGNIN_MEMBER_EMAILS`：成员邮箱，验证后得到 `["client"]`；
- 支持 `@domain` 通配；地址统一小写比较；
- OTP 由两种后端发送：设置 `OMB_SIGNIN_SMTP_URL` 时走自己的 SMTP（`OMB_SIGNIN_SMTP_FROM` 为发件人），否则走 OpenMausBot 控制面的 `requestOTP` / `verifyOTP`；
- 验证成功后签发的是**普通本地会话**（`sessions.issue`），带 `userId` 与 `email`，不是外部账号；
- Cloud home 上明确禁用（"it is personal, and the owner's devices sign in through the Admin"）；
- 失败会计入来源锁定，403/401 都会 `noteFailure`。

换句话说，邮件 OTP 是自托管场景的"便利入口"，不是身份系统：它只是把"某个邮箱属于 admin 还是 member"映射到本地会话作用域。

另外，`sessions.revalidateEmailSessions()` 会定期用当前 allow-list 重新核对带 `email` 的会话：**只要失去任意一个作用域就撤销会话**；Team 会话和（portal 模式下的）门户会话会跳过这一步，因为它们由各自的身份权威负责。

### 2.5 伴侣端、手机与共享电脑

- **伴侣 App**：走 `POST /api/pair`，响应是 `{token, device:{id,name,createdAt,lastSeenAt}, serverName}`；伴侣转发请求时会带 `x-openmausbot-companion` 标记，服务器据此识别"这是一个已配对手机"，并且这个标记**只会收窄权限，不会放大**。
- **手机配对**：Team Cloud 的成员可以用 `POST /api/team/phone-pairing` 给自己的手机发码（在 `CLIENT_ALLOW` 里），码里携带地址与角色；管理员也可以走 `remoteAccessPaths()` 允许的配对路径。
- **共享电脑链接**：`server/routes/share-computer.ts` 生成 `audience: "own" | "guest"` 的会话。`own` 且 scope 不是 `chat` 时可以拿到 `admin+client`；`guest` 永远只有 `client`，绝不可能成为管理员。局域网链接还会记录 `homeAddress`，只有这台电脑自己的 App 能打开。

### 2.6 托管工作区门户（概览）

当服务器被配置成托管工作区时，登录入口被**整体替换**：

- 任何 `POST /api/auth/pair`、`/api/pair`、`/api/auth/pairing`、`/api/auth/email/start|verify` 都返回 `403 {"error":"Sign in through the workspace portal."}`；
- 未配置企业层（`OMB_ENTERPRISE_DIR` 缺失或没有 hook）时，门户路由返回 503，**绝不回退到邮件或二维码**；
- 登录流程见 4.5。

---

## 3. 会话生命周期

### 3.1 会话记录里有什么

`server/sessions.ts` 的 `sessionSchema` 覆盖了身份、作用域和生命周期：

| 字段 | 含义 |
|---|---|
| `id`, `tokenHash` | 会话 id；token 的 sha256（64 hex），**不存明文** |
| `label`, `scopes`, `createdAt`, `lastSeenAt`, `expiresAt` | 设备名、作用域、时间 |
| `userId`, `email` | 本地用户 / 邮箱（邮件登录、门户、Team 成员） |
| `membershipAuthority` | `portal` 或 `team`：这个会话的成员资格由谁负责 |
| `teamRole`, `memberCheckedAt`, `vouchedAt` | Team Cloud 的角色与最近一次名册确认 |
| `cookieOnly`, `owner`, `moveIn`, `token`, `fixedTerm` | 浏览器会话、主人会话、搬入会话、API token、固定期限 |
| `deviceKind`, `homeAddress`, `audience`, `pairedAgainAt` | 设备类型、局域网来源、`own/guest`、重新配对时间 |

### 3.2 TTL、续期与上限

| 参数 | 默认值 | 说明 |
|---|---|---|
| `PAIRING_CODE_TTL_MS` | 10 分钟 | 配对码默认寿命 |
| `PAIRING_CODE_MAX_TTL_MS` | 24 小时 | 调用方可申请的上限 |
| `SESSION_TTL_MS` | 30 天（`OMB_SESSION_TTL_DAYS`） | 会话滑动窗口 |
| `SESSION_MAX_AGE_MS` | 180 天（`OMB_SESSION_MAX_DAYS`） | 从创建起算的绝对上限 |
| `SESSION_RENEW_WHEN_LEFT_MS` | TTL 的一半 | 剩余寿命低于一半才续期 |
| `TEAM_SESSION_MAX_MS` | 1 小时 | Team 会话从配对/确认起算的硬上限 |
| `TEAM_ACTIVE_MS` | 1 小时 | 名册复核只关心"最近一小时用过"的成员 |
| `STREAM_TICKET_TTL_MS` | 5 分钟 | 流票据寿命 |
| `MAX_STREAM_TICKETS_PER_SESSION` | 5 | 每个会话同时有效的票据数 |
| `PAIRING_LOCKOUT` | 5 次 / 5 分钟 → 锁 5 分钟 | 配对失败 |
| `LOCKOUT` | 10 次 / 60 秒 → 锁 60 秒 | 其他认证失败 |
| `EXCHANGE_REPLAY_MS` | 60 秒 | `attemptId` 重放窗口 |

`renew()` 的规则很克制：

- **Bearer token 和固定期限会话不续期**；流票据也不续期；
- 只有剩余寿命 ≤ 一半 TTL 时才续；
- 新到期时间 = `min(now + TTL, createdAt + MAX_AGE)`；
- Team 会话再叠加一层：`teamSessionExpiresAt(max(memberCheckedAt ?? createdAt, vouchedAt ?? 0), proposed)`，即最多从最近一次名册确认起算 1 小时。

```mermaid
stateDiagram-v2
  state "配对码已铸" as Pairing
  state "活跃" as Active
  state "已过期" as Expired
  state "已撤销" as Revoked
  [*] --> Pairing: openPairing
  Pairing --> Active: exchange
  Active --> Active: 使用 / 半衰期续期
  Active --> Expired: expiresAt 或 180 天上限
  Active --> Revoked: logout / 设备移除 / 成员被移除 / 策略
  Revoked --> [*]
  Expired --> [*]
```

### 3.3 撤销路径

会话不是只有"过期"一种死法。代码里至少有这些撤销入口：

1. `POST /api/auth/logout`：撤销当前会话并清 Cookie；
2. `DELETE /api/auth/sessions/:id`：主人在设备列表里踢掉某台设备；
3. `sessions.revokeMember(email, keepRole?)`：Team 成员被移除或角色变化时，撤销其 Team 会话（角色相同则保留）；
4. `sessions.closeMemberBrowsers()` / `closeMemberPhones()`：策略关闭远程访问时批量关闭；
5. `revalidateEmailSessions()`：allow-list 变化导致作用域丢失时撤销；
6. 门户 `check()` 不通过时撤销（见 4.5）；
7. Cloud home 启动时的 `settleCloudOwnership()`：非主人会话全部撤销（见 4.3）；
8. `leftTeam()`：被移除成员的旧凭据返回 401 `team left`，而不是"过期"。

### 3.4 流票据

SSE（`/api/events`）不能把长期 Bearer 放进 URL（会进日志、Referer、历史记录），于是有 5 分钟、单次使用的流票据：

- `POST /api/auth/stream-ticket` 签发；每个会话最多 5 张；
- 只能用于 `/api/events?ticket=…`；
- 兑换票据不续期会话，避免"挂着一个流就永不掉线"。

### 3.5 限速与锁死

- 配对码：5 次失败 / 5 分钟窗口 → 锁 5 分钟；未命名来源失败会烧掉打开的非浏览器码；
- 其他认证（登录、兑换）：10 次 / 60 秒 → 锁 60 秒；
- 邮件 OTP：`attemptAllowed` 先检查，403/401 记账，成功清零；
- CLI 申请：最多 5 个等待、每来源 2 个，10 分钟过期；
- 门户 start：每来源 20 次 / 分钟，全局 pending 上限 1000。

---

## 4. 多租户：实现到什么程度

### 4.1 四种部署形态

```mermaid
flowchart LR
  subgraph single["单租户"]
    S1["自托管 OSS<br/>一个主人 + 设备/访客"]
    S2["My Cloud<br/>一个主人 + 设备"]
  end
  subgraph multi["组织多租户"]
    S3["Team Cloud<br/>一台机器一个团队"]
    S4["托管工作区<br/>门户身份 + 本地服务器"]
  end
```

| 形态 | 触发条件 | 身份权威 | 角色 | 隔离单位 | 多租户 |
|---|---|---|---|---|---|
| 自托管 OSS | 默认；桌面或 `openmausbot serve` | 机器主人（loopback）+ 配对 | `admin` / `client` | 无（所有人共享 bot/记忆/配置） | 否 |
| My Cloud | `OMB_CLOUD_ROLE=home` | 外部 Admin 控制面签名配对 | owner（admin） | 一个主人 | 否 |
| Team Cloud | `OMB_CLOUD_ROLE=team` + `OMB_CLOUD_TEAM_*` | 外部 Admin 签名配对 + 名册复核 | `owner` / `admin` / `member` | 一台 Cloud 机器 = 一个团队 | 是（组织级） |
| 托管工作区 | 任意 `OMB_ADMIN_*` | 外部门户 `/api/handoff/*` | `admin` / `member` | 一个工作区 = 一个租户 | 是（组织级） |

这四种形态在本仓库（`personal-agent-ext/OpenMausBot/`）里对应哪几个已落地的目录，见 [4.6.1 本仓库已落地的三个部署目录](#461-本仓库已落地的三个部署目录)。

### 4.2 自托管：单所有者 + 多设备，不是多租户

自托管服务器里，"多人"只体现在三种受限形态：

- **多设备**：主人可以给多台电脑/手机配对，每台一个会话；`GET /api/auth/sessions` 列出、`DELETE` 踢掉；
- **访客/只聊天设备**：共享电脑链接的 `guest` 会话只有 `client` 作用域；会话记录里的 `audience` 字段区分 `own` / `guest`；
- **邮件 allow-list 用户**：`member` 邮箱得到 `client`，`admin` 邮箱得到 `admin+client`。

但**没有租户边界**：所有会话看到的是同一批 bot、同一份记忆、同一套设置；`client` 只是"不能改设置/不能管别人"的受限角色，不是"另一个租户"。服务器里也没有 `tenant_id` 之类的字段来分隔数据。

因此，准确说法是：**自托管是单租户（single-owner）部署模型，而不是多租户 SaaS**。

### 4.3 My Cloud：单主人，启动即清算

`server/cloud-owner.ts` 的注释把不变量写得很清楚：

> "An OMB Cloud home is personal: only the owner's devices connect, each with an admin session. **Every other stored session is revoked at every boot, its key recorded first, so no crash can ever make it the owner's.**"

`settleCloudOwnership()` 记录：

- `revokedKeys`：在这里被撤销过的 key，永远不属于任何人；
- `adoptedKeys`：历史 key 的一次性认领，保留"谁开了会话、级别、文件夹"；
- `provenKeys`：仍是已配对 admin 会话、或回答过卡片的 key，才参与 lend/memory/recall；
- `sharedSince`：第一次发现"主人之外的人"使用这台 Cloud 的时间，永不清除；
- `peopleChecked`：这台机器的记录已经查过一遍，当时没有发现别人。

被撤销者的会话、例程会变成"无主"（nobody's），而不是转给主人。这是单租户模型下最严格的"主人唯一"保证。

My Cloud 的登录由外部 Admin 发起，但 **Admin 自己从不持有会话**：它用 `OMB_CLOUD_BOOTSTRAP_SECRET` 对请求做 HMAC-SHA256 签名（覆盖 method、path+query、timestamp、nonce、body hash），时钟偏差容忍 300 秒，nonce 重放窗口 10 分钟；服务器验证签名后才 `createCloudPairing`。浏览器交接码 TTL ≤ 120 秒，普通配对码 ≤ 600 秒。Team claim 在 My Cloud 上会被拒绝（`not_a_team`），防止把团队身份塞进个人 Cloud。

### 4.4 Team Cloud：代码里真正的组织多租户层

Team Cloud 的语义是：**一台 Cloud 机器由多个人共用**。Admin（`openmaus-cloud`）创建它、邀请人、为每个人的配对签名；Cloud 服务器负责把"member claim"变成作用域、名册和隔离。

```mermaid
flowchart TB
  subgraph authority["外部身份权威"]
    AD["openmaus-cloud Admin<br/>邀请 / 角色 / 策略 / 席位"]
  end
  subgraph cloud["Cloud 机器"]
    API["OpenMausBot 服务器"]
    SR["SessionRegistry<br/>token / 作用域 / 撤销"]
    ROSTER["team roster 复核<br/>每 5 分钟"]
    POL["team-policy.json<br/>签名规则"]
    DEPT["department-access<br/>部门 / Lead"]
    TIER["team-tiers<br/>角色分层"]
  end
  subgraph members["成员"]
    M1["浏览器 / 桌面（member）"]
    M2["手机（member）"]
    O1["Owner / Admin"]
  end
  AD -->|"签名配对：member claim"| API
  AD -->|"签名策略"| POL
  AD -->|"名册签名问答"| ROSTER
  M1 --> API
  M2 --> API
  O1 --> API
  API --> SR
  SR --> ROSTER
  API --> DEPT
  API --> TIER
```

#### 4.4.1 角色与作用域

`server/cloud-team.ts`：

```ts
export type TeamRole = "owner" | "admin" | "member";

export function teamRoleScopes(role: TeamRole): Scope[] {
  return role === "member" ? ["client"] : ["admin", "client"];
}
```

对应产品语言：`owner` = Super admin，`admin` = Admin，`member` = User。Owner/Admin 拥有完整管理面；Member 只有 `client`，能聊天、用共享 bot、管自己的手机/主题/引擎登录，但不能改团队设置、不能管别人的 bot。

#### 4.4.2 Admin 签名的配对与"1 小时硬上限"

Team Cloud 的配对请求必须带 `member` claim（`{email, role}`，可选 `team.id` 必须匹配本团队）：

- `parseMemberClaim()` 校验邮箱格式、角色、团队 id；`team_mismatch` / `member_required` / `invalid_member` 都会被拒；
- 打开配对前先 `sessions.revokeMember(member.email, member.role)`，把同一个人旧角色/旧会话清掉，避免角色变化后旧会话仍带 admin；
- 会话作用域由 `teamRoleScopes(role)` 决定；
- `TEAM_SESSION_MAX_MS = 60 * 60_000`：无论怎么用，Team 会话从创建/确认起算最多 1 小时；`teamSessionExpiresAt()` 取 `min(proposed, createdAt + 1h)`。

这条"1 小时"是 Team Cloud 的**结构性安全属性**：成员资格是 Admin 的话，服务器不缓存"永远有效"的成员身份；即使 Admin 暂时联系不上，会话也会在一小时内自然结束。

#### 4.4.3 名册复核：每 5 分钟问一次 Admin

`server/cloud-team-roster.ts` 的注释：

> "every 5 minutes it asks the Admin, signed with its bootstrap secret, whether the people whose sessions were used in the last hour are still in the team, and at which role... A member found at their role keeps each session they use until an hour after its last use... **anyone the Admin no longer lists is signed out at once, at the next check.**"

```mermaid
sequenceDiagram
  participant C as Cloud 服务器
  participant R as SessionRegistry
  participant A as Admin
  loop 每 5 分钟
    C->>R: membersToVouch（最近 1 小时用过的成员）
    R-->>C: emails
    C->>A: POST team-member（HMAC 签名，最多 50 人）
    A-->>C: {email: role | null}
    alt 返回角色
      C->>R: vouchMember(email, role)
    else 返回 null
      C->>R: revokeMember(email)
    end
  end
```

失败模式是刻意 fail-closed 的：

- Admin 不可达：日志说明"会话在它们的小时点结束"，**不延长**；
- HTTP 404（旧版 Admin 没有这个接口）：同样按小时结束；
- 返回无法解析：不改变任何东西，会话仍在一小时内结束；
- 只有明确返回 `null` 才立即撤销；只有明确返回合法角色才续命。

#### 4.4.4 部门与 Lead：人员列表就是访问控制

`server/department-access.ts` 的设计很特别：**部门的人员列表不是"标签"，而是实时访问源**。

- 匹配键是小写邮箱；只有**组织成员**（`team-people.ts` 名册）才算数；
- 部门成员对部门内所有 bot 及部门群拥有 `chat`；Lead 拥有 `edit`，并能管理部门人员与简报；
- 什么都不写到 bot 上：列表在检查时读取，所以后来加入的 bot 自动被覆盖，被移出列表的人立刻失去访问；
- 个人的 default bot 和 hidden bot 不被部门覆盖；对所有人开放的 bot 保持原样；
- 安全不变量："**bots reach each other, and share a room, only with the same audience**"——部门成员不能通过一个他能看到的 bot，读到另一个他看不到的 bot 的话。

`team-people.ts` 维护 `team-people.json`：Admin 配对过的成员（`email`、`role`、`firstSeenAt`、`lastSeenAt`、`leftAt`），上限 500 人；`seen` / `left` / `has` / `list` / `everyone` 是名册操作的原语。

#### 4.4.5 角色分层（tiers）与签名策略（policy）

`server/cloud-team-policy.ts` 从 Admin 拉取一份**HMAC 签名**的团队规则，缓存为 `team-policy.json`（0600，不进备份），每 5 分钟刷新：

- 签名上下文：`omb-team-policy-v1\n<machineId>\n<timestamp>\n<nonce>\n<bodyHash>`；
- 规则字段：`allowedEngines`、`allowedApps`、`allowedMcpServers`（`"team"` 或列表）、`allowedComputers`（`cloudDesktop | vps | memberComputer`）、`remoteAccess`（`allowed | off`）、`requireFreshPolicy`、`coordination`、`tiers`；
- `tiers`：每个角色层允许的 apps / engines / models，按人分配，最多 20 层、5000 人；未知 tier 默认 `NO_APPS`；
- 安全不变量：**规则只收紧，不放宽**（除了 bot 的 `coordination.also`，且它只在 Admin 最近确认过规则时有效）；未知字段直接拒绝；解析失败保留上一份 good 规则；Admin 不可达时已生效的规则继续生效；`requireFreshPolicy` 为真时，最近一次成功拉取超过 15 分钟就拒绝新回合；
- `remoteAccess: "off"` 会关闭成员手机/浏览器的远程访问路径（`closeMemberPhones()` / `closeMemberBrowsers()`）。

恢复备份时也遵守这条：备份里不含 `team-policy.json`，恢复后的 Cloud 重新向 Admin 要规则。

#### 4.4.6 席位与许可证

- `server/routes/seats.ts`：`seatCount(list, sessions)` 从 allow-list 与会话邮箱统计"人"；**配对码设备算一个人（服务器主人），除非已知管理员**；API token 不算人；统计结果注册为 licence 的 seat source。
- `server/routes/license.ts`：`GET /api/license` 只对 owner/admin 或持有 `LICENSE_PROOF_HEADER` 摘要的连接器开放；**永远不返回许可证 key**，连接器只拿到六个状态字段。
- 这把"团队有多少人"与"许可证允许多少人"连在一起，但仍然是**一台机器一个团队**的模型。

#### 4.4.7 数据隔离：私聊、共享聊天、记忆分层

`docs/team-cloud.md` 定义了产品级隔离：

- **私聊**：每个人与 bot 的私聊只属于本人；共享 bot 的公共聊天对所有能看到该 bot 的人可见；已读标记按人记录；支持群聊；
- **记忆分层**：团队记忆、群聊记忆、个人记忆；"About you" 是私有的；个人资料的名字/头像对团队可见；
- **离开团队**：删除该人的私聊与私有数据；备份不包含这些私聊数据；
- **连接**：团队连接 vs 个人连接；个人连接不允许进入团队（`personalConnectionRefusal`）；Claude 订阅按人；团队 Claude 用 Admin 的 API key；登录（saved logins）在团队里只有管理员能保存（`memberLoginRefusal`）；
- **个人搬入**：`personalMoveRefusal` 明确禁止把个人电脑的一次性搬入带进团队。

这些规则由服务器在会话/路由层执行，而不是靠 UI 隐藏。

### 4.5 托管工作区：外部门户 + 每请求复核

当设置了 `OMB_ADMIN_URL`、`OMB_ADMIN_WORKSPACE`、`OMB_ADMIN_MEMBERSHIP` 中任意一个，`hostedWorkspaceConfigured()` 为真：

- 配置必须完整且严格：Admin 与租户源站都得是 **HTTPS 精确 origin**；workspace slug 匹配 `^[a-z][a-z0-9-]{1,30}$`；membership 只能是 `local | portal`；
- 必须加载企业层（`OMB_ENTERPRISE_DIR` 或仓库/镜像内的 `enterprise/`）；缺 hook 时 `createWorkspaceAccess()` 返回 null，服务器**拒绝**托管访问，绝不回退到邮件/二维码；
- `workspaceMembership()` 返回 `authority: "portal" | "local"`；只有 `portal` 模式才把成员管理委托给门户；`local` 模式仍保留本地 allow-list 收窄。

**登录流程**（`enterprise/server/workspace-access.ts`）：

```mermaid
sequenceDiagram
  participant B as 浏览器
  participant O as OpenMausBot 工作区
  participant A as Admin / 门户
  B->>O: GET /api/auth/hosted/start
  O->>O: 生成 state + verifier（各 32 字节）；写 __Host-…_handoff Cookie
  O-->>B: 302 admin/connect?workspace&state&challenge=sha256(verifier)
  B->>A: 登录/授权
  A-->>B: 回调 code
  B->>O: GET /api/auth/hosted/callback?code&state
  O->>O: 校验 state / Cookie / proof 格式；先消费 pending
  O->>A: POST /api/handoff/consume {code, verifier}
  A-->>O: identity {email, role}
  O->>O: issuePortal：userId = portal:<grant>
  O-->>B: Set-Cookie 会话
  B->>O: 每个后续请求
  O->>A: POST /api/handoff/check {grant}
  A-->>O: 仍有效 / 已失效
```

细节：

- `state` 与 `verifier` 各 32 字节；回调 Cookie 是 `__Host-<sessionCookie>_handoff = state.verifier`，`Secure`、Path=/；
- 授权 URL 用 `challenge=sha256(verifier)`（PKCE 风格），`verifier` 留在服务器；
- 回调校验 state、Cookie、43 字符 base64url 的 `code`/`grant`/`proof`；**先删除 pending 再发 backchannel**，包括失败情况；
- 门户返回的 `identity` 只接受 `role: "admin"` → `["admin","client"]` 或 `role: "member"` → `["client"]`，并校验邮箱格式；
- `issuePortal()` 生成 `userId = portal:<grant>`、`membershipAuthority = "portal"` 的会话；本地 allow-list 收窄默认仍然生效，只有 `OMB_ADMIN_MEMBERSHIP=portal` 才允许把成员资格完全交给门户；
- **每个** 会话请求都会 `authorize()` → `/api/handoff/check {grant}`：
  - 门户返回 401 / 身份不匹配 / 作用域变少 → **撤销会话**；
  - 门户 5xx / 超时 → **503，但不撤销**（把故障当故障，不把故障当除名）；
  - 租户 host 不匹配 → 403；
  - 协议版本不兼容 → 409（可恢复的部署漂移，不是撤销）；
  - `revalidate()` 还会定期复核所有 observed 会话。
- `handlePublic` 只处理 `/`、`/pair`、`START`、`CALLBACK` 四个公开入口；`/pair` 一律重定向到门户 start；本机 owner 访问 `/` 时例外放行（本地管理）。

### 4.6 一张表看清"单租户"与"组织多租户"的差别

| 能力 | 自托管 OSS | My Cloud | Team Cloud | 托管工作区 |
|---|---|---|---|---|
| 多个真实的人 | 有限（访客/邮件成员） | 否（主人） | 是 | 是 |
| 角色 | admin / client | owner | owner / admin / member | admin / member |
| 成员资格权威 | 本地 allow-list（可选） | 外部 Admin | 外部 Admin + 名册复核 | 外部门户 + 每请求复核 |
| 数据隔离 | 无（共享） | 单主人 | 按人/部门/受众 | 按人/工作区 |
| 租户边界 | 无 | 一台个人 Cloud | 一台团队 Cloud | 一个工作区 |
| 策略/席位 | 无 | 无 | 签名策略 + 分层 + 席位 | 门户 + 本地收窄 |
| **本仓库对应目录** | [`deploy-local/`](../deploy-local/)（单机）<br>[`deploy-local-fleet/`](../deploy-local-fleet/)（多工作区）<br>[`deploy-remote-fleet/`](../deploy-remote-fleet/)（多工作区 Docker 版） | 无（需云厂商 provision） | 无（需云厂商 provision） | [`deploy-local-hosted/`](../deploy-local-hosted/) |

最后一行是本仓库（`personal-agent-ext/OpenMausBot/`）里**已落地的部署目录**与上表四行的对应关系，展开见 4.6.1。

### 4.6.1 本仓库已落地的三个部署目录

| 目录 | 落在哪一行 | 身份权威 | 角色 | 租户边界 |
|---|---|---|---|---|
| [`deploy-local/`](../deploy-local/) | **自托管 OSS**（第 1 行） | 机器主人（loopback）+ 配对码 | `admin` / `client` | 无（单所有者） |
| [`deploy-local-fleet/`](../deploy-local-fleet/) | **自托管 OSS × N**（第 1 行的多实例版） | 本地 allow-list（邮箱 OTP）+ 配对码 | `admin` / `client`（每个 workspace 各一份） | **有**：每 workspace 一台专属实例（OS 账号 + nftables） |
| [`deploy-local-hosted/`](../deploy-local-hosted/) | **托管工作区**（第 4 行） | 外部门户 handoff v1（`/connect` → `callback` → `/api/handoff/consume` → 每请求 `check`） | `admin` / `member` | **有**：一个工作区 = 一个租户 |

三点必须说清的边界：

- **My Cloud 与 Team Cloud 本地拿不到**。两者都要求 `OMB_CLOUD_ROLE` / `OMB_CLOUD_MACHINE_ID` / `OMB_CLOUD_ADMIN_URL` / `OMB_CLOUD_BOOTSTRAP_SECRET` 四个变量齐全（`server/cloud-home.ts:20`），且必须由云厂商 `openmaus-cloud` provision 机器与签名配对；本地 compose 没有任何 `OMB_CLOUD_*`。
- **fleet ≠ Team Cloud**。fleet 提供的是"每租户一台专属实例"的**隔离**（独立 OS 账号、独立端口、独立数据目录、独立子域名、nftables 回环隔离；Docker 版见 `deploy-remote-fleet/`），但**没有组织控制面**：成员靠 `sudo ./users.sh <slug> add|remove <email>` 手工维护 allow-list，没有 Admin 签名、没有 `owner/admin/member` 三角色、没有 5 分钟名册复核、没有 1 小时 Team 会话上限、没有部门/Lead、没有签名策略与席位。它的 README 自己写明："fleet 不会替代 hosted 的账号、计费和 entitlement 校验；它只是把多个 OSS 工作区安全地放在一台机器上。"
- **fleet 里每个 workspace 的身份模型仍是第 1 行**。`deploy-local-fleet/` 与 `deploy-remote-fleet/` 目录里没有任何 `OMB_ADMIN_*` / `OMB_CLOUD_*`，只有 `OMB_SIGNIN_SMTP_URL` / `OMB_SIGNIN_SMTP_FROM`（`deploy-local-fleet/deploy.sh:238`、`deploy-remote-fleet/create.sh:163`）；登录是邮箱验证码或本机配对，不是门户。

另外提醒一个与本表第 1 行有关的细节：`deploy-local/` 的 Caddy 通过 **Unix socket** 反代（见 1.4），服务器把来自 Caddy 的连接判为 IPC peer → `isProxied()` 为真 → **连宿主机上打开 `http://127.0.0.1:8080` 也不算 loopback owner**，所有人都必须走 `./pair.sh` 的配对链接。它是"自托管 OSS 形态 + 被主动关掉 loopback 捷径"，仍属第 1 行，不是第 4 行的 hosted。

---

## 5. 与经典多租户 SaaS 的差异

### 5.1 概念对照

| 维度 | 经典共享库多租户 | OpenMausBot 的组织层 |
|---|---|---|
| 租户标识 | 每行数据带 `tenant_id` | 一台 Cloud 机器 / 一个工作区就是一个租户 |
| 数据隔离 | 查询过滤器 + 行级安全 | 独立实例 + 每会话身份 + 部门受众 |
| 身份权威 | 中央用户表 / IdP | 外部 Admin（Team Cloud）或门户（hosted workspace） |
| 成员解析 | 登录时解析一次，JWT 带 claim | Team：1 小时硬上限 + 5 分钟名册复核；门户：每请求 check |
| 角色 | RBAC 表 | `owner/admin/member` 或 `admin/member` + 部门 Lead + tier |
| 开通 | 创建 tenant 记录 | Admin 创建 Cloud/工作区并签名配对 |
| 计费 | 按租户/席位 | 许可证席位，`/api/seats` 统计人 |
| 故障模式 | 通常继续信任旧 token | 名册/门户不可达时**收紧**（会话按小时结束 / 503） |

所以更准确的说法是：**OpenMausBot 的 OSS 服务器是单租户的"个人 Agent 主机"；Team Cloud 与托管工作区在它之上加了一层"组织多租户控制面"，采用 instance-per-tenant 的隔离方式。**

### 5.2 fail-closed 清单

这套实现最值得学习的地方，是几乎每个不确定点都选择了"收紧"：

- loopback 信任值不认识 → `service`，只给 `SERVICE_ALLOW`；
- 会话凭据无效 → 401，**不回退**到 loopback owner；
- 托管工作区配置了但没有企业层 → 拒绝，不回退邮件/二维码；
- 门户故障 → 503，不当作成员被移除；
- Admin 名册不可达 → 会话在 1 小时点结束，不延长；
- 策略文档解析失败 → 保留上一份 good 规则；未知字段 → 拒绝；
- 配对码一次性、只存摘要、失败锁定、重放窗口；
- token 只显示一次、只存 sha256、不打印、不从命令行参数接收；
- 端口只监听回环；跨代理/IPC/非回环 TCP 一律不算 owner；
- 流票据短命、限量、不续期。

---

## 6. 关键源码索引

| 主题 | 文件 | 关键内容 |
|---|---|---|
| 请求认证总入口 | `server/request-auth.ts` | `RequestAuth`、`resolveRequestAuth`、`isProxied`、`fromBrowser`、`CLIENT_ALLOW`、`SERVICE_ALLOW`、`ownerOrAdmin`、Cookie 序列化 |
| 认证路由编排 | `server/index.ts` | `/api/auth/pair`、`/api/pair`、`/api/auth/pairing`、`/api/auth/sessions`、hosted workspace 的 403 拦截、每请求 `workspaceAccess.authorize` |
| 会话与配对 | `server/sessions.ts` | `openPairing`、`exchange`、`issue`、`issuePortal`、`authenticate`、`renew`、`revokeMember`、`revalidateEmailSessions`、`leftTeam`、流票据、锁定参数 |
| loopback 信任 | `server/request-auth.ts` | `resolveLoopbackTrust`、`LOOPBACK_SCOPES`、`SERVICE_SCOPES`、"Browsers never get loopback trust" |
| 邮件登录 | `server/account-signin.ts`、`server/routes/email-sign-in.ts` | allow-list 解析、OTP 后端、`issue` 普通会话、Cloud home 禁用 |
| CLI 登录 | `server/headless/login.ts`、`server/routes/cli-login.ts` | 端口探测、直连配对、verifier/challenge、Allow 卡片、轮询、Keychain/0600 |
| Team 角色 | `server/cloud-team.ts` | `teamRoleScopes`、`parseMemberClaim`、`TEAM_SESSION_MAX_MS`、`teamSessionExpiresAt` |
| Team 名册 | `server/cloud-team-roster.ts`、`server/team-people.ts` | 5 分钟复核、`membersToVouch`、`vouchMember`、`revokeMember`、500 人名册 |
| Team 策略 | `server/cloud-team-policy.ts`、`server/team-tiers.ts` | 签名、刷新、只收紧、`allowed*`、`remoteAccess`、`requireFreshPolicy`、tiers |
| 部门/Lead | `server/department-access.ts` | `departmentLevel`、`leadsDepartment`、`audienceOf`、`mayOpenDepartmentGroup` |
| 团队 bot 归属 | `server/routes/team-owners.ts` | `reports-to`、管理员改任意 bot、成员只能移交自己的 |
| 席位/许可 | `server/routes/seats.ts`、`server/routes/license.ts` | 人数统计、许可证 proof、永不返回 key |
| My Cloud | `server/cloud-home.ts`、`server/cloud-owner.ts` | `OMB_CLOUD_*` 全有或全无、HMAC 签名、nonce/时钟、启动清算 |
| Team 配对 | `server/cloud-home.ts` | `createCloudPairing`、member claim、`revokeMember`、浏览器/普通 TTL |
| 托管工作区 | `server/enterprise.ts`、`enterprise/server/workspace-access.ts` | 配置校验、企业层要求、start/callback、`issuePortal`、每请求 check |
| 共享电脑 | `server/routes/share-computer.ts` | `audience: own/guest`、guest 永不 admin、`homeAddress` |
| 产品语义 | `docs/team-cloud.md` | 角色、私聊/共享、部门、记忆、规则、连接、离开团队 |

---

## 7. 如何自行核对

在源码根目录执行：

```bash
# 认证决策与白名单
sed -n '1,120p'  server/request-auth.ts
sed -n '740,860p' server/request-auth.ts
grep -n "CLIENT_ALLOW\|SERVICE_ALLOW" server/request-auth.ts

# 配对码与会话生命周期
sed -n '20,60p'   server/sessions.ts
grep -n "openPairing\|exchange\|renew(\|revokeMember\|issuePortal" server/sessions.ts

# Team Cloud 的角色、名册、策略
cat server/cloud-team.ts
sed -n '1,90p' server/cloud-team-roster.ts
sed -n '1,90p' server/cloud-team-policy.ts
cat server/department-access.ts

# My Cloud 与托管工作区
sed -n '1,60p' server/cloud-owner.ts
sed -n '90,140p' server/enterprise.ts
sed -n '1,50p' enterprise/server/workspace-access.ts

# 本机部署为什么必须配对
grep -n "isProxied\|ipcPeer" server/request-auth.ts
```

如果需要用运行时验证，建议在**隔离的测试数据目录**里启动一个临时服务器（例如 `OMB_DATA_DIR=$(mktemp -d) OMB_PORT=18899`），再观察：

- `GET /api/auth/session` 在回环直连与经 Caddy 两种路径下的 `kind` / `trust`；
- `POST /api/auth/pairing` 的 `expiresAt`、`url`、`inviteUrl`；
- `GET /api/auth/sessions` 的设备列表与撤销效果。

不要在生产数据目录上做这些实验，也不要把配对码、token 或 `OMB_CLOUD_BOOTSTRAP_SECRET` 贴进聊天/日志。

---

## 8. 一句话总结

**登录**：OpenMausBot 用"回环即机器主人"解决本机信任，用"一次性配对码 → 长期会话"解决远程信任，用"邮件 OTP / CLI 卡片 / 门户交接"提供可选入口；所有会话都只是带作用域的本地记录，token 只存哈希。

**多租户**：自托管版本是**单所有者**（多设备、访客、邮件成员，但没有租户隔离）；Team Cloud 和托管工作区才是**组织级多租户**——身份和成员资格由外部 Admin/门户掌握，服务器通过角色、1 小时会话上限、5 分钟名册复核、部门/Lead、签名策略和席位来执行隔离。它不是一个共享库的 SaaS，而是"每团队一台专属实例 + 外部控制面"的 silo 多租户。
