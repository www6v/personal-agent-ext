# 05 · F9 Hub 跨设备 与 F10 会话同步·数据主权

> 代码：`nanomuse/hub/{client,service,actions,profile}.py`、`nanomuse/tools/devices.py`、`nanomuse/sync/{engine,client,mention}.py`、`nanomuse/cloud.py`、
> `cloud/nanomuse_cloud/{hub,sync,record,profile?}.py`
> 文档：`docs/hub.md`、`docs/sync.md`、`docs/every-device.md`、`docs/cloud.md`、`docs/privacy.md`
> 端上：Android `io/github/nanomuse/{hub,reach,sync,account}/`、iOS `NanoMuseHub.swift` 等、桌面 `harness/dsh-nanomuse/src/{hub,actions,sync,profile,record}.ts`

## 1. 拓扑：每台设备都是一个完整的 Muse

```mermaid
graph TB
    subgraph Acc["一个 nanoMuse Cloud 账号"]
        P["手机（Android / iOS）<br/>APK 内跑 Alpine rootfs + proot<br/>手 = 手机 App 与无障碍服务"]
        C["电脑（nanoMuse Desktop）<br/>Electron + dsh 插件 + Python 运行时<br/>手 = shell / 屏幕 / 编码 agent"]
        W["Web 控制台 /app<br/>没有自己的手，是其余设备的前门"]
        P2["另一台手机 / 电脑"]
    end
    R["relay /v1/hub<br/>只路由同账号的帧，不看任务内容<br/>（可自建：scripts/self-host.sh --local）"]
    P <-->|"一条出站 WebSocket"| R
    C <--> R
    W <--> R
    P2 <--> R
    R <-.->|"REST /v1/sync/* 会话文本"| C
    R <-.->|"/v1/me/profile 名字·脸·连接器"| P
```

关键点：**设备上什么都不监听**，不需要端口转发或同一 Wi-Fi；跨网络可用。加入一台电脑的唯一方式是装 nanoMuse Desktop 并用同一账号登录（早期通过局域网配对的主机脚本已删除）。

## 2. 帧协议

```
→ hello    {device:{id,name,kind,os,version,actions[],llm?}}     kind: phone|computer|web
← welcome  {device_id, devices[], server:{version,frame_limit,time,features?}}
← devices  {devices:[{id,name,kind,os,version,actions,online,last_seen,controllable,ip}]}
→ call     {id, to, action, args}      ← call {id, from, action, args}
→ event    {id, body}                  ← event {id, from, body}      （某个 call 的进度）
→ event    {to, body}                  ← event {from, body}          （无 id = 推送，relay 0.31）
→ result   {id, ok, body|error, message}
← error    {code,message,id?}  device_offline · not_controllable · self_call · duplicate_call
                               unknown_call · timeout · too_large · rate_limited · bad_frame
                               · device_online · bad_key · bad_device
← profile  {rev, device}    ← sync {what:"conversations",cursor,from}    ← working {cid,from,device_name,working,at,state?,detail?}
```

工程约束（都是真实运维里踩出来的）：帧大小 `HUB_FRAME_LIMIT`、60 帧/8MB 每秒限速、单 socket 排队 512 帧或 32MB 即以 `4009 slow consumer` 关闭（**一台卡住的手机不能拖住正在叫它的电脑**）、`call` 15 分钟超时、20s 协议级 ping、close code 语义化（`4001 bad_key` 让客户端停止退避重连并要求重新登录，`4003` 被同 id 的新连接替换，`hub_paused` 让客户端稍后再连）。自 relay 0.27 起**一把凭据绑定一个 Hub 身份**（`device.id` + `device.kind` 固定），别的 id/kind 以 `bad_device` 拒绝。

## 3. 两类请求：action（原语）与 task（整件事）

```mermaid
graph LR
    subgraph Actions["Actions：原语、即时"]
        A1["info · notify（从不询问）"]
        A2["shell · files · file.get · file.put · open · screen · coding.send/stop"]
    end
    subgraph Tasks["Task：一整件事，交给对方的 Muse"]
        T1["task {text, conversation?, language?, stream?}"]
        T2["event: tool · tool_result · approval · approval_result · text · image · file · error"]
        T3["result / stop{call|conversation} / busy / timeout / failed"]
    end
    A2 -->|"先在**发起端**过本地 guard<br/>（手机 ShellGuard / 桌面 guard.py）"| G1["删除·发送·支付·系统命令 → 发起设备的审批卡"]
    A2 -->|"再问**被执行端**同意被远程控制"| G2["remote_control:&lt;device id&gt; 授权<br/>once / always for that device"]
    T1 -->|"跑在目标设备自己的 Sentinel 下"| G3["需要审批时不自己决定：<br/>event{stage:approval} 回到发起设备"]
```

### 3.1 一次跨设备任务（手机说「在我 Mac 上编译并把日志发我」）

```mermaid
sequenceDiagram
    autonumber
    participant U as 手机前的人
    participant PH as 手机 Muse
    participant R as relay
    participant MAC as 电脑 Muse（nanoMuse Desktop）
    U->>PH: "@Mac 把项目编译一遍，把日志发给我"
    PH->>PH: sync/mention.parse_mention() → 命中设备 Mac，正文去掉 @Mac
    PH->>PH: 注入 system_note：「用 delegate 到那台设备执行并如实汇报」
    PH->>R: call {action:"task", to:"pc-…", args:{text, conversation, language:"zh-CN", stream:true}}
    R->>MAC: call（同账号路由）
    MAC->>MAC: 在以自己的设备命名的**侧聊天**里开一次可见的 run（本机可看、可打字、可停）
    loop 每一步
        MAC->>R: event {stage:"tool"|"tool_result"|"text"(partial)}
        R->>PH: event
        PH-->>U: 聊天里逐步渲染（步骤胶囊 / 增长的文本）
    end
    MAC->>MAC: Sentinel 判定某步需要审批（例如 shell 里的 rm/发送）
    MAC->>R: event {stage:"approval", approval_id, preview, risk, reason, device, timeout, grant_key}
    R->>PH: event
    PH-->>U: 手机上的 RiskGate 卡片（**远端 Muse 不自己决定**）
    U->>PH: 允许（once / conversation / always…）
    PH->>R: call {action:"approve", args:{approval_id, allow, scope}}
    R->>MAC: approve
    MAC->>R: event {stage:"approval_result", status}
    MAC->>R: result {ok:true, body:"…日志摘要…"} + file/image（大文件仍留本机，走 file.get）
    R->>PH: result
    PH-->>U: 汇报
    Note over PH,MAC: 超时（15 分钟）或用户停止 → stop{call} / stop{conversation}<br/>目标在当前步骤后取消，回 {stopped:true}，task 以 cancelled 失败<br/>同一 conversation 已有 task 在跑 → 立即 busy
```

`grant_key`（1.0.6+）让「记住这个批准」在两端语义一致：运行时发它自己那套 key（`shell:git`），桌面发「工具 + 主参数」；没带 key 的旧客户端退回用 `preview` 前 60 字符做键。

### 3.2 电脑自己的卡片推到手机（无人在电脑前）

电脑上的**定时任务**可能在没人的时候跑，所以它的卡片要能到账号下的手机：

```mermaid
sequenceDiagram
    participant MAC as 电脑（定时任务 run）
    participant R as relay（features: event_push）
    participant PH as 手机（hello 声明 approve.any）
    Note over MAC: 只有 welcome.server.features 含 event_push 才推；<br/>relay 只转给声明了 approve.any 的设备，且不回给发送方
    MAC->>R: event {to:"*", body:{stage:"approval", approval_id, preview, preview_zh, reason, app,<br/>task:{id,title}, chat, scopes:["once","schedule"], timeout:600, device, any_device:true}}
    R->>PH: event（只允许 approval / approval_result 两种 stage，其余丢弃并记日志）
    PH-->>PH: 前台是卡片；后台是通知；**锁屏后也能答**；命中支付词也照推（因为手机上不执行任何东西）
    PH->>R: call {action:"approve", args:{approval_id, allow, scope:"once"|"schedule"}}
    R->>MAC: approve
    MAC->>R: event {to:"*", body:{stage:"approval_result", status:approved|denied|cancelled, by:{id,name}}}
    R->>PH: 各手机丢弃自己的卡片
    Note over MAC,PH: 第一个回答的决定（电脑上或任一手机上）；<br/>手机超时只丢自己的卡、不发消息，电脑上的卡继续等；<br/>scope="schedule"（本任务内总是允许）的授权**存在电脑上**，不存在手机上
```

限制：一台设备每分钟最多推 30 条、body ≤16 KB。**Python 运行时（`nanomuse serve`）目前不推**，它的定时任务卡片等在 Web App 里（issue #704）——这是文档里明确承认的缺口。

### 3.3 远程编码 agent

`coding.agents / sessions / session / send / stop / runs`：读电脑上 Cursor / Codex / Claude Code 的会话（从磁盘），并通过它们自己的 CLI 驱动。`coding.send {agent, text, session_id?, workspace?, wait}` 以 `event` 流回（`started/text/tool/done/error`，都带 run id 以便 `coding.stop`）。只有电脑会声明这些 action。

## 4. 远程控制同意与「什么被同步」

```mermaid
graph TB
    subgraph Consent["每台设备自己决定别人能对它做什么"]
        S1["手机：Settings → nanoMuse Cloud → Devices<br/>『让其它设备操作这台手机』关 → 只回答 info"]
        S2["关闭时 info 只报设备名与系统<br/>（不报账号名、home、工作目录、shell），actions 只列 info"]
        S3["开启后，对设备**做事**的 action（shell/files/file.*/open/screen/coding.*）<br/>第一次要本机的人同意：once 或 always for that device"]
        S4["桌面：Remote control without asking 可整体放开"]
        S5["无人应答 → 卡片过期，调用方听到 not_allowed"]
        S6["info 与 notify 从不询问；task 走目标自己的 Sentinel，卡片回到调用方"]
        S7["设备只能 approve 自己 run 的卡片；<br/>唯一例外是标了 any_device 的电脑卡片"]
    end
    S1 --> S3 --> S4
```

同步范围的克制（`docs/privacy.md`、`docs/sync.md`）：

| 内容 | 是否上行 |
|---|---|
| 会话**文本**（标题、每条消息的 role/text/时间/设备、附件名与大小） | 是（`/v1/sync/*`），默认只同步**主会话**，侧聊天需开 *Also sync side chats* |
| 文件、截图、图片本体 | 否（留在产生它的设备；relay 的 *record* 另说，见下） |
| 密钥、provider 设置、偏好 | 否 |
| 名字、脸（5 张静帧 + 可选 clips）、连接器清单 | 是（profile；连接器条目**拒绝任何 token/secret/key/authorization/password 字段**，上限 64 条） |
| 「谁在回答」的 working 状态 | 是，但只在 relay 内存里，10 分钟遗忘 |

## 5. F10 会话同步引擎（C7/C8/C9）

```mermaid
flowchart TD
    subgraph Push["推送"]
        P1["用户消息：发出即推"]
        P2["助手最终文本：回合结束后防抖 2s 推"]
        P3["标题创建/重命名、删除墓碑"]
        P4["登录或重新开启同步：全量历史按 200 一页、最旧优先"]
    end
    subgraph Pull["拉取"]
        Q1["启动 / 登录 / 收到 hub 的 sync 帧 / 每 60 秒"]
        Q2["按 seq 顺序应用：新会话→线程、新消息→时间线事件+历史、墓碑→删除"]
        Q3["新设备首次拉 tail：最新 300 条 → 秒级上屏，旧历史留在写它的设备上"]
    end
    Push --> CID["每个同步线程有 cid（data_dir/sync.json，与 cursor 同处）<br/>每条同步事件带 mid 与 synced:true"]
    Pull --> CID
    CID --> MAIN["C8：主会话是**账号级唯一**<br/>第一台推它的设备命名 cid，其余设备首次拉取时采纳（main_exists 裁决竞争）<br/>本地主聊天 = 自己的回合 ∪ 其它设备的回合，按 created_at 归并，按 mid 去重"]
    MAIN --> SCOPE["C9：默认 main-first<br/>side_chats 开关控制是否推/拉侧聊天；打开时一次 since=0&scope=all&tail=300 补齐"]
    SCOPE --> EXCL["不发往其它设备的聊天（Thread.device）与本机替别人跑的聊天（Thread.remote_from）不同步"]
    EXCL --> PRES["presence：回合开始推 working:true（含 state=working|waiting 与 detail 步骤文字，≤160 字符）<br/>回合结束推 working:false；其它设备显示『kwai is working: opening the booking site』"]
```

## 6. 数据主权：C10/C12「这台设备上是谁的数据」

一台手机今天登 A 账号、明天登 B 账号（家庭平板、二手机、双账号测试）。nanoMuse 用一套明确规则处理，这是 personal agent 必须回答、通用框架从不回答的问题：

```mermaid
flowchart TD
    E{"事件"} -->|登出| K{"『在这台设备上保留该账号的聊天』<br/>（默认关）"}
    K -->|关| DEL["移除该账号的聊天/记忆/Feed/目标/例行任务/脸<br/>（开了同步的话 relay 还留着，下次登录能回来）"]
    K -->|开| ASIDE["整体挪到该账号的文件夹 aside<br/>同账号再登录 → 原样回来"]
    E -->|换账号登录| SW["走同一套登出流程；新账号的数据回来或为空"]
    E -->|"密钥被拒（bad_key：他处 Sign out everywhere / relay 重置）"| KEEP["**保守处理**：数据保留（等同 keep=on），<br/>登录页提示『你在这台手机上的登录已结束，重新登录即可继续；在那之前聊天保留在本机』"]
    E -->|"relay 答 401 account_deleted"| GONE["账号真的没了 → 按『删除账号』清理"]
    E -->|删除账号| GONE2["relay 删所有行 + 本机清除该账号的一切，不问"]
    E -->|重装| FRESH["从空开始（Android allowBackup=false；iOS 首次启动清掉上一次安装留下的 device-only Keychain 项）"]
```

支撑细节：

- **每个聊天都有 owner**：首次在本机看到它时登录的账号（`session_owners` 表 / `nanomuse-owners.json`），登出状态下创建的属于「无人」。你只看得到当前登录 owner 的聊天（抽屉、搜索、Library、Siri 快捷方式、上行同步全都遵守）。0.1.40 之前的旧聊天在升级首跑时按当时登录的账号认领。
- **账号的键是 relay 的不透明 `account.id`**，不是手机号或邮箱；磁盘上的文件夹名是它的哈希。整套归属判定**不依赖 relay**，老 relay 行为一致。
- **`deleted_keys` 只留 90 天的密钥 SHA-256**（不含账号 id/地址/设备），它唯一的作用是区分 `401 account_deleted`（无可回之处 → 清）与 `401 bad_key`（可能还会回来 → 留）。
- 桌面/Web 侧的对应物：`nanomuse/private.py`（POSIX `chmod 0600`；Windows 用 `icacls` 关继承只给当前账号完全控制，因为 Windows 上 `chmod` 什么也不保护）、加密备份到 SMB/WebDAV/SFTP/S3/FTP、`server/data_export.py` 数据导出。

## 7. 与其它特性的关系

| 关系 | 说明 |
|---|---|
| **F9 ↔ F1** | Hub 的信任模型完全建立在 Sentinel 之上：命令在发起端先判一次、被执行端再同意一次；`task` 的审批跨端回传；`grant_key` 让「记住」语义统一；`remote_control:<device>` 与 `computer_app:<id>` 是同一种能力授权 |
| **F9 ↔ F4** | 「设备上线」是一种 trigger（`device` 类型，由 hub 的 `devices` 帧驱动），于是「我到家电脑开机了 → 做某事」成为可能 |
| **F9 ↔ F6/F7** | 手机与电脑互为手脚：`device_screen`、`delegate`；电脑可以把 provider 请求经手机代理（`proxy_fetch` 仍是**设计而非代码**，文档里写清了三端要实现什么、为什么这一版不做） |
| **F10 ↔ F2/F3/F5** | 记忆、目标、Feed、脸都属**账号**，聊天同步属**账号**，而设备名/审批授权/自己的 provider 密钥属**设备**——这条「account vs device」的分界是整个数据主权模型的基础 |
| **F10 ↔ F11** | profile（名字 + 脸 + clips + 连接器清单）以 `rev` 版本化同步，写入方跳过自己的回声；clips 以 `PUT/GET /v1/blobs/{sha256}` 内容寻址，别的设备不必重新渲染 |
| **F9 ↔ 隐私** | relay 只存设备行（id/名字/类型/OS/版本/actions/首末次见到/IP）与「谁在回答」的内存态；任务内容不存；日志只记设备类型与 id 前若干字符。自建 relay 时 `RECORD_TURNS=0` 可完全不留 turn record |
