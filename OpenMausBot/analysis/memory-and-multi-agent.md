# 记忆与 Multi-Agent：全局 / 局部记忆的分层，以及多个 Bot 如何一起完成任务

## 目录

- [0. 先给结论](#0-先给结论)
  - [0.1 三句话](#01-三句话)
  - [0.2 六个作用域](#02-六个作用域)
- [1. 代码里没有 "global / local"，而是 memory layer + audience](#1-代码里没有-global--local而是-memory-layer--audience)
  - [1.1 三个概念](#11-三个概念)
  - [1.2 共享与局部的对应关系](#12-共享与局部的对应关系)
- [2. 六层记忆作用域](#2-六层记忆作用域)
  - [2.1 About me（人级）](#21-about-me人级)
  - [2.2 Team memory（部门级）](#22-team-memory部门级)
  - [2.3 Bot 的 team notes（Bot 级，Team Cloud）](#23-bot-的-team-notesbot-级team-cloud)
  - [2.4 Bot 的 MEMORY.md + topics（Bot 级）](#24-bot-的-memorymd--topicsbot-级)
  - [2.5 Thread notes（对话级）](#25-thread-notes对话级)
  - [2.6 Member / Room layer（受众级，Team Cloud）](#26-member--room-layer受众级team-cloud)
- [3. 一个回合到底加载什么](#3-一个回合到底加载什么)
  - [3.1 加载顺序](#31-加载顺序)
  - [3.2 预算与上限](#32-预算与上限)
  - [3.3 自动 recall 的边界](#33-自动-recall-的边界)
  - [3.4 session_search 的范围](#34-session_search-的范围)
- [4. Team Cloud 的受众隔离](#4-team-cloud-的受众隔离)
  - [4.1 三种 audience](#41-三种-audience)
  - [4.2 读写规则](#42-读写规则)
  - [4.3 文件夹命名](#43-文件夹命名)
- [5. 这些记忆和 multi-agent 是什么关系](#5-这些记忆和-multi-agent-是什么关系)
  - [5.1 派活不复制记忆](#51-派活不复制记忆)
  - [5.2 Assignment 是任务状态，Memory 是知识](#52-assignment-是任务状态memory-是知识)
  - [5.3 共享靠显式保存](#53-共享靠显式保存)
  - [5.4 受众隔离是硬规则](#54-受众隔离是硬规则)
  - [5.5 recall 的边界](#55-recall-的边界)
  - [5.6 一个具体例子](#56-一个具体例子)
  - [5.7 什么内容该放哪里](#57-什么内容该放哪里)
- [6. 常见误解](#6-常见误解)
- [7. 设计取舍](#7-设计取舍)
- [8. 代码索引](#8-代码索引)
- [9. 一页纸总结](#9-一页纸总结)

---

> 分析对象：`OpenMausBot-main`（package `openmausbot` v0.1.199，无 `.git` 元数据）
> 结论基于源码与仓库内文档（`docs/memory.md`、`docs/team-cloud.md`、`docs/runtime-contract.md` 等）。
> 文中 `file:line` 均可在该快照中直接定位。
> 全部 3 张 mermaid 图已用 `@mermaid-js/mermaid-cli` 实际渲染验证通过。

**阅读建议**

- 只想搞懂"有没有全局记忆"：看第 0、1 章。
- 想知道每层记忆怎么加载：看第 2、3 章。
- 想知道多个 Bot 一起做任务时记忆怎么流动：看第 5 章。

**图目录**

| 图 | 内容 | 位置 |
|---|---|---|
| 图 1 | 共享作用域与局部作用域 | §0.2 |
| 图 2 | Team Cloud 的 audience 读写 | §4.2 |
| 图 3 | 多个 Bot 一起做任务时，记忆如何（不）流动 | §5.1 |

---

## 0. 先给结论

### 0.1 三句话

1. **代码里没有 "global memory / local memory" 这两个词。** 它用的是 **memory layer（记忆层）** 和 **audience（受众）**：每一层记忆有自己的加载范围、写入规则和可见人群。
2. **没有一个所有 Bot 共享的"全局记忆 / 共享黑板"。** 最宽的作用域也只是：某个人的 About me、某个部门的 Team memory、某个 Bot 的 team notes；它们都有边界。
3. **多 Agent 一起做任务时，记忆不会自动跟着任务走。** `coordinate_bots` 只传 brief 和文件；子 Bot 用自己的记忆，父 Bot 拿到的是结果报告，不是子 Bot 的 `MEMORY.md`。

> **一句话**：记忆是"每个 Agent 自己的知识"，不是"任务树的共享上下文"；共享靠显式的 About me / Team memory / Bot team notes，任务状态靠 Runtime 的 Assignment。

### 0.2 六个作用域

```mermaid
flowchart LR
  subgraph Shared["较宽的作用域（显式、受控）"]
    A["About me<br/>人级：该人的 Bot 读"]
    T["Team memory<br/>部门级：同部门 Bot 读"]
    N["Bot team notes<br/>Bot 级：该 Bot 的每个对话读"]
  end
  subgraph Local["局部作用域"]
    B["MEMORY.md + topics<br/>Bot 级：该 Bot 的每个回合"]
    C["Thread notes<br/>对话级：只在该对话"]
    L["Member / Room layer<br/>受众级：该人 / 该房间"]
  end
  A -.->|"加载"| B
  T -.->|"加载"| B
  N -.->|"加载"| B
  B -.->|"该对话"| C
  B -.->|"该受众"| L
```

这张图只是"范围示意"，不是严格的包含关系：About me 是人的画像，Team memory 是部门事实，Bot team notes 是这个 Bot 的共享笔记；它们从不同维度叠加到 Bot 的回合里。

---

## 1. 代码里没有 "global / local"，而是 memory layer + audience

### 1.1 三个概念

| 概念 | 意思 | 代码 |
|---|---|---|
| **Memory layer** | 一组记忆文件（`MEMORY.md`、topics、thread notes）属于哪个作用域 | `server/audience.ts:60` 的 `layerId` |
| **Audience** | 这段内容可以被谁看见：`team` / `room:<id>` / `member:<person>` | `server/audience.ts` |
| **Scope** | 一个回合读哪些层、写哪一层 | `server/host/cloud-team-host.ts` 的 `memoryIds` / `layer` |

所以"global / local"更准确的说法是：

- **较宽 / 共享**：About me、Team memory、Bot team notes；
- **局部 / 私有**：Bot 的 `MEMORY.md` + topics、Thread notes、Member / Room layer。

### 1.2 共享与局部的对应关系

| 如果你说的 "global" 是…… | 系统里对应的是 | 边界 |
|---|---|---|
| "这个人的所有 Bot 都知道" | **About me**（人级）+ **Team memory**（部门级） | About me 按人；Team memory 按部门 |
| "这个 Bot 的所有对话都知道" | **Bot 的 `MEMORY.md`** / Team Cloud 的 **Bot team notes** | 只限这个 Bot |
| "这次任务的所有 Bot 都知道" | **没有自动机制**；只能写进 brief，或显式保存到 Team memory | 不会自动复制 |
| "这个对话里知道" | **Thread notes** / **Member layer** | 只限这个对话 / 这个人 |
| "这个房间里知道" | **Room layer** | 只限这个房间 |

---

## 2. 六层记忆作用域

### 2.1 About me（人级）

> **人话版**：这是"关于这个人"的画像，不是团队知识库。每个 Bot 都会读它，但它只描述一个人。

- 位置：服务器 profile；Team Cloud 上每个成员有自己的 About me。
- 内容：名字、所在地、公司、饮食/过敏/健康、回复偏好等。
- 写入：
  - 人自己在 **Settings → General → About me** 写；
  - Bot 从人的原话里学到的、带引用的长期事实；
  - `memory_update action=prefer` 把一条"对所有 Bot 都适用"的偏好写进去。
- 读取：非 Team Cloud 上，每个 Bot 的回合都读服务器 profile；Team Cloud 上，只有这个人自己的对话读他/她的 About me；团队/房间回合不读某个人的 About me。
- 删除：人可以移除某条学到的 fact；被移除的事实不会再被同一个 Bot 学回来。
- 代码：`server/system-prompt.ts:16` 的 `userProfileSystemPrompt`、`server/about-me.ts`、`server/index.ts:8249` 的 `user-profile` 区块。

### 2.2 Team memory（部门级）

> **人话版**：这是"这个部门共享的事实库"：人、地点、决策、术语。同部门的 Bot 都读；新事实由 Bot 提议，人/管理员审核后接受。

- 位置：`DATA_DIR/team-memory.json`，按 section 分。
- 内容：`person` / `place` / `decision` / `term` 四类条目；有名字、别名、详情、来源、历史版本。
- 写入：
  - Bot 用 `propose_team_memory` 提议；人/管理员在面板里接受、拒绝、编辑；
  - 也有遗忘/替换/撤销流程；
  - **不是自动共享**：没有审核的提议不会进入 prompt。
- 读取：
  - 每个回合加载该 section 的 accepted 条目；
  - 预算约 **6,000 字节**；pinned 条目优先；没加载的可用 `session_search scope=team` 搜。
- 边界：Team memory 是"上下文，不是授权"（prompt 里明确写了这一点）；它不会给 Bot 额外权限。
- 代码：`server/team-memory.ts:364` 的 `promptSelection`、`server/index.ts:8245` 的 `team-memory` 区块。

### 2.3 Bot 的 team notes（Bot 级，Team Cloud）

> **人话版**：在 Team Cloud 上，Bot 自己的 `MEMORY.md` 同时是它的"团队笔记"：和这个 Bot 的每个对话都读它；成员私聊/房间回合只能读，不能写。

- 位置：`workspaces/<bot>/MEMORY.md`。
- 读取：
  - 这个 Bot 的每个对话都读；
  - 成员私聊 / 房间回合通过 `sharedNotesPrompt` 读它，但标为 **read-only**；
  - 这些回合自己的记忆写到 `workspaces/<bot>--member-<person>` 或 `--room-<id>`。
- 写入：
  - 团队主对话里，Bot 可以正常写；
  - 成员/房间回合不能直接写团队文件夹；它们写自己的 layer；
  - **Save to team memory** 是服务器代为写入这个 `MEMORY.md` 的一行（不是写 section team memory）。
- 代码：`server/host/cloud-team-host.ts:139` 的 `sharedNotesPrompt`、`server/host/team-memory-saves.ts:1`。

### 2.4 Bot 的 MEMORY.md + topics（Bot 级）

> **人话版**：这是 Bot 自己的长期记忆。每个回合加载开头 200 行/24KB；更长的内容放在 topic 文件里，Bot 需要时自己读。

- 位置：
  ```
  workspaces/<botId>/
  ├── MEMORY.md            # 每个回合加载前 200 行 / 24KB
  └── memory/
      ├── <topic>.md       # 按需读取；索引最多 40 个 / 2000 字符
      ├── archive.md       # 从 MEMORY.md 移出的旧条目；可被 session_search 搜到
      └── log/YYYY-MM-DD.md # 工作日志；从不自动加载
  ```
- 写入：
  - `memory_update`（append / replace / supersede / remove / forget）；
  - 或 Bot 自己的文件工具；
  - 写入前做凭据脱敏，文件 0600、原子写。
- 读取：
  - `MEMORY.md` 的前 **200 行 / 24KB**（以先到者为准）；
  - topic 索引最多 **40 个 / 2,000 字符**；
  - topic 文件本身不自动加载；日志从不加载；archive 不自动加载，但 `session_search` 能找到。
- `scope`：
  - 在一个有 thread notes 的 1:1 对话里，`memory_update` 默认写 **thread**；
  - `scope: "everywhere"` 写 `MEMORY.md`；
  - `action=prefer` 写 About me；
  - `action=forget` 从 notes、topics、archive、About me 里删。
- 代码：`server/workspace.ts:28` 的 `MEMORY_MAX_LINES = 200` / `MEMORY_MAX_BYTES = 24_000`、`server/workspace.ts:604` / `618` 的 `memoryRulesPrompt` / `memoryNotesPrompt`。

### 2.5 Thread notes（对话级）

> **人话版**：一个对话自己的笔记本。它只在这个对话里加载；换个对话就看不到，除非显式 `session_search scope=threads`。

- 位置：`memory/threads/<threadId>.md`。
- 适用范围：
  - 非 Team Cloud 的单人环境；
  - 每个 1:1 对话，除了这个 Bot 的主对话；
  - 房间、routine run、Team Cloud 的对话不用 thread notes（它们用 audience layer）。
- 加载：该对话的前 **100 行 / 12KB**；不会出现在其他对话的 prompt 里。
- 写入：
  - 该对话里的 `memory_update` 默认写 thread；
  - `scope: "everywhere"` 才写 `MEMORY.md`。
- 生命周期：
  - 不 journal、不 archive、不参与 upkeep；
  - 归档对话保留 notes；删除对话删除 notes；
  - Duplicate、team backup、shared team package、move to Cloud 都不带 thread notes。
- 代码：`docs/memory.md` 的 "A conversation's own notes"、`server/workspace.ts` 的 `threadNotesPrompt`。

### 2.6 Member / Room layer（受众级，Team Cloud）

> **人话版**：Team Cloud 上，私聊和房间各有自己的记忆文件夹；一个回合读"团队的" + "自己受众的"，只写自己的受众。

- 成员层：`workspaces/<bot>--member-<person>`；只有这个人自己的对话读/写；管理员也读不到别人的成员层。
- 房间层：`workspaces/<bot>--room-<id>`；只有这个房间的回合读/写。
- 团队层：`workspaces/<bot>`；所有回合可以读；成员/房间回合只读。
- 命名与规则：`server/audience.ts:60` 的 `layerId`、`mayRead` / `writesInto`。
- 这是最典型的 "local memory"：按人、按房间隔离。

---

## 3. 一个回合到底加载什么

### 3.1 加载顺序

一个回合的 system prompt 里，和记忆相关的部分大致是：

```text
About me（该人）
+ Bot 的 MEMORY.md（前 200 行 / 24KB）
+ Topic 索引（最多 40 个 / 2000 字符）
+ 当前对话的 Thread notes（如果有）
+ Team memory（该 section，最多约 6KB）
+ 共享的 Bot team notes（Team Cloud 上，成员/房间回合只读）
+ 自动 recall（topic 文件 + 该 Bot 自己的历史对话，最多 4+4 条 / 6KB）
```

代码组装点在 `server/index.ts:8249`（memory 区块）和 `server/index.ts:8245`（team-memory 区块）。

这不是"每个回合都全部加载"：具体有没有，取决于回合的 audience。例如房间/团队回合没有某个人的 About me；Team Cloud 的成员/房间回合读团队 notes 是只读的；Thread notes 只出现在有 thread scope 的 1:1 对话里。

### 3.2 预算与上限

| 内容 | 预算 | 说明 |
|---|---|---|
| Bot `MEMORY.md` | 200 行 / 24KB | 超过部分不加载；旧的会移到 `archive.md` |
| Topic 索引 | 40 个 / 2,000 字符 | 只列名字/描述；文件按需读 |
| Thread notes | 100 行 / 12KB | 只在该对话加载 |
| Team memory | 约 6,000 字节 | pinned 优先；没加载的可 `session_search scope=team` |
| 自动 recall | 4 条 notes + 4 条对话 / 6,000 字符 | 放在当前消息前，不放进 system prompt |
| Daily logs | 0 | 从不自动加载；人可以看，`session_search` 能搜 |

### 3.3 自动 recall 的边界

- 触发：人的消息 ≥ 8 个字符（或内容词足够多）。
- 搜索：该 Bot 的 topic 文件；在"人自己发起的 1:1 对话"里，还会搜该 Bot 的**其他**对话。
- 不搜：`MEMORY.md`（已经加载）、`archive.md`、daily logs。
- 特殊边界：
  - **房间、routine run、另一个 Bot/teammate 派来的回合：只 recall notes，不 recall 私聊对话**；
  - 私聊内容要进房间，只能显式 `session_search`，且受受众规则限制。
- 代码：`docs/memory.md` 的 "Recall before each turn"、`server/index.ts` 的 recall 组装。

### 3.4 session_search 的范围

`session_search` 可以搜：

- 该 Bot 自己的历史对话；
- 它加入过的房间；
- 它的 memory 文件（`MEMORY.md` / topics / archive）；
- 该 section 的 accepted team notes。

**不搜**：其他 Bot 的私有历史。scope 有 `all` / `conversations` / `memory` / `team` / `threads`；`team` 只搜共享的 accepted notes。

代码：`server/drivers/agents-catalog.ts:581`、`server/index.ts:13360`。

---

## 4. Team Cloud 的受众隔离

### 4.1 三种 audience

| Audience | 谁 | 记忆放哪 | 谁能读 |
|---|---|---|---|
| `team` | 能看到这个 Bot 的所有人 | `workspaces/<bot>` | 这个 Bot 的所有回合 |
| `room:<id>` | 能看到这个房间的人 | `workspaces/<bot>--room-<id>` | 这个房间的回合 |
| `member:<person>` | 这个人自己（管理员也不行） | `workspaces/<bot>--member-<person>` | 这个人自己的对话 |

### 4.2 读写规则

```mermaid
flowchart LR
  Turn["一个回合<br/>audience = team / room / member"]
  Team["team 层<br/>workspaces/<bot><br/>团队的 MEMORY.md、topics、skills"]
  Own["自己的层<br/>member:<person> / room:<id><br/>workspaces/<bot>--…"]

  Team -->|"读（成员/房间回合：只读）"| Turn
  Turn -->|"读 / 写"| Own
```

规则一句话：**读"团队的" + "自己受众的"；只写"自己受众的"。**

- 团队的成员/房间回合读团队 `MEMORY.md` 是**只读**的；想保存就写自己的 layer。
- 成员层对其他人（包括管理员）不可见。
- 房间层只有该房间的回合读。
- 私聊内容不会自动进 team memory，也不会进 Chief 的私聊。
- `Save to team memory` 是例外：它由服务器代写团队 `MEMORY.md`，不是回合自己写。

代码：`server/audience.ts` 的 `mayRead` / `writesInto`、`docs/team-cloud.md:540` 的 audience 表。

### 4.3 文件夹命名

| 作用域 | 文件夹 |
|---|---|
| 团队层 | `workspaces/<bot>` |
| 成员层 | `workspaces/<bot>--member-<person>` |
| 房间层 | `workspaces/<bot>--room-<roomId>` |

成员/房间层是 Bot 自己文件夹的**兄弟目录**，不在 Bot 文件夹里面。这样这个 Bot 的其他回合不会误读。

---

## 5. 这些记忆和 multi-agent 是什么关系

### 5.1 派活不复制记忆

```mermaid
sequenceDiagram
  autonumber
  participant C as Chief
  participant A as Bot A
  participant S as 共享层<br/>About me / Team memory / Bot team notes

  C->>A: coordinate_bots：brief + files<br/>（不复制记忆）
  A-->>C: result / evidence report<br/>（不复制记忆）
  C-->>S: 显式保存
  A-->>S: propose_team_memory
  S-->>C: 下一次回合加载
  S-->>A: 下一次回合加载
```

`coordinate_bots` 只传：

- `brief`（最多约 12,000 字符）；
- `done_when`；
- 最多 5 个文件（合计 100MB）；
- 模式（`work` / `consult`）、回复方式、线程选择。

**它不传**父 Bot 的 `MEMORY.md`、thread notes、业务上下文、浏览器/电脑状态。子 Bot 看不到父 Bot 的记忆；父 Bot 也拿不到子 Bot 的记忆，只拿到它的 result / evidence。

### 5.2 Assignment 是任务状态，Memory 是知识

| | Assignment / Runtime | Memory |
|---|---|---|
| 存什么 | 谁派给谁、做到哪、预算、结果、是否唤醒 | 事实、偏好、项目笔记、术语 |
| 在哪 | SQLite `runtime.db` | Markdown 文件 / team-memory.json |
| 生命周期 | 一次任务（根任务 + 子任务） | 长期，跨任务 |
| 恢复时带什么 | 子任务的 `result` / `settled` | 该 Bot 自己的记忆 |
| 关系 | 任务状态不写进 memory；memory 不决定任务状态 | 任务结果可以由 Bot 决定是否保存为记忆 |

所以"多个 Bot 一起完成任务"靠的是 **Assignment 树**；"下次还知道这件事"靠的是 **memory**。两者不要混。

### 5.3 共享靠显式保存

| 想共享给谁 | 写到哪里 | 怎么写入 |
|---|---|---|
| 这个人的所有 Bot | **About me** | 人自己写；`memory_update action=prefer`；Bot 学到的带引用事实 |
| 这个部门的所有 Bot | **Team memory** | `propose_team_memory`；人/管理员审核接受 |
| 这个 Bot 的所有对话 | **Bot 的 `MEMORY.md` / team notes** | `memory_update`；`Save to team memory` |
| 这个房间 | **Room layer** | 房间回合的 `memory_update` |
| 这个人的私聊 | **Member layer / thread notes** | 该对话的 `memory_update` |

没有"写一次，所有 Bot 立刻知道"的通道。共享是显式的、有审核、有受众的。

### 5.4 受众隔离是硬规则

- 团队成员/房间回合读团队 notes 只读；写只写自己的 layer。
- 成员层对管理员也不可见。
- 房间层只在房间回合读。
- 私聊内容不能自动进 team memory / 房间 / Chief 的私聊。
- 子 Bot 的结果是 "report"，是信息，不是指令；父 Bot 不能拿它当权限。

这既保护隐私，也防止"一个 Bot 读到的网页/邮件"自动污染其他 Bot 的记忆。

### 5.5 recall 的边界

- 人自己发起的 1:1 对话：可以 recall 该 Bot 的 topic 文件 + 其他对话。
- **队友派活 / 房间 / webhook / routine 的回合**：只 recall notes，不 recall 私聊对话。
- 私聊内容要进房间，只能显式 `session_search`，且受受众规则限制。
- `session_search` 永远排除其他 Bot 的私有历史。

所以：**多 Agent 任务里，子 Bot 不会因为"父 Bot 和某人的私聊"而知道那个私聊**。

### 5.6 一个具体例子

任务："让研究 Bot 查 5 家竞品，Chief 汇总。"

1. Chief 的 `MEMORY.md` 里有"我们只关注企业版、价格按年付"——研究 Bot **看不到**。Chief 必须把这两条写进 `brief`，或者把资料作为文件传过去。
2. 研究 Bot 的 `MEMORY.md` 里有"上次查过 Acme 的定价"——Chief **看不到**。研究 Bot 要在 `result` 里写出来，或者把关键事实保存到 **Team memory**。
3. 如果"企业版、年付"应该让同部门所有 Bot 永久知道，正确做法是：
   - 作为人的偏好 → **About me**；
   - 作为部门决策 → **Team memory**（提议 + 审核）。
4. 如果只是这一次任务的临时事实 → 放在 **brief / result / Assignment** 里，不需要进任何长期记忆。

### 5.7 什么内容该放哪里

| 内容 | 放哪里 | 理由 |
|---|---|---|
| "我不吃香菜" | About me | 关于人，所有 Bot 都该知道 |
| "Acme 是我们的客户，合同 3 月到期" | Team memory（或该客户的 thread notes） | 部门共享 / 或只属于这个客户对话 |
| "这个项目的部署方式是 X" | 该 Bot 的 `MEMORY.md` / topic | 这个 Bot 的长期知识 |
| "这次任务的临时约束" | `brief` / `result` | 只属于这次任务，不该进长期记忆 |
| "这个房间的约定" | Room layer | 只属于这个房间 |
| "这个人的私聊事实" | Member layer / thread notes | 只属于这个人 |
| "每天发生了什么" | `memory_log` | 工作日志，不进入 prompt |

---

## 6. 常见误解

| 误解 | 实际情况 |
|---|---|
| "所有 Bot 共享一个全局记忆" | 没有。最宽的是 About me（按人）和 Team memory（按部门） |
| "Chief 的记忆会自动传给下属" | 不会。`coordinate_bots` 只传 brief + 文件 |
| "子 Bot 的记忆会自动回到父 Bot" | 不会。父 Bot 只拿到 result / evidence |
| "Team memory 就是某个 Bot 的 MEMORY.md" | 不是。Team memory 是部门级、审核后的共享条目；Bot 的 `MEMORY.md` 是 Bot 自己的 |
| "About me 是全团队共享" | 不是。Team Cloud 上按人隔离；房间回合不读某个人的 About me |
| "Thread notes 在所有对话可见" | 不是。只在该对话加载；其他对话只能显式 `session_search` |
| "房间能读某个人的私聊记忆" | 不能。受众规则会挡住 |
| "`session_search` 能搜别的 Bot 的私聊" | 不能。只搜自己的对话 + 加入的房间 + 自己的 memory + 接受的 team notes |
| "`coordinate_bots` 会把上下文一起带过去" | 不会。brief 必须自包含 |

---

## 7. 设计取舍

**好处：**

- **隐私**：私聊、成员层、房间层不会互相泄漏；
- **防注入**：一个 Bot 读到的网页/邮件不会自动变成另一个 Bot 的记忆；
- **异构**：每个 Bot 可以有自己的模型、记忆、权限；
- **预算可控**：每个 Bot 只加载自己的 200 行 / 24KB，不会被"全团队记忆"撑爆；
- **可审计**：文件是 Markdown / JSON，人能读、能改、能备份。

**代价：**

- **重复**：同一个事实可能在多个 Bot 的 `MEMORY.md` 里各存一份；
- **brief 负担**：派活的人必须把上下文说清楚；
- **共享要显式**：Team memory 需要提议/审核，不是自动同步；
- **没有全局黑板**：不能假设"另一个 Bot 知道"；
- **需要治理**：Team memory 的接受/拒绝、About me 的删除、成员层的隐私都要人参与。

---

## 8. 代码索引

### 文档
- `docs/memory.md`：Bot memory、Thread notes、About me、recall、upkeep
- `docs/team-cloud.md:540`：audience 表（team / room / member）
- `docs/team-cloud.md:787`：Save to team memory
- `docs/runtime-contract.md`：Assignment / 任务状态

### 记忆层与提示词
- `server/workspace.ts:28`：`MEMORY_MAX_LINES = 200`、`MEMORY_MAX_BYTES = 24_000`
- `server/workspace.ts:604` / `618`：`memoryRulesPrompt` / `memoryNotesPrompt`
- `server/workspace.ts:159`：`loadMemory`
- `server/audience.ts:39` / `60`：`mayRead` / `layerId`
- `server/host/cloud-team-host.ts:139`：`sharedNotesPrompt`
- `server/team-memory.ts:364`：`promptSelection`（6KB 预算）
- `server/system-prompt.ts:16`：`userProfileSystemPrompt`（About me）
- `server/index.ts:8249`：一个回合的 memory 区块组装
- `server/index.ts:8245`：team-memory 区块
- `server/index.ts:13360`：`session_search` 的 scope
- `server/drivers/agents-catalog.ts:581`：`session_search`
- `server/drivers/agents-catalog.ts:184`：`coordinate_bots`

### 写入与生命周期
- `server/about-me.ts`：About me 的学习/遗忘
- `server/host/team-memory-saves.ts:1`：Save to team memory
- `server/memory-move.ts:1`：memory layer 的移动/合并
- `server/host/team-member-left.ts:160`：成员离开时清理 member layer

---

## 9. 一页纸总结

**有没有 global / local？**

有"分层"，没有"单一全局记忆"：

- **较宽**：About me（人）、Team memory（部门）、Bot team notes（Bot）；
- **局部**：Bot `MEMORY.md` + topics、Thread notes、Member / Room layer。

**和 multi-agent 的关系：**

1. **派活不复制记忆**：`coordinate_bots` 只传 brief + 文件；子 Bot 用自己的记忆。
2. **结果是报告，不是记忆**：父 Bot 拿到 result / evidence，不拿子 Bot 的 `MEMORY.md`。
3. **共享靠显式保存**：About me / Team memory / Bot team notes；受众隔离。
4. **Assignment 是任务状态，Memory 是知识**：一个管"这次做到哪"，一个管"长期知道什么"。
5. **没有全局黑板**：不要假设另一个 Bot 知道；要把事实写进 brief，或写进共享层。

**一句话**：多个 Bot 一起完成任务，靠的是 **Runtime 的 Assignment 树 + 每个 Bot 自己的记忆 + 显式的共享层**；不是"一个共享大脑"。
