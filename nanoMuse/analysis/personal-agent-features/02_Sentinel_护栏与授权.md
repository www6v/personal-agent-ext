# 02 · F1 Sentinel：先问再做（护栏与授权）

> 代码：`nanomuse/sentinel/{gate.py,policy.py,grants.py,audit.py}`、`nanomuse/vault/vault.py`、`nanomuse/sandbox.py`、`nanomuse/tools/base.py`
> 文档：`docs/sentinel.md`
> 同构实现：Android `io/github/nanomuse/guard/{RiskGate,RiskPolicy,ShellGuard,BrowserGuard,Grants,TapWords,DeviceCredential}.kt`；桌面 `harness/dsh-nanomuse/src/{admit,actions,phone-approvals,hands-check}.ts`

## 1. 为什么这是「个人 Agent 独有」

通用框架里安全是可选中间件；在 personal agent 里它是**产品定义**：一个能删你文件、替你发消息、动你钱的助手，如果不能解释「它为什么停下来问我」，就没人敢用。nanoMuse 借用 Meta Muse 的 *Sentinel* 概念，把它做成一个独立模块，并且**Agent 不执行任何工具**——`MuseAgent.run()` 只把 `ToolCall` 交给 `Sentinel.guard()`，由 Sentinel 完成裁决、审批、密钥解析、执行、脱敏、审计。

三条设计取舍值得记住：

1. **裁决与执行同一处**：`guard()` 既做策略，又做 vault 替换和 redact，避免「策略放行后执行环节偷偷带出密钥」。
2. **授权是能力，不是情绪**：记住的不是「允许 shell」，而是 `shell:git`、`send_email:alice@example.com`、`web_fetch:example.com`、`browser:booking.com`。
3. **模式不能压过危险**：`auto` 模式仍受 `deny_tools`、deny 规则、污点升级、warning 升级约束——这是「无人值守后台 run」能成立的前提。

## 2. 裁决顺序

```mermaid
flowchart TD
    A["ToolCall 到达 guard()"] --> A0{"参数没解析成功<br/>__raw__ ?"}
    A0 -->|是| A1["safe_execute 直接失败<br/>告知模型修正"]
    A0 -->|否| B["tool.assess(args)<br/>→ risk / summary / warnings / target / egress_target"]
    B --> B1{"assess 抛异常?"}
    B1 -->|是| B2["一次失败调用<br/>模型可改正，不结束回合"]
    B1 -->|否| C["key = grant_key(tool, target)"]
    C --> D1{"1. 命中 deny_tools?"}
    D1 -->|是| DENY["DENY"]
    D1 -->|否| D2{"2. 命中 sentinel.rules<br/>（tool glob + 参数 glob）?"}
    D2 -->|deny 规则| DENY
    D2 -->|allow/ask 规则| E["记下 decision（from_rule）"]
    D2 -->|无| D3{"3. always_allow_tools /<br/>always_ask_tools?"}
    D3 -->|命中| E
    D3 -->|无| D4["4. risk × mode<br/>ask: sensitive→ask<br/>strict: moderate+→ask<br/>auto: allow"]
    D4 --> E
    E --> F{"5. 会话已污染 且<br/>本次 egress 到白名单外/未知?"}
    F -->|是| ASK1["升级为 ASK（tainted_ask=true）<br/>任何模式都压不住"]
    F -->|否| G{"6. 带 warning?<br/>rm -rf / sudo / curl|sh / 支付词"}
    G -->|是| ASK2["升级为 ASK<br/>只有显式 allow 规则能覆盖"]
    G -->|否| H{"decision"}
    ASK1 --> I
    ASK2 --> I
    H -->|ALLOW| EXE
    H -->|DENY| DENY
    H -->|ASK| I{"已有 grant 匹配 key?"}
    I -->|"auto 且非升级项"| EXE
    I -->|命中| EXE
    I -->|未命中| J["生成审批卡 → ui.ask_approval()"]
    J --> K{"人的答复"}
    K -->|Deny| DENY
    K -->|Once| EXE
    K -->|"会话/重启/24h/Always"| L["GrantStore.add(scope,key,conversation)"] --> EXE
    EXE["vault.resolve(args) → 执行（可能在 bwrap 沙箱内）"] --> M["reads_private_data → taint(会话)<br/>输出 redact 密钥 → audit.jsonl"]
    M --> N["ToolResult 回给 Agent"]
    DENY --> O["ToolResult('Sentinel blocked…')<br/>并告知模型不要重试同一调用"]
```

风险分级（`tools/base.py` 的静态 `risk` + 各工具 `assess()` 动态上调）：

| 级别 | 含义 | 代表 |
|---|---|---|
| `safe` | 可逆、本地 | `files`（工作区内）、`goals/reminders/triggers` 的读与步骤记账、`contacts` 查询、`skills` list/use、`phone_screen`、`computer_screen` |
| `moderate` | 出网或改状态 | `web_fetch`、`web_search`、`python_execute`、`read_emails`、`browser`、`remember`/`forget`、`phone_act`、`goals/reminders/triggers` 的 create |
| `sensitive` | 难以撤销或对外可见 | `shell`、`send_email`、`skills` save/remove（技能=长期指令，写入永远要问） |

## 3. 能力化授权（grants）

```mermaid
graph LR
    subgraph Key["grant_key = 工具 : 目标"]
        k1["web_fetch:example.com"]
        k2["shell:git"]
        k3["send_email:alice@example.com"]
        k4["browser:booking.com"]
        k5["computer_app:com.tencent.xin"]
        k6["remote_control:pc-8f2a…"]
    end
    subgraph Scope["scope 生命周期"]
        s1["once 只此一次"]
        s2["conversation 会话存续<br/>（删/清会话即失效，不跨重启）"]
        s3["session 进程重启前"]
        s4["24h 落盘 approvals.json 带过期"]
        s5["always 落盘直到撤销"]
    end
    Key --> Match["GrantStore.match(key, conversation_id)"]
    Scope --> Match
    Match --> UI["App『Permissions』列表 / DELETE /api/approvals/grants/{key} / 控制台 /forget-approvals"]
```

实现细节（`grants.py` + `gate.grant_options()`）：

- **带 warning 的调用只给 `once`**：`rm -rf`、`sudo`、`curl | sh`、支付词命中的点击，永远逐次问。
- **目标未知且会出网的任意代码**（`python_execute` 联网、MCP 工具）最多给 `once` / `conversation`，绝不给常驻授权。
- **shell 的 `conversation` 是唯一的例外**：一个任务此刻要 `git`、下一刻要 `ls`/`wc`，所以「本会话」覆盖整个 shell 工具；但**目标（收件人、主机）仍然逐个绑定**。管道 `git status | head` 需要每个程序都被覆盖（批准时分别授予）。
- `active()` 按当前 `TaskContext.conversation_id`（contextvar）过滤，因此「隔壁会话读过邮件」不会让本会话变严——但也**不会**放松。
- 卡片超时：`server.approval_timeout`（默认 1 小时）→ 视为拒绝；服务重启时仍 pending 的卡片标记为 expired（背后的 run 已经没了）。
- 审批卡在等待时，Agent 仍接受新消息（不阻塞整个服务）。

Android 侧同构：`Grants.kt` 的 `GrantScope.SESSION/ALWAYS`，`ALWAYS` 落 `minis-global/nanomuse/grants.json`；**支付是最高档**——「记住并下次自动执行」只对单个 app/站点开放，且需要**锁屏凭据（指纹/面容/PIN）**确认（`DeviceCredential.kt`），并且每次用它支付都会在聊天里说出来。

## 4. 污点追踪（taint）：对抗提示注入的实用防线

```mermaid
stateDiagram-v2
    [*] --> Clean: 新会话
    Clean --> Tainted: 调用 reads_private_data 工具<br/>read_emails / recall / contacts /<br/>phone_screen / 工作区外文件 / MCP
    Tainted --> Tainted: egress 到白名单外主机 → ASK<br/>（auto 也不放行，卡片显示目的地）
    Tainted --> Clean: /reset 或 删除/清空该会话
    note right of Tainted
      · 按会话保存，仅内存，不跨重启
      · 不跟随跨会话流动的数据（记忆、工作区文件）
      · egress_allowlist 默认含搜索/Wikipedia/GitHub/PyPI
      · 用户自己在设置里配的搜索服务视同白名单（模型改不了）
    end note
```

配套的网络边界：`web_fetch` 对**每一跳重定向**都拒绝 loopback / link-local / 私网 / CGNAT（100.64.0.0/10）/ 云元数据地址（IPv4 与 IPv6）。已知局限也写在文档里：DNS rebinding、`shell:curl` 的常驻授权、审批疲劳。

## 5. Vault：模型永远看不到密钥

```mermaid
sequenceDiagram
    participant Cfg as config.toml / 连接器设置
    participant V as Vault（Fernet, vault.enc + vault.key 0600）
    participant S as Sentinel
    participant T as 工具/连接器
    participant M as 模型

    Cfg->>V: 写入 EMAIL_PASSWORD 等（nanomuse vault set）
    Cfg->>T: 连接器持有 "{{vault:EMAIL_PASSWORD}}" 占位符
    M->>S: tool call（参数里若出现 {{vault:NAME}}）
    alt 工具未声明 accepts_secrets（所有内置工具都没有）
        S-->>M: 拒绝并说明原因（不以字面量执行）
    else 自定义工具声明 accepts_secrets
        S->>V: 审批通过后立即 resolve
        V-->>T: 真实值
    end
    T-->>S: 输出
    S->>S: 命中任何密钥 → 替换为 [REDACTED:NAME]
    S-->>M: 脱敏后的结果
```

外加**子进程环境变量清洗**：`shell` / `python_execute` 启动的子进程会去掉名字像凭据的变量（`*KEY*`、`*TOKEN*`、`*SECRET*`、`*PASSW*`、`*CREDENTIAL*`、`*AUTH*`、`*COOKIE*`、`*SESSION*`）、`NANOMUSE_*`、`AWS_*`、`AZURE_*`、`GOOGLE_*`、`GH_*`、`GITHUB_*`、`NPM_*`、`SSH_AUTH_SOCK`；编码 CLI 只额外拿到自己的账号变量。这样「模型写的代码读 `os.environ` 偷自己的 API key」这条路被堵死。

## 6. 沙箱：没有云 VM 时的次优解

Meta Muse 给每个用户一台云 VM；nanoMuse 跑在你自己的机器上，于是在 Linux 上用 **bubblewrap** 给每次 `shell`/`python_execute` 建独立命名空间：

```mermaid
graph TB
    subgraph Box["bwrap 命名空间（每次调用一个）"]
        W["工作区 + agent.extra_roots<br/>唯一可写"]
        RO["/usr /etc /opt /var 只读<br/>/tmp 私有 · /proc /dev 全新"]
        PY["运行时所在 Python 目录（只读）<br/>保证同解释器同依赖"]
        SK["技能目录（只读）<br/>技能的脚本可跑"]
        SH["[sandbox] share_read_only: ~/.nvm 等<br/>share: ~/.lark-cli 等可写状态"]
        NONET["默认无网络<br/>仅 loopback"]
    end
    OUT["你的 home：不存在<br/>→ vault / data_dir / ssh key / 云凭据 / 浏览器 profile 都看不见"]
    Box -.被隔离.- OUT
    NET{"assess 判定需要网络?<br/>命令含 curl/wget/pip/git/ssh/npm/docker/URL<br/>或脚本 import requests/httpx/socket<br/>或显式 network=true"}
    NET -->|是| EGR["视为 egress 调用<br/>走同样的审批"]
    NET -->|否| NONET
```

- `[sandbox] mode = auto | bwrap | off`；macOS/Windows/多数 Docker 里不可用 → 退回「清洗环境变量 + 工作区为 cwd」，并在 *Settings → Safety* 明说。
- 沙箱改变了 `shell` 的 egress 语义：有沙箱时只有「拿到网络的命令」算 egress，因此读过邮件后跑一个 `ls` 不会因为污点而被问（但它仍是 `sensitive`，`ask` 模式下照样问）。
- Ubuntu 24.04 的 `apparmor_restrict_unprivileged_userns=1` 会让 bwrap 失败或只能放弃网络隔离，`nanomuse doctor` 会指出并给出 apparmor profile 修法。
- **无沙箱时 `python_execute` 一律 `sensitive`**（静态检查是唯一的墙）。

## 7. hand_over：把屏幕交还给人

密码、验证码、CAPTCHA、支付确认永远由人输入。实现是一个「持有（hold）」状态机：

```mermaid
sequenceDiagram
    participant OP as operator（手机/电脑/浏览器）
    participant S as Sentinel/Holds
    participant U as 人
    OP->>S: action=hand_over(reason) 或 焦点在密码框自动触发
    S->>U: "Your turn: <reason>" 卡片 + Done 按钮（聊天里 + 胶囊上）
    Note over S: 该 thread + 该 tool 的后续动作全部等待（最多 10 分钟）
    U->>U: 自己输入密码/验证码/确认支付
    U->>S: Done（或 POST /api/holds/{id}/done）
    S->>OP: 重新截图 + 提示「用户接管过，重新看」
    OP->>OP: 继续下一步（不重做人已做的事）
```

人也可以主动接管：卡片上的 *Take over*、`POST /api/holds {thread,tool,reason}`；`GET /api/state` 列出未关闭的 hold。Android 侧 `BrowserGuard` 直接把「向密码/验证码字段输入」判为 **Refuse**（返回 `[nanoMuse handoff]` 前缀让聊天层把浏览器弹到前台）。

## 8. 审计与可解释性

- 每条用户消息、模型回合、裁决、审批、工具调用与结果都追加进 `<data_dir>/audit.jsonl`（UTC 时间戳）：`nanomuse audit -n 50` / `--json`；App 的 Activity 面板读同一份文件。
- `_note("approval.result", …)` 同时把「谁结掉了这个问题」（policy / auto / grant / person / 超时）与等待时长写进事件流，用于运营端聚合（不含会话内容）。
- 溯源：`Incoming.run ∈ {person, schedule, feed, goal, hub}` 随每次模型调用上报，于是「这条是谁发起的」在 relay 侧可查、可统计。

## 9. 与其它特性的接口（它为什么是收口）

| 调用方 | 交给 Sentinel 的东西 | 得到的东西 |
|---|---|---|
| Hands（F6/F7） | `phone_act`/`computer_act` 的 `label`（operator 自己那句 Action）+ 可选无障碍元素文本 | 「两者取严」的裁决；敏感词 → sensitive+warning → 只给 once |
| Hub（F9） | 远端 `shell` 在**发起端**先过本地 guard；`task` 的审批以 `event{stage:approval}` 回到发起设备 | `grant_key` 让「记住」在两端语义一致 |
| 调度器（F4） | 后台 run 用 auto 模式 | 危险动作/污染外发仍变成 Feed 里的卡片；`nanomuse daemon` 无人时应答为「拒绝并说明」 |
| 渠道（F12） | 飞书/钉钉/企微/Telegram 里的消息 | 同一张审批卡变成聊天里的卡片，回复「允许/拒绝」即答复 future |
| 记忆（F2） | `remember`/`forget` 是 moderate | 因为「记住什么会塑造之后每一回合」，strict 模式下建立常驻工作要先问 |
| 技能（F8） | `skills save/remove` 是 sensitive | 技能是长期指令，写入永远要问（防投毒） |
