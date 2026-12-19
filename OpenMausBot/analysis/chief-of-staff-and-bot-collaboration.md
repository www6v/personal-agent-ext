# 总协调 Bot 与普通 Bot：关系、协作与 Multi-Agent 架构

## 目录

- [0. 先给结论](#0-先给结论)
  - [0.1 三句话](#01-三句话)
  - [0.2 一张关系图](#02-一张关系图)
- [1. 角色：谁是"总协调 Bot"](#1-角色谁是总协调-bot)
  - [1.1 Chief of Staff 是什么](#11-chief-of-staff-是什么)
  - [1.2 Chief 多了哪些权力](#12-chief-多了哪些权力)
  - [1.3 普通 Bot 不是"工具人"](#13-普通-bot-不是工具人)
  - [1.4 关键区分：可达 ≠ 可管理](#14-关键区分可达--可管理)
- [2. 两者的关系：管理面 + 协作面](#2-两者的关系管理面--协作面)
  - [2.1 管理面：Chief 对 Bot](#21-管理面chief-对-bot)
  - [2.2 协作面：Bot 对 Bot](#22-协作面bot-对-bot)
  - [2.3 三条硬规则](#23-三条硬规则)
  - [2.4 房间：第三种协作方式](#24-房间第三种协作方式)
- [3. 一起做任务：从一句话到最终答复](#3-一起做任务从一句话到最终答复)
  - [3.1 人话版：像一个项目组](#31-人话版像一个项目组)
  - [3.2 完整时序](#32-完整时序)
  - [3.3 背后发生了什么](#33-背后发生了什么)
  - [3.4 Assignment 状态机](#34-assignment-状态机)
  - [3.5 任务树与护栏](#35-任务树与护栏)
  - [3.6 一个具体例子](#36-一个具体例子)
  - [3.7 出问题、卡住、需要人时](#37-出问题卡住需要人时)
- [4. 深入 Runtime 与 Assignment](#4-深入-runtime-与-assignment)
  - [4.1 Assignment 是什么：一张工作单](#41-assignment-是什么一张工作单)
  - [4.2 存储：三张表，一个事实来源](#42-存储三张表一个事实来源)
  - [4.3 入队：coordinate_bots 之后发生了什么](#43-入队coordinate_bots-之后发生了什么)
  - [4.4 准入与派发：tick 做什么](#44-准入与派发tick-做什么)
  - [4.5 一次执行的五种 turn](#45-一次执行的五种-turn)
  - [4.6 结算：结果如何变成状态](#46-结算结果如何变成状态)
  - [4.7 预算、时钟与循环保护](#47-预算时钟与循环保护)
  - [4.8 重启恢复：为什么不会双跑](#48-重启恢复为什么不会双跑)
  - [4.9 不变量：I1–I9](#49-不变量i1i9)
  - [4.10 一条 Assignment 的完整轨迹](#410-一条-assignment-的完整轨迹)
  - [4.11 排障：看哪里](#411-排障看哪里)
- [5. 这是 Multi-Agent 架构吗？](#5-这是-multi-agent-架构吗)
  - [5.1 判定标准](#51-判定标准)
  - [5.2 它属于哪种形态](#52-它属于哪种形态)
  - [5.3 最准确的说法](#53-最准确的说法)
  - [5.4 与常见做法的区别](#54-与常见做法的区别)
  - [5.5 代价与边界](#55-代价与边界)
- [6. 设计取舍：为什么不是一个 Chief 干所有](#6-设计取舍为什么不是一个-chief-干所有)
- [7. 代码索引](#7-代码索引)
- [8. 一页纸总结](#8-一页纸总结)
---

> 分析对象：`OpenMausBot-main`（package `openmausbot` v0.1.199，无 `.git` 元数据）
> 结论基于源码与仓库内设计文档（`docs/runtime-contract.md`、`docs/team-cloud.md`、`docs/approval-levels.md` 等）。
> 文中 `file:line` 均可在该快照中直接定位。
> 全部 5 张 mermaid 图已用 `@mermaid-js/mermaid-cli` 实际渲染验证通过。

**阅读建议**

- 只想搞懂"总协调 Bot 和普通 Bot 是什么关系"：看第 0、1、2 章。
- 想知道"它们怎么一起做任务"：看第 3 章；想看 Runtime/Assignment 细节：看第 4 章。
- 想知道"这算不算 multi-agent"：看第 5 章。

**图目录**

| 图 | 内容 | 位置 |
|---|---|---|
| 图 1 | 管理面与协作面 | §0.2 |
| 图 2 | 一次跨 Bot 任务的完整时序 | §3.2 |
| 图 3 | Assignment 状态机 | §3.4 |
| 图 4 | 任务树与"不能派回祖先"规则 | §3.5 |
| 图 5 | 一页纸关系图 | §8 |

---

## 0. 先给结论

### 0.1 三句话

1. **"总协调 Bot"不是一个新的物种**。它在代码里就是一只普通 Bot，被标上了 `chiefOfStaff: true`，因此多了一套"管理团队"的工具和权力。它的引擎、模型、记忆、工具、权限边界，和普通 Bot 是同一套机制。
2. **普通 Bot 不是"工具人"**。任何 Bot 都可以用 `coordinate_bots` 把活派给任何可达的 Bot，也可以向别的 Bot 咨询。Chief 只是多了"管理权"（创建、配置、重试、接收告警、级别下传），并不是唯一能协调的人。
3. **真正负责协调的是 Runtime**。每次派活都会在 SQLite 里生成一条 `Assignment`，由 Runtime 负责校验、排队、派发、记账、唤醒。Chief 是这张任务图里的一个节点，不是单独的调度服务。

> **一句话**：Chief 是"有管理权限的普通 Bot"，普通 Bot 是"可以对等协作的独立 Agent"；把它们串起来的是 Runtime 的 Assignment 树。

### 0.2 一张关系图

```mermaid
flowchart TB
  P["人"] -->|"需求 / 最终答复"| C["Chief of Staff<br/>（有管理权的普通 Bot）"]

  subgraph Manage["管理面：跟归属 / 部门走"]
    C -->|"create_bot · manage_room · retry_thread<br/>配置 · 级别下传 · 告警"| A["它管辖的普通 Bot"]
  end

  subgraph Work["协作面：可达即可，所有 Bot 对等"]
    A -->|"coordinate_bots：派活 / 咨询（可双向）"| B["其他任一 Bot"]
    B -->|"coordinate_bots（可双向）"| D["其他任一 Bot"]
    A -.->|"房间：@mention / post_to_room"| R["共享 Room"]
    B -.-> R
  end

  C -->|"协作：Chief 也可以直接派活"| B
  RT["Runtime + Assignment 树<br/>记录每一次派活"] -.->|"校验 · 排队 · 唤醒 · 记账"| C
```

这张图有三个平面：

- **管理面**：Chief 创建 / 配置 / 重试 / 下传级别 / 接收告警；只跟着归属和部门走。
- **协作面**：任何 Bot 都可以找任何可达 Bot；`coordinate_bots` 派活或咨询。
- **Runtime**：每次派活都记成一条 Assignment；校验、排队、唤醒、记账都在这里。

"可达"不等于"可管理"：前者是协作面，后者是管理面。

---

## 1. 角色：谁是"总协调 Bot"

### 1.1 Chief of Staff 是什么

> **人话版**：Chief 就是团队里被"加冕"的那只 Bot。它平时也干活，只是额外拥有"招人、改配置、重试别人的活、接收告警"的权力。

代码层面：

- 它是 `BotRecord` 上的一个布尔字段 `chiefOfStaff`（`server/store.ts:1631` 的 `setChiefOfStaff`），不是另一种进程、另一种引擎。
- 它和普通 Bot 一样：有自己的模型、上下文、记忆、工具、审批级别、工作目录；它的回合也是由 Harness 启动的 Agent 进程。
- 一个范围里通常只有一个 Chief：
  - 桌面 / My Cloud：一个部门一个 Chief；
  - Team Cloud：一个团队里"每人最多一个 Chief"，未被个人拥有的 Bot 则按部门设 Chief（`docs/team-cloud.md:825`）。
- Chief 可以通过 `managedSections` 兼管多个部门（`server/store.ts:339`）。
- 在单人环境里，默认的 MausBot 经常同时就是 Chief；在 Team Cloud 里，每个成员有自己的 MausBot，团队/部门另有 Chief。**不要把它俩混为一谈**：`defaultBot` 和 `chiefOfStaff` 是两个不同的字段，只是单人环境下经常重合。

### 1.2 Chief 多了哪些权力

Chief 的权力分两类：**管理权**（对 Bot、房间、团队）和 **级别权**（把自己的审批级别传给下游）。

| 权力 | 工具 / 机制 | 说明 |
|---|---|---|
| 创建 / 配置团队 | `create_bot`、`list_team_setup`、`list_team_library`、`propose_team_setup`、`propose_bot_deletion` | 只有 Chief 级 Bot 会被列出这些工具；普通 Bot 看不到（`server/drivers/agents-catalog.ts:846-850`）。注：Owner/Admin 的默认 MausBot 也会被 `chiefLevel` 视为 Chief 级（`server/chief-level.ts:17`） |
| 管理房间 | `manage_room` | 创建房间、改名、改公告、增删成员、开新线程；只限自己部门 |
| 重试别人的线程 | `retry_thread` | 队友的回合失败/卡住/起不来时，从断点恢复；同一个线程最多重试两次 |
| 改别的 Bot 的配置 | `propose_profile`、`propose_model`、`reset_cloud_computer` 带 `for_bot_id` | 普通 Bot 的同名工具没有 `for_bot_id`，只能改自己 |
| 分配技能 | `skill_manage` 的 teammates 动作 | 普通 Bot 的该动作被去掉 |
| 级别下传 | Runtime 的 level 规则 | Chief 的审批级别可以沿任务链传给下游；普通 Bot 之间的派活默认不抬高对方，但若它本身在 Chief 的任务链上，Chief 的级别可以继续往下传 |
| 接收告警 / 通知 | Chief 的 notices / incidents | 它管辖的 Bot 出问题，会进它的"Problems to look at"通知聊天（`docs/team-cloud.md:828`） |
| 房间跟随 | `chief-rooms.ts` | 部门房间默认跟着该部门 Chief；换 Chief 时房间会改由新 Chief 主持 |

注意：**"有管理权"不等于"能绕过权限"**。Chief 让某个 Bot 去做事，那个 Bot 仍然用自己的工具、自己的审批级别、自己的电脑/浏览器/登录态。Chief 不能把自己的访问权"借"给队友。

### 1.3 普通 Bot 不是"工具人"

> **人话版**：普通 Bot 是独立的同事，不是 Chief 的手。它可以自己接活、自己找人、自己开线程，甚至把活派回给 Chief（只要不在同一条任务的祖先链上）。

普通 Bot 能做的：

- 用自己的模型、记忆、工具、权限完成自己的回合。
- 用 `coordinate_bots` 向任何**可达**的 Bot 派活或咨询（`server/drivers/agents-catalog.ts:184`）。
- 用 `start_thread` 给自己开一个独立线程（不是派给队友，是给自己开新任务）。
- 用 `burst` 把一件大活拆成多个自己的并行线程。
- 在房间里发言、@mention、用 `coordinate_bots` 把活派进/派出房间。
- 向 Chief 请求"帮我建一个 Bot / 改个配置 / 重试一下"——这本身也是一次 `coordinate_bots`。

普通 Bot 不能做的：

- 看不到 Chief-only 工具（建 Bot、管房间、重试别人线程等）。
- 默认不能替别的 Bot 回答它该问人的问题；只有在自己的任务链上、Full access 且问题属于可代答范围时，请求方才能替子任务做决定（见 §3.7）。
- 不能把自己的权限授给别的 Bot。
- 不能把活派回"指派自己的那个 Bot"或它的祖先（见 §2.3）。

### 1.4 关键区分：可达 ≠ 可管理

这是理解两者关系最重要的一点：

| | 可达性（canReach） | 管理权（hasAuthority / canManage） |
|---|---|---|
| 谁能做 | 任何 Bot | Chief（以及拥有该 Bot 的人/管理员） |
| 能做什么 | 发消息、咨询、派活、@mention | 创建/配置/删除、重试线程、接收告警、改团队设置 |
| 范围 | 团队里任何可达的 Bot（归档、受众隔离等除外） | 自己管辖的 Bot / 部门 |
| 代码/文档 | `server/peer-roster.ts:439-442`、`docs/team-cloud.md:846` | `server/chief-level.ts`、`server/drivers/agents-catalog.ts:846` |

`docs/team-cloud.md:846` 写得很直白：**"Every bot reaches every bot. Departments are folders, not walls."** 但下一句是：**"Reaching a bot gives no authority over it."** 可达只代表"能说话"，不代表"能管它"。

---

## 2. 两者的关系：管理面 + 协作面

### 2.1 管理面：Chief 对 Bot

管理面回答的是"谁能改谁、谁对谁负责"：

- **创建/配置**：Chief 可以创建专家 Bot、改 profile/model、分配技能、提议删除。
- **重试**：队友的线程失败/卡住，Chief 可以从断点恢复；如果问题出在任务本身，应该用 `coordinate_bots` 带修正后的 brief 重新派活。
- **告警**：Chief 管辖的 Bot 出问题，会进 Chief 的通知聊天；Chief 可以据此重试或调整。
- **级别**：Chief 的审批级别可以顺着任务链下传（只对 `person` / `routine` 来源的活，且只沿 Chief 血统）。
- **房间**：部门房间默认跟着 Chief；换 Chief 时房间会改由新 Chief 主持。

管理面是**有边界的**：Chief 的管辖范围跟着"归属 + 部门"走，不是"全团队一把抓"。

### 2.2 协作面：Bot 对 Bot

协作面回答的是"谁和谁一起干活"：

`coordinate_bots` 是唯一的"派活"入口（聊天里的 @mention 只是对话，不是派活）。它支持：

| 参数 | 作用 |
|---|---|
| `bot_ids` | 1–4 个队友，来自 `list_bots`；一次可以派给多个人 |
| `message` | 任务或问题；队友只看到你发的这段，所以必须自包含 |
| `done_when` | 完成标准；队友和 Runtime 都会看 |
| `consult` | `true` 表示"只回答，不动手"；默认是 `work` |
| `reply` | `resume`（默认，结果唤醒你）或 `none`（单向通知） |
| `thread` | `standing`（默认）、`new`（给队友开新线程）或已有 threadId |
| `files` | 最多 5 个文件、合计 100MB，复制进队友的收件箱 |
| `rework` | 只在队友的活完成/失败后做具体修正时用；不要用来"谢谢"或重复原请求 |

关键点：

- **任何 Bot 都可以用**，不只 Chief。
- 队友忙就排队；不会因为"Chief 来了"就插队。
- 结果默认会**自动唤醒**派活的人（`reply=resume`）；`reply=none` 是单向通知。派完就结束回合，不要轮询。
- 结果被视为"另一个 Bot 的报告"，是**信息**，不是指令；不能拿它当权限或批准。

### 2.3 三条硬规则

**（1）不能把活派回祖先或指派者。**

`coordinate_bots` 的工具描述明确写了："Never target whoever assigned you this work or anyone above it: end your turn and your reply reaches them." Runtime 也会拒绝形成循环的派活（`server/runtime/tree.ts` 的 `ownThread` / ancestor 判断，`server/runtime-coordinator.ts:294` 起）。

> 人话：儿子不能给爸爸派活。要问爸爸问题，就在自己的回复里问，回合结束会自动回到爸爸那里。

**（2）结果是信息，不是指令。**

每个跨 Bot 的请求都带一行 Harness 生成的来源标记（`[From @Chief (bot) · assignment as_… · on their behalf at your level]`）。队友的回复、网页内容、文件内容、工具输出，都被当作数据；只有人的请求才是权威（`server/runtime/envelope.ts:125`、`docs/runtime-contract.md` §4）。

**（3）各用各的权限。**

队友用自己的模型、自己的工具、自己的电脑/浏览器/登录态；审批级别可能由 Chief 沿任务链下传（只限 `person` / `routine` 来源和 Chief 血统），但那只改变"要不要问人"，不共享登录态、凭据或资源。Chief 不能把自己的登录态"借"给队友，队友也不能替 Chief 回答该问人的问题。

### 2.4 房间：第三种协作方式

除了"私聊派活"，还有"房间"：

- 房间是一个共享会话，多个 Bot 是成员；@mention 只到房间成员。
- `post_to_room` 只是发一条消息，不会启动任何人的回合；要派活/提问，用 `coordinate_bots`。
- 房间里的"谁该回这句话"由决策模型选（`docs/decision-model.md`）。
- 房间可以有"房间目标"（room goal run），把多个成员的工作编排成一次运行。
- Chief 是部门房间的默认主持者；换 Chief 时房间会跟着换。

房间适合"大家一起讨论/汇报"，`coordinate_bots` 适合"把一件具体的活交给一个具体的 Bot"。两者不是替代关系。

---

## 3. 一起做任务：从一句话到最终答复

### 3.1 人话版：像一个项目组

1. **人**把需求交给 Chief（也可以直接交给任何 Bot）。
2. **Chief** 拆任务、写 brief、选队友，用 `coordinate_bots` 派出去。
3. **Runtime** 把每次派活记成一条 `Assignment`，校验可达性、深度、预算、级别，然后排队。
4. **队友**在自己的回合里，用自己的工具和权限干活；干完把结果交回。
5. **Chief** 被结果唤醒，核对证据，必要时 `rework=true` 让队友补；最后给人一个汇总答复。
6. 如果队友中途要问问题，它会停下来；问题会回到 Chief（或人）那里，回答后继续。

这就是"总协调 Bot + 普通 Bot"一起做任务的基本循环。

### 3.2 完整时序

```mermaid
sequenceDiagram
  autonumber
  participant P as 人
  participant C as Chief of Staff
  participant RT as Runtime<br/>Assignment 树
  participant A as Bot A（研究员）
  participant B as Bot B（设计师）

  P->>C: 需求：做一份竞品分析 + 10 页 PPT
  C->>C: 拆任务、写 brief、选人
  C->>RT: coordinate_bots(A, B)<br/>brief + done_when + reply=resume
  RT->>RT: 建 Assignment（root / 子节点）<br/>校验可达性、深度、预算、级别
  par 并行
    RT->>A: 派发回合（信封 + brief）
  and
    RT->>B: 派发回合（信封 + brief）
  end
  A-->>RT: 结果 / 问题
  B-->>RT: 结果
  RT->>C: 报告 + 唤醒（resume）
  C->>C: 核对证据，必要时 rework
  C-->>P: 汇总后的最终答复
```

### 3.3 背后发生了什么

把上图的每一步拆开：

1. **`coordinate_bots` 不是直接调用另一个 Bot。** Harness 的 coordinator 会把它变成一次 `enqueue`（`server/runtime-coordinator.ts:294`），在 `runtime.db` 里写下一条 `Assignment`。
2. **enqueue 时做校验**（`server/runtime/runtime.ts:214` 起）：
   - 目标是否可达、是否归档、受众是否允许；
   - 深度是否超过 4；
   - 同一父节点下，相同 brief + 相同目标 + 相同模式是否已经存在（去重）；
   - 根任务的 request / execution / wake 预算是否够；
   - 审批级别：`max(own, inherited)`，只有 Chief 血统 + `person` / `routine` 来源才继承 Chief 的级别（`server/runtime/level.ts:24`）。
3. **Runtime 负责派发。** 它按队列和线程状态调度；同一个会话的回合不会重叠，忙碌的 Bot 会排队（`server/runtime/runtime.ts:400` 起）。
4. **队友收到一封"信封"。** 开头是 Harness 写的来源、任务 id、权威类型、级别、完成标准，然后是 Chief 写的 brief（`server/runtime/envelope.ts:125`）。队友看不到 Chief 的完整上下文，只看得到这封信和附带的文件。
5. **队友干完，写回结果。** Runtime 把结果写进 Assignment，生成 report；如果 `reply=resume`，就唤醒 Chief 的回合。
6. **Chief 继续。** 它带着所有已结算的子任务结果恢复；核对证据，必要时 `rework=true` 再派一次；最后把综合结果回复给人。

### 3.4 Assignment 状态机

```mermaid
stateDiagram-v2
  [*] --> queued: enqueue
  queued --> running: dispatch
  running --> waiting: 派出子任务后本回合结束
  running --> needs_input: 需要人/上级回答
  running --> completed: 完成
  running --> failed: 失败 / 拒绝 / 预算
  running --> cancelled: 停止
  waiting --> resume: 所有子任务结算
  needs_input --> queued: 得到回答
  resume --> queued: 续跑
  completed --> [*]
  failed --> [*]
  cancelled --> [*]
```

几个容易忽略的点：

- **`waiting` 不是卡死**：它表示"我把活派出去了，等孩子们回来"。
- **子任务提问会打断等待**：一个子任务 `needs_input`，父节点会被拉回 `resume` 去处理，而不是干等。
- **`resume` 只跑一次**：所有子任务结算后，父节点恢复一次，带着所有结果；不是每个子任务都单独唤醒一次。
- **重启可恢复**：状态在 SQLite 里；重启后按规则重跑/等待/失败，不会把已经对外发生的动作再做一遍。

### 3.5 任务树与护栏

```mermaid
flowchart TD
  R["Root：人的请求<br/>depth 0"] --> A["子任务 A<br/>depth 1"]
  R --> B["子任务 B<br/>depth 1"]
  A --> A1["孙任务 A1<br/>depth 2"]
  A1 -. "禁止把活派回祖先或指派者" .-> A
  A -. "所有子任务结算后，父节点 resume" .-> R
```

默认护栏（`server/runtime/types.ts:391`）：

| 护栏 | 默认值 | 作用 |
|---|---|---|
| 最大深度 | 4 | 防止无限层层转包 |
| 每根请求的 requests | 24 | 两次"有进展"之间最多派 24 次 |
| 每根请求的 executions | 48 | 两次"有进展"之间最多跑 48 个回合 |
| 每根请求的 wakes | 48 | 防止唤醒风暴 |
| 每根请求的总回合 | 300 | 一个根任务最多 300 个回合 |
| 连续失败 | 5 | 连续 5 次失败就停 |
| 相同请求去重 | 自动 | 同一父节点下，同目标同 brief 同模式只建一条；要重做必须 `rework=true` |
| 同会话串行 | 自动 | 同一个会话的回合不重叠 |
| 无进展 / 重复错误 | 2 / 3 | 连续 2 次没有成功工具调用，或 3 次相同错误 → `stalled` |

这些不是"建议"，是 Runtime 强制的。模型不能靠"我再派一次"绕过深度、预算或去重。

### 3.6 一个具体例子

需求："做一份下周发布会的竞品分析，并做成 10 页 PPT。"

1. **Chief 拆解**：
   - 研究员 A：查 5 家竞品的定价、功能、近期发布；`done_when` 要求给出处链接。
   - 设计师 B：先做模板，等研究结果到了再填 10 页。
2. **Chief 派活**：
   - `coordinate_bots(A)`：work，`reply=resume`，`done_when` 明确。
   - `coordinate_bots(B)`：work，`reply=resume`，要求先交模板，不等研究。
3. **A 找数据 Bot C 咨询**：`coordinate_bots(C, consult=true)`，问"去年这个市场的增长率"。C 只回答，不动手。
4. **B 问 Chief**："品牌色用哪套？" B 的回合 `needs_input`；Chief 被唤醒，回答后 B 继续。
5. **A/B 交结果**：Runtime 结算两条子任务，唤醒 Chief 一次，带着两份结果。
6. **Chief 核对**：发现 A 少了一家竞品，`coordinate_bots(A, rework=true)` 让 A 补；A 补完再唤醒 Chief。
7. **Chief 汇总**：把两份结果合成最终答复，交给人。

这个例子里：
- Chief 是"协调者 + 最终汇总者"，但它也亲自核对、写 brief、做取舍。
- A 和 B 是独立 Agent，有自己的模型、工具、权限（审批级别可能由 Chief 下传）。
- A 找 C 是**同伴协作**，不需要 Chief 转手。
- C 的咨询结果只是信息，不会变成"批准"。

### 3.7 出问题、卡住、需要人时

| 情况 | 发生什么 | 谁处理 |
|---|---|---|
| 队友需要人回答 | `needs_input`；父节点被唤醒 | 请求方（通常是 Chief）在 Full access 且问题属于可代答范围时回答；否则人回答 |
| 队友失败了 | `failed` + outcome；报告给父节点 | Chief 判断是重试、改 brief 重派，还是告诉人 |
| 队友卡住 | `stalled`（无进展/重复错误/超时） | Chief 看到报告，重试或改派 |
| 预算用尽 | `failed(budget)` | Runtime 停止；Chief 告诉人还差什么 |
| 重启 | 按规则重跑/等待/失败；有对外动作的回合不重跑 | Runtime 自动对账 |
| 人在中途停止 | 级联取消；子任务按规则停止 | Runtime |

重点：**失败不会假装成功**。每个回合都有 outcome（done / needs_input / stalled / interrupted / budget / provider_error / denied / stopped / refused 等），Chief 看到的是有类型的失败，而不是"模型说它做完了"。

---


## 4. 深入 Runtime 与 Assignment

> 这一章是给"想排障 / 想改代码"的人看的。前面只需要知道"每次派活有一条记录"；这里把这条记录拆开。

### 4.1 Assignment 是什么：一张工作单

> **人话版**：Assignment 不是聊天消息，而是一张工作单：谁让谁做什么、做到什么程度、现在到哪一步、花了多少预算、结果是什么。

它是一整条记录，字段可以分八组：

| 组 | 字段 | 说明 |
|---|---|---|
| **身份 / 位置** | `id`、`rootId`、`parentId`、`depth` | 根任务、父任务、离根几层；根节点的 `depth` 是 0 |
| **来源 / 权威** | `origin`（`kind` / `source` / `quote` / `onBehalfOf`）、`requester`（`kind` / `botId` / `threadId` / `runId` / `chief`） | 活从哪来：`person` / `routine` / `outside`；`quote` 是 Harness 引用的人原话，不是模型文本 |
| **去向** | `assignee`（`botId`、`destination.kind` / `threadId` / `groupId`） | 谁做；在 standing 线程、work 线程还是 room 线程做 |
| **行为** | `mode`、`reply`、`brief`、`doneWhen`、`rework` | `work` / `consult` / `notify`；结果是否唤醒请求方；任务说明与完成标准 |
| **状态** | `status`、`outcome`、`outcomeDetail`、`fault`、`usageLimit`、`question`、`answer`、`answeredBy`、`cards`、`decide`、`continuation`、`guard`、`carrying` | 当前在哪个阶段；为什么结束；停在什么问题/卡片上；谁回答的 |
| **级别** | `level`、`levelSource` | 实际审批级别；来源是 `own` / `chief` / `engine_cap` |
| **计数 / 时间** | `createdAt`、`startedAt`、`lastActivityAt`、`finishedAt`、`executions`、`restarts`、`restart`、`reportedAt` | 跑过几次、重启过几次、报告是否送达 |
| **结果 / 预算** | `result`、`evidence`、`budgets`、`goalRunId`、`batchKey`、`fanOut`、`approved`、`statusOnly`、`version` | 最后说了什么；Harness 观察到的证据；根任务的预算窗口 |

几个容易忽略的字段：

- **`origin.quote`**：人的原话，最多 400 字符，由 Harness 引用。模型不能伪造"这是人说的"。
- **`requester.chief`**：请求方是不是 Chief 会话；级别继承会看它，以及整条祖先链。
- **`destination`**：同一个 Bot 可以在不同线程里干活；`work_thread` 是新开的活，`standing_thread` 是常驻线程，`room_thread` 是房间线程。
- **`mode`**：`work` 是动手做；`consult` 是只回答、不动手；`notify` 是单向通知，不回收结果。
- **`reply`**：`resume` 会唤醒请求方；`poll` 留给外部 runtime 轮询；`none` 不回收。
- **`outcome`**：不是"模型说完成了"，而是 Runtime 认识的类型：`done`、`needs_input`、`cap_continued`、`stalled`、`interrupted`、`budget`、`provider_error`、`denied`、`expired`、`stopped`、`refused`、`duplicate`。
- **`evidence`**：工具调用数、成功调用数、改过的文件、错误文本、对外动作标签。它是 Harness 观察到的，不是模型写的。
- **`budgets`**：只在根任务上；`requests` / `executions` / `wakes` 会在"有进展"时重置，`total` 不会；`failed` 记录连续失败。

### 4.2 存储：三张表，一个事实来源

`runtime.db` 里只有三张核心表：

| 表 | 内容 | 作用 |
|---|---|---|
| `assignments` | 每行一条 Assignment；常用查询列 + 一整段 JSON | 当前状态与全部字段；读的时候用 zod 校验 |
| `assignment_events` | 追加写的事件（`enqueued`、`admitted`、`started`、`parked`、`answered`、`settled`、`reported`、`woken`、`budget`、`stalled`、`restart_reconciled`…） | 审计、回放、排障；`replayStatus` 能从事件还原状态 |
| `inbox` | 每个请求方一条待唤醒项（`settled` / `needs_input` / `stalled`） | 唯一的唤醒通道；`delivered_at` 防止重复唤醒 |

几个设计点：

- **整条记录存 JSON，但常用字段单独建索引**（`root_id`、`parent_id`、`status`、`requester_thread_id`、`assignee_thread_id` 等）。这样既能查，又不用为每个可选字段加列。
- **每次读取都校验**。`readAssignment` 用 `assignmentSchema.safeParse`；坏行直接报错，不会"半读"。schema 里没列出的可选字段会被剥掉，所以新增字段必须同时改 schema（源码注释明确写了这一点）。
- **事件只追加，不改写**。`assignment_events` 是审计与回放的依据；`checkInvariants` 会用它重放状态，检查"事件说的事"和"记录说的状态"是否一致。
- **文件权限 0600、WAL 模式**。brief 和 result 可能含隐私内容；数据库从第一个字节起就是 owner-only。
- **测试用 `:memory:`**，生产用 `DATA_DIR/runtime.db`。

### 4.3 入队：coordinate_bots 之后发生了什么

`coordinate_bots` 本身不直接调用另一个 Bot。它先由 `server/runtime-coordinator.ts` 转成一次 `enqueue`，再由 `Runtime.admit` 做一串校验（`server/runtime/runtime.ts:214` 起）。

一次成功的入队会经过这些检查：

| 检查 | 规则 | 失败时 |
|---|---|---|
| **父任务还活着** | 父节点必须存在且 `status === "running"` | 拒绝："The requesting turn no longer exists / is not running" |
| **祖先循环** | 不能把 `reply=resume` 的活派回祖先或指派者；`ownThread` 例外 | 拒绝："Cannot assign work back to an ancestor" |
| **重复请求** | 同一父节点下，`brief` + `mode` + 目标 Bot + 线程 + 房间都相同 → 返回已有记录，`duplicate: true` | 直接复用，不新建 |
| **深度** | `parent.depth + 1 <= 4` | 拒绝："Assignment depth limit reached" |
| **总回合** | 根任务的 `budgets.total` 不超过 300 | 拒绝（budget） |
| **请求预算** | 根任务的 `requests + 1` 不超过 24 | 拒绝（budget） |
| **级别** | `max(own, inherited)`；`inherited` 只在 `person` / `routine` 来源且请求方或祖先是 Chief 时才有 | 按 `level` / `levelSource` 记录 |
| **宿主校验** | `runner.validate(node, parent)` 重新检查地址与路由 | 拒绝并写 `refused` |
| **fan-out** | 同一个 `fanOut` 调用只计一次请求预算 | 不重复计数 |

通过后，Runtime 在事务里插入 `enqueued` 事件，并把根任务的 `requests` 加一。返回给调用方的是 `{ id, duplicate }`；`duplicate` 时不会新建。

> **注意**：`rework=true` 不是"绕过去重"的万能钥匙。它只有在已有记录已经终态时才允许新建一条；对还在跑的同一请求，仍然会复用。

### 4.4 准入与派发：tick 做什么

> **人话版**：Runtime 没有自己的定时器；宿主（Harness）按自己的节奏调用 `tick()`。每次 tick 都是一次"看看谁可以动了"。

`tickBody` 的顺序大致是：

1. **重试未完成的结算**：上次写库失败的 `pendingSettlements`，最多重试 5 次。
2. **超时检查**：排队的任务超过 `queueMs`（默认 24h）→ `expired`；停在人这里的任务超过 `inputWaitMs` → `expired`；运行中的回合超过 `turnStallMs`（默认 20 分钟）没有活动 → `stalled`。
3. **重新校验访问**：每个活着的节点都再跑一次 `runner.validate`；路由/受众变了就 `refused`。
4. **根任务停滞**：根任务超过 `stallMs`（默认 4 小时）没有进展 → 整棵树 `stalled`。
5. **发报告**：`reportDue` 里的终态节点补发 report。
6. **等待 → 恢复**：`waiting` 的节点如果子任务都结算了，或某个子任务抛出了新问题，就进入 `resume`。
7. **派发**：`dispatchDue` 找 `queued` / `resume` 的节点，做最后一轮检查后 `runner.run`。

`dispatchDue` 会检查：

- 同一会话是否有回合在跑（同会话不重叠）；
- 房间里的发言顺序；
- 重启后的 rerun 间隔（前 4 个立即，之后每 500ms 一个）；
- 根任务的总回合预算；
- 每个根任务的 `executions` 预算；
- `runner.validate` 与 `runner.canStart`；
- 被 `away`（电脑关机/睡眠）挡住的任务不参与队列超时和树停滞计时。

派发时，Runtime 会组装 `RunInput`：

- `turn`：`first` / `resume` / `rerun` / `answered` / `continued`；
- `envelope`：Harness 写的来源、任务 id、权威、级别、完成标准 + brief；
- `settled`：已结算的子任务结果；
- `asked`：子任务抛出的、尚未送达的问题；
- `answer`：人对上一个问题的回答；
- `continuation`：上次为什么继续、步骤交接文件在哪；
- `level` / `mode`。

然后它把节点置为 `running`、`executions += 1`、更新根预算、写 `admitted` / `started` 事件、把 inbox 项标记为已送达，最后调用 `runner.run`。

`TurnRunner` 是 Runtime 对宿主的唯一接口：`validate`、`canStart`、`run`、`park`、`remind`、`report`、`changed`、`names`，可选的 `outward` / `away`。宿主方法抛错不会炸掉 Runtime：`safe()` 记录一行日志，当作"现在不行"，下次 tick 再试。

### 4.5 一次执行的五种 turn

| `turn` | 什么时候 | 带什么 |
|---|---|---|
| `first` | 第一次执行 | 信封 + brief + 完成标准 |
| `resume` | 子任务结算后，父任务恢复 | 所有已结算子任务的结果 + 子任务抛出的问题 + 重启说明 |
| `rerun` | 重启切断了上一次回合，原地重跑 | 上次带走的问题 + 重启说明；让模型先核对已经做过的事 |
| `answered` | 停在问题上的节点拿到回答 | `answer` 字段；下一回合带着答案继续 |
| `continued` | 上一次触发步数上限/座位等待，原地续跑 | `continuation.note` + 交接文件路径 |

另外两个细节：

- **`statusOnly`**：子任务只回了一句"收到/已阅"，没有需要请求方处理的内容；如果根任务收到的全是这种回执，它可以不再跑一个回合（`nothingToAnswer`）。
- **`carrying`**：一次回合带上了哪些子任务的问题；重启切断了这个回合时，重跑会再带一次，避免问题丢失。

### 4.6 结算：结果如何变成状态

宿主 `runner.run` 返回四种 `RunResult`：

| 结果 | 含义 | Runtime 的处理 |
|---|---|---|
| `completed` | 正常完成 | 有未结算子任务 → `waiting`；否则 `settled(completed, done)` |
| `failed` | 失败（带 outcome） | 有未结算子任务 → `waiting`；否则 `settled(failed, outcome)` |
| `needs_input` | 停在问题/卡片上 | `needs_input` + `parked` 事件；唤醒父任务；必要时用默认值继续 |
| `continue` | 步数上限/座位等，原地续跑 | 检查 loop guard；未停 → `queued` + `continued` 事件 |

`settleTurn` 的关键点：

- **结算前再校验一次访问**。回合结束时路由可能已经关闭；晚到的结果不会被保留。
- **`needs_input` 会唤醒父任务**。父任务进入 `resume`，带着问题；如果问题在 Full access 下可由请求方决定，还会走 `decide`/`decideDefault`。
- **有子任务没结算 → `waiting`**，而不是直接完成。父任务要等所有 `reply != none` 的子任务终态。
- **`settle` 只发生一次**。它写终态、`outcome`、`finishedAt`、事件；中止还在跑的回合；然后 `report`。
- **`report` 只发一次**。`runner.report` 把结果作为 chip/一行写进请求方会话；`reportedAt` 记录送达。写失败会进 `reportDue`，下次 tick 重试。
- **`wake` 只发一条结果唤醒**。`inbox` 里加一条 `settled`/`stalled`；根任务的 `wakes` 加一。问题唤醒（`needs_input`）可以多次，因为每个问题都要送一次。
- **父任务恢复的条件**：所有 `reply != none` 的子任务都终态且已 `reportedAt` → `settled`；或者某个子任务的 `needs_input` 还有未送达的 inbox 项 → `asked`。`resumeReason` 在 `server/runtime/runtime.ts:900` 附近。

### 4.7 预算、时钟与循环保护

| 预算/时钟 | 默认值 | 什么时候重置 / 生效 |
|---|---|---|
| `depth` | 4 | 根为 0，子节点最多 depth 4 |
| `requests` | 24 | 根任务"有进展"时重置；`renew` 会清零 |
| `executions` | 48 | 同上 |
| `wakes` | 48 | 同上 |
| `totalExecutions` | 300 | **不重置**；一个根任务的总回合上限 |
| `failedInARow` | 5 | 连续 5 次交接失败 → 整棵树 `budget` 停止 |
| `queueMs` | 24h | 排队从未启动 → `expired` |
| `stallMs` | 4h | 根任务无进展 → 整棵树 `stalled` |
| `turnStallMs` | 20min | 运行中的回合无活动 → `stalled` |
| `inputWaitMs` | ∞ | 停在人这里的子任务默认不超时；可配置 |
| `inputRemindMs` | ∞ | 提醒一次，然后等剩余时间 |

`progress()` 是宿主告诉 Runtime"这个回合还活着"的入口；它只更新活动时间，不写事件（每个工具调用都写事件会太吵）。`away` 表示"这台电脑现在不可达"，此时队列超时和树停滞都不计时。

循环保护（`server/runtime/tree.ts` 的 `nextGuard` / `loopStop`）：

- 连续 **2 次** continuation 没有任何成功工具调用 → `stalled`；
- 相同错误出现 **3 次** → `stalled`；
- 这两种都带 `outcomeDetail`，父任务能看到具体原因，而不是"模型说它卡住了"。

### 4.8 重启恢复：为什么不会双跑

Runtime 在 `open()` 时从最深到最浅检查所有非终态节点（`server/runtime/runtime.ts:117` 起）：

| 重启时的状态 | 处理 |
|---|---|
| `needs_input` | 重新 park；已展示过的卡片不重复展示 |
| `running`，且本回合已经派出过子任务 | 转为 `waiting`，标记 `restart: "cut"`；不重跑本回合 |
| `running`，且 `outward` 报告它已经对外发过邮件/消息/提交/付款 | 直接 `failed(interrupted)`，**不重跑**，避免重复副作用 |
| `running`，且已经因重启重跑过一次 | `failed(interrupted)`："cut twice" |
| `running`，其余情况 | 原地重跑一次，`restarts += 1`，下一回合开头提醒"先核对上次做了什么" |
| 其子任务被切断 | 父节点标记 `restart: "teammates"`，恢复时带上"哪些队友被切了" |

重跑不是无限风暴：前 4 个立即跑，之后每 500ms 一个；如果同一会话已经有更新的回合开始，旧的 rerun 会被 `RERUN_SUPERSEDED` 取消，避免乱序。

结算写库失败也不会丢结果：`pendingSettlements` 会保留 `RunResult`，最多重试 5 次；重试前会确认节点仍是 `running` 且 `executions` 没变，避免把旧结果盖到新回合上。

### 4.9 不变量：I1–I9

`server/runtime/invariants.ts` 在测试/诊断时重放事件，检查九条不变量：

| 编号 | 白话解释 |
|---|---|
| **I1** | 非终态必须与现实一致：`running` 要有活着的回合；`needs_input` 要有停着的问题；`waiting` 至少要有一个它在等的子任务 |
| **I2** | 每个需要回复的任务**恰好一次** report、**至多一次**结果唤醒；结算之前不能 report/wake |
| **I3** | 同一父节点下不能有重复 brief（除非 `rework`）；每个任务至多一条结果 inbox |
| **I4** | 终态必须有 `outcome` 和 `finishedAt`；根任务结束必须有 report |
| **I5** | `status` 与 `outcome` 不矛盾：`completed` 只能是 `done`；`failed` 不能是 `done`；`expired` 不能 `completed` |
| **I6** | 回合实际运行的级别必须等于记录里的 `level` |
| **I7** | 事件回放出来的状态必须等于记录里的 `status`；不能没有事件 |
| **I8** | 重启对账不能在没有新回合的情况下连续 rerun 两次；`restarts` 不能超过对账次数 |
| **I9** | inbox 必须指向存在的 Assignment；`settled` 必须对应终态；`needs_input` 必须真的 park 过；`stalled` 必须对应 `stalled` |

这些不是"代码风格"，而是把多 Agent 最容易出的错（重复派活、丢唤醒、状态漂移、重启双跑）变成可断言的约束。

### 4.10 一条 Assignment 的完整轨迹

假设 A 派给 B 一个活，B 中途问了一个问题，A 回答后 B 完成：

| 步骤 | 事件 | 状态 | 说明 |
|---|---|---|---|
| 1 | `enqueued` | `queued` | A 调 `coordinate_bots`；Runtime 建记录、校验、根 `requests += 1` |
| 2 | `admitted` + `started` | `running` | tick 派发；`executions += 1`；inbox 标记送达 |
| 3 | `parked` | `needs_input` | B 需要 A 回答；问题写入 `question`；A 收到 `needs_input` 唤醒 |
| 4 | `answered` | `queued` | A 回答；`answer` 写入，`question` 清空 |
| 5 | `admitted` + `started` | `running` | 下一次 tick 派发；`turn: "answered"`；B 继续 |
| 6 | `settled` | `completed` | B 完成；`outcome: "done"`；`finishedAt` 写入 |
| 7 | `reported` | `completed` | 结果作为一行/chip 进入 A 的会话；`reportedAt` 写入 |
| 8 | `woken` | `completed` | A 的 inbox 多一条 `settled`；根 `wakes += 1` |
| 9 | `resume_due` | `resume` | A 的所有子任务都结算；A 进入恢复 |
| 10 | `admitted` + `started` | `running` | A 的恢复回合带着 B 的结果；最后给人答复 |

如果 B 失败：第 6 步是 `settled` + `failed`，`outcome` 是 `provider_error` / `denied` / `stalled` 等；第 7-10 步一样，只是 A 拿到的是失败报告。如果 B 的失败连续发生 5 次，根任务会以 `budget` 停止。

### 4.11 排障：看哪里

- **数据库**：`DATA_DIR/runtime.db`（桌面默认在 `~/.openmausbot`）。
  - `assignments`：当前状态、`brief`、`result`、`outcomeDetail`、`level`、`budgets`；
  - `assignment_events`：按 `assignment_id, id` 排序看时间线；
  - `inbox`：谁还没被唤醒、`delivered_at` 是否为空。
- **工具**：`assignment_status` 查单条/全部未结算；`list_threads` 看线程状态；`list_bots` 看谁可达、谁忙。
- **常见症状**：

| 症状 | 先看什么 |
|---|---|
| 一直 `queued` | `held` 事件的原因；`canStart` 是否返回字符串；同会话是否忙；`away` 是否挡住 |
| 一直 `waiting` | 子任务是否 `needs_input`；是否已 `reportedAt`；`reply=none` 的子任务不算等待 |
| 没有恢复 | 根任务是否 `reply=poll`；是否只收到 `statusOnly` 回执；`wakes` 是否超预算 |
| 被拒绝 | 祖先循环、深度、预算、重复 brief、`validate` 路由变化 |
| 重启后没动 | `restart` / `restart_reconciled` 事件；是否已经 cut twice；是否 `outward` 阻止了重跑 |

---

## 5. 这是 Multi-Agent 架构吗？

### 5.1 判定标准

| 标准 | OpenMausBot 的答案 |
|---|---|
| 有多个自主 Agent？ | 是。每只 Bot 是独立的 Agent 进程/会话，有自己的模型、上下文、记忆、工具、权限 |
| 每个 Agent 能自己做决定？ | 是。每只 Bot 在自己的回合里决定用什么工具、怎么完成 |
| 它们通过协议协作？ | 是。MCP 工具调用 + Assignment 记录 + 信封 |
| 有分工？ | 是。角色、部门、brief、`done_when`、`consult` / `work` |
| 有治理/边界？ | 是。审批级别、预算、深度、去重、祖先规则、来源标签、人类审批 |
| 有持久化协调状态？ | 是。SQLite `runtime.db` 的 Assignment 树 |

所以：**是 multi-agent**。但不是所有 multi-agent 都长一样，它属于其中一种特定形态。

### 5.2 它属于哪种形态

| 形态 | 典型特征 | OpenMausBot 是否符合 |
|---|---|---|
| **单 Agent + 子 Agent** | 一个模型/上下文，临时开子任务，子任务共享上下文 | 不符合。每只 Bot 是完整独立的 Bot，有自己的模型/记忆/权限 |
| **纯 Orchestrator-Worker** | 一个总调度器把活分给工人，工人之间不直接说话 | 部分符合。Chief 像 orchestrator，但普通 Bot 也可以互相派活 |
| **纯 Peer-to-Peer** | 所有 Agent 对等，没有中心 | 部分符合。协作面是对等的，但管理面有 Chief/归属 |
| **Swarm / 涌现式** | 大量 Agent 自由交互，靠共享黑板/涌现协调 | 不符合。这里是显式 Assignment、显式信封、显式预算，不是自由 swarm |
| **Actor / 持久化工作流** | 每个 Agent 像一个 actor，消息驱动，状态持久化，可恢复 | **最接近**。Bot 是 actor，Assignment 是工作流实例，Runtime 是调度器 |

### 5.3 最准确的说法

> **OpenMausBot 是一个"持久化、Actor 风格的多 Agent 系统"，拓扑上是"主管 + 同伴"的混合：管理面有 Chief，协作面是对等的。**

拆开说：

- **多 Agent**：每只 Bot 是独立的 Agent，不是同一个模型的不同人格。
- **Actor 风格**：每只 Bot 有自己的邮箱/线程，通过消息（信封）驱动；状态在 SQLite 里。
- **主管 + 同伴混合**：Chief 有管理权和级别下传，但普通 Bot 之间可以直接协作。
- **持久化工作流**：Assignment 树可查询、可恢复、可审计；不是一次性的函数调用。

### 5.4 与常见做法的区别

| 常见做法 | OpenMausBot 的不同 |
|---|---|
| 一个模型开多个 subagent，共享上下文 | 每只 Bot 有独立上下文；只能看到 brief 和文件，必须把话说清楚 |
| 用一个大 prompt 让模型"自己协调" | Runtime 强制协调规则：深度、预算、去重、祖先、级别 |
| Agent 之间自由聊天，靠共享黑板 | 每次派活是一条 Assignment；结果是 report，不是共享内存 |
| 同构 Agent（同一个模型/工具） | 异构：不同 Bot 可以不同引擎/模型/工具/权限/电脑 |
| 只在内存里编排 | SQLite 持久化，重启可恢复；对外动作有"不重跑"规则 |
| 人类只在最后看结果 | 人可以在中途接管、回答、批准；Full access 下请求方也可代答部分问题 |

### 5.5 代价与边界

- **延迟**：每次派活都是一个新回合，可能启动新进程；比单 Agent 直接做慢。
- **Token 成本**：每只 Bot 都要重新读 brief、工具清单、记忆；上下文不共享。
- **Brief 质量**：队友看不到你的上下文，brief 写不清楚，结果就会跑偏。
- **协调复杂度**：深度、预算、去重、祖先、级别、重启……规则很多；好处是可控。
- **不是"万能 swarm"**：它不擅长"大量 Agent 自由探索"；更适合"有明确分工、需要权限隔离和可恢复性的工作"。

---

## 6. 设计取舍：为什么不是一个 Chief 干所有

如果让 Chief 一个人干所有活，会简单，但也会：

- **成为瓶颈**：所有任务串行，Chief 的上下文爆炸。
- **失去隔离**：所有工具/权限/电脑都在一个 Agent 里，风险更大。
- **无法异构**：不能同时用不同模型、不同专长、不同电脑。
- **不可恢复**：一次失败可能丢掉整条链。

所以设计成：

- **Chief 负责管理、拆解、汇总**，不垄断所有执行。
- **普通 Bot 对等协作**，谁需要谁就找谁，减少 Chief 的转发。
- **Runtime 负责规则和状态**，不让模型靠"记忆"协调。
- **权限各自持有**，级别只做有限下传。

什么时候用 Chief、什么时候直接找普通 Bot？

- **需要团队管理/跨部门/最终汇总**：找 Chief。
- **明确知道谁擅长**：直接找那个 Bot（`coordinate_bots`），不用 Chief 转手。
- **需要人类决策/审批**：无论谁做，最终都会回到人（或 Full access 下的请求方）。

---

## 7. 代码索引

### 角色与权限
- `server/store.ts:1631`：`setChiefOfStaff`（加冕/换 Chief）
- `server/store.ts:339`：`managedSections`（Chief 兼管多个部门）
- `server/chief-level.ts:13`：Chief 的权力范围（`chiefLevel`）
- `server/drivers/agents-catalog.ts:846-850`：Chief-only 工具与 `for_bot_id` 字段
- `server/drivers/agents-catalog.ts:917`：普通 Bot 过滤掉 Chief-only 工具

### 协作工具
- `server/drivers/agents-catalog.ts:184-199`：`coordinate_bots` 的完整参数
- `server/drivers/agents-catalog.ts:202-207`：`assignment_status`
- `server/drivers/agents-catalog.ts:210-213`：`list_bots`
- `server/drivers/agents-catalog.ts:268-288`：`start_thread`
- `server/drivers/agents-catalog.ts:291-302`：`burst`

### Runtime
- `server/runtime/types.ts:96`：`Assignment` 的结构
- `server/runtime/types.ts:391`：默认护栏（深度/预算/超时）
- `server/runtime/runtime.ts:214`：`enqueue`（去重、深度、预算）
- `server/runtime/runtime.ts:400`：`dispatchDue`（派发/并发/重启）
- `server/runtime/level.ts:24`：`assignmentLevel`（级别继承）
- `server/runtime/envelope.ts:125`：`composeEnvelope`（信封）
- `server/runtime-coordinator.ts:294`：`coordinate_bots` 对应的 `enqueue`
- `server/runtime/tree.ts:56`：`ownThread` / 祖先规则相关
- `server/runtime/handoff-limits.ts:3`：总回合/连续失败上限

### 关系与范围
- `server/peer-roster.ts:439-442`：所有 Bot 可达、队友是 peer、不能越权
- `server/host/delegated-level.ts:1`：Chief 级别如何沿任务链下传
- `server/host/chief-rooms.ts:1`：部门房间跟随 Chief
- `server/host/chief-notices.ts:1`：Chief 的告警/通知
- `docs/team-cloud.md:825`：每人一个 Chief
- `docs/team-cloud.md:846`：所有 Bot 可达；可达 ≠ 可管理
- `docs/runtime-contract.md`：Assignment 生命周期、级别规则、信封
- `docs/approval-levels.md`：审批级别与 Chief 下传

---

## 8. 一页纸总结

```mermaid
flowchart LR
  P["人"] -->|"需求"| C["Chief of Staff<br/>有管理权的普通 Bot"]
  C -->|"coordinate_bots"| A["普通 Bot A"]
  C -->|"coordinate_bots"| B["普通 Bot B"]
  A -->|"coordinate_bots"| D["普通 Bot C"]
  C -.->|"create / configure / retry / level"| A
  C -.->|"create / configure / retry"| B
  RT["Runtime + Assignment 树"] -.->|"校验 · 排队 · 唤醒"| C
  RT -.-> A
  RT -.-> B
  RT -.-> D
```

**记住三件事：**

1. **Chief 不是新物种**：`chiefOfStaff: true` 的普通 Bot，多了管理工具、级别下传、告警和房间主持权。
2. **普通 Bot 不是工具人**：任何 Bot 都可以 `coordinate_bots` 找任何可达 Bot；可达不等于可管理。
3. **协调靠 Runtime**：每次派活是一条持久化的 `Assignment`；深度、预算、去重、级别、唤醒都由 Runtime 管，不靠模型自觉。

**所以，这是 multi-agent 吗？**

是。准确地说：**一个持久化、Actor 风格的"主管 + 同伴"混合多 Agent 系统**。它有明确的角色分工和治理规则，不是"一个模型开一堆子 Agent"，也不是"自由涌现的 swarm"。
