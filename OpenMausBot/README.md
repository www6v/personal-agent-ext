# OpenMausBot 源码分析：特性、架构原理与实现

> 分析对象：`OpenMausBot-main`（`package.json` 版本 0.1.199）
> 分析日期：2026-12-08
> 读法建议：第 0–4 章建立全局图景；第 5–9 章是核心机制；第 10–17 章按子系统展开；第 23–24 章给权衡与"改哪里"的索引。

---

## 目录

- [0. 速读结论](#0-速读结论)
- [1. 它是什么：产品定位](#1-它是什么产品定位)
- [2. 特性总览（按用户可感知的能力）](#2-特性总览按用户可感知的能力)
- [3. 代码地图](#3-代码地图)
- [4. 总体架构](#4-总体架构)
  - [4.1 两个进程、两种流量](#41-两个进程两种流量)
  - [4.2 三层信任边界](#42-三层信任边界)
- [5. 七条架构原则](#5-七条架构原则)
  - [原则 1：本地优先，数据是文件](#原则-1本地优先数据是文件)
  - [原则 2：命令与事件分离（CQRS 的味道）](#原则-2命令与事件分离cqrs-的味道)
  - [原则 3：一个驱动 SPI，所有引擎说同一种语言](#原则-3一个驱动-spi所有引擎说同一种语言)
  - [原则 4：单一事实来源的委托记录](#原则-4单一事实来源的委托记录)
  - [原则 5：能力与许可分离](#原则-5能力与许可分离)
  - [原则 6：可恢复性优先](#原则-6可恢复性优先)
  - [原则 7：提示词也是安全边界](#原则-7提示词也是安全边界)
- [6. 一次回合的完整生命周期](#6-一次回合的完整生命周期)
- [7. 驱动层：把 N 种引擎变成 1 种运行时](#7-驱动层把-n-种引擎变成-1-种运行时)
  - [7.1 SPI 的形状](#71-spi-的形状)
  - [7.2 协议归一化](#72-协议归一化)
  - [7.3 引擎家族与适配策略](#73-引擎家族与适配策略)
  - [7.4 Agents 工具桥：把工具目录从 57KB 压到 15KB](#74-agents-工具桥把工具目录从-57kb-压到-15kb)
- [8. 事件总线与可续传流](#8-事件总线与可续传流)
  - [8.1 `EventBus` 做了什么](#81-eventbus-做了什么)
  - [8.2 SSE 协议](#82-sse-协议)
  - [8.3 前端数据流](#83-前端数据流)
- [9. 运行时委托契约：多 Agent 协作的数据库化](#9-运行时委托契约多-agent-协作的数据库化)
  - [9.1 一条 Assignment 是什么](#91-一条-assignment-是什么)
  - [9.2 生命周期](#92-生命周期)
  - [9.3 不变量：让"状态正确"可检查](#93-不变量让状态正确可检查)
  - [9.4 信封与来源](#94-信封与来源)
- [10. 审批与权限：把"让不让"做成一个可推理的函数](#10-审批与权限把让不让做成一个可推理的函数)
  - [10.1 五档级别](#101-五档级别)
  - [10.2 两个解析器](#102-两个解析器)
  - [10.3 权限代理的生命周期](#103-权限代理的生命周期)
  - [10.4 共享工作区的额外规则](#104-共享工作区的额外规则)
- [11. 执行环境：从本机到 bot box](#11-执行环境从本机到-bot-box)
  - [11.1 三种执行位置](#111-三种执行位置)
  - [11.2 bot box 的结构](#112-bot-box-的结构)
  - [11.3 平台能力与 fail-closed](#113-平台能力与-fail-closed)
- [12. 电脑与浏览器](#12-电脑与浏览器)
  - [12.1 为什么内置驱动而不是让 bot 自己装](#121-为什么内置驱动而不是让-bot-自己装)
  - [12.2 浏览器](#122-浏览器)
  - [12.3 资源仲裁](#123-资源仲裁)
- [13. 记忆：Markdown 文件里的"长期人格"](#13-记忆markdown-文件里的长期人格)
  - [13.1 布局](#131-布局)
  - [13.2 加载与召回](#132-加载与召回)
- [14. 连接应用：Composio 的一层薄封装](#14-连接应用composio-的一层薄封装)
  - [14.1 凭据模型](#141-凭据模型)
  - [14.2 应用事件](#142-应用事件)
- [15. 触发器与主动性](#15-触发器与主动性)
- [16. 多人、多 bot 协作](#16-多人多-bot-协作)
  - [16.1 房间模型](#161-房间模型)
  - [16.2 决策模型：谁该回这句话](#162-决策模型谁该回这句话)
  - [16.3 Chief of Staff 与部门](#163-chief-of-staff-与部门)
  - [16.4 来源权威表](#164-来源权威表)
- [17. 多设备与远程拓扑](#17-多设备与远程拓扑)
  - [17.1 四种"place"](#171-四种place)
  - [17.2 手机 relay](#172-手机-relay)
  - [17.3 桌面伴侣与 connector](#173-桌面伴侣与-connector)
- [18. 对外接口：三条受控通道](#18-对外接口三条受控通道)
- [19. 前端：一个"折叠事件流"的应用](#19-前端一个折叠事件流的应用)
  - [19.1 结构](#191-结构)
  - [19.2 状态折叠](#192-状态折叠)
  - [19.3 设计系统](#193-设计系统)
- [20. 桌面壳：Electron 负责"只有桌面能做的事"](#20-桌面壳electron-负责只有桌面能做的事)
- [21. 数据与磁盘布局](#21-数据与磁盘布局)
- [22. 安全与隐私模型汇总](#22-安全与隐私模型汇总)
- [23. 工程质量：这个仓库"怎么保证自己没坏"](#23-工程质量这个仓库怎么保证自己没坏)
  - [23.1 注释纪律（`AGENTS.md`）](#231-注释纪律agentsmd)
  - [23.2 测试分层](#232-测试分层)
  - [23.3 失败即关闭的解析](#233-失败即关闭的解析)
  - [23.4 特性开关](#234-特性开关)
- [24. 权衡、风险与适用边界](#24-权衡风险与适用边界)
  - [24.1 复杂度](#241-复杂度)
  - [24.2 单机假设与 SQLite](#242-单机假设与-sqlite)
  - [24.3 引擎耦合](#243-引擎耦合)
  - [24.4 提示词注入仍是开放问题](#244-提示词注入仍是开放问题)
  - [24.5 平台差异](#245-平台差异)
  - [24.6 托管依赖](#246-托管依赖)
- [25. "我想改 X，该看哪里"](#25-我想改-x该看哪里)
- [26. 一页纸总结](#26-一页纸总结)
- [附录 A：关键常量与默认值](#附录-a关键常量与默认值)
- [附录 B：术语表](#附录-b术语表)

---

## 0. 速读结论

**一句话**：OpenMausBot 是一个"本地优先的 Agent 工作台"——它把每个聊天机器人（bot）当成一个**有自己模型、自己电脑、自己记忆、自己审批边界的常驻 Agent**，用一套驱动接口把 Claude Code、Codex、各类 ACP Agent 和 OpenAI 兼容 API 统一成同一条运行时事件流，再用一条委托记录（Assignment）把"多个 bot 互相派活"变成可推理、可恢复、可审计的数据库状态机。

它的架构可以用三句话概括：

1. **命令与事件分离**。客户端用 HTTP 命令"做事"，服务端用一条可续传的 SSE 流（`/api/events`）"报告世界"；同一批事件同时以 NDJSON 落盘，可重放、可审计、可断线续传。
2. **一个驱动 SPI，一种事件语言**。所有引擎的原生协议在 `server/drivers/` 里被归一化为 `RuntimeEvent`，上层（UI、运行时、审批、计费、日志）只认识这一种事件。
3. **一条记录统管所有委托**。跨 bot 的 hand-off 全部写进 SQLite `runtime.db` 的 Assignment 树，配一套生命周期、不变量、预算与时钟；"多 Agent 协作"因此是数据库问题，而不是提示词问题。

三个设计取向贯穿全仓：

- **默认收紧，显式放行**：沙箱默认无外网、审批级别逐级继承、平台不支持就 fail-closed；
- **默认安静，按需展开**：UI 遵循 `DESIGN.md` 的"calm by default"，Simple 模式优先，不新增设置项；
- **可恢复优先于不失败**：事件日志、`resumeCursor`、cap handoff、重启对账、卡住的回合有 stall guard，宁可暂停也不重复产生外部副作用。

---

## 1. 它是什么：产品定位

README 的定位是"Grok Bot / Muse / dots / Cue 的开源替代"：一个 Telegram 形态的聊天应用，但每个"聊天对象"背后是一个真正的 Agent，而不是一个套了提示词的聊天窗口。

与普通"AI 聊天客户端"的关键差别：

| 维度 | 普通聊天客户端 | OpenMausBot |
|---|---|---|
| 会话单位 | 一次对话 | 一个 bot（有名字、头像、性格、模型、电脑、应用、记忆、审批级别） |
| 执行位置 | 服务端 API | 你自己的电脑 / 你的云主机 / 团队的 Cloud，进程真实存在 |
| 工具 | 固定的几个 | shell、文件、浏览器、整台电脑、Gmail/Slack/GitHub 等连接应用 |
| 多 Agent | 单模型多轮 | 多 bot 房间、互相派活、Chief of Staff 汇总、跨设备/跨 place |
| 数据 | 厂商云端 | `~/.openmausbot` 本地目录，Markdown + SQLite + NDJSON |
| 安全模型 | 厂商兜底 | 审批级别 + 权限代理 + 沙箱 + 来源标签，边界自己持有 |

---

## 2. 特性总览（按用户可感知的能力）

| # | 特性 | 具体表现 | 主要实现位置 |
|---|---|---|---|
| 1 | **每个 bot 一个大脑** | 每个 bot 可选引擎、模型、思考级别；会话可单独覆盖；支持 Claude Code、Codex、Grok Build、Kimi、Droid、Antigravity、OpenCode、Qwen、Hermes、Cline、Gemini、Pi、Muse Code，以及 Cerebras/Groq/Meta/MiniMax/Mistral/DeepSeek/OpenRouter/Ollama 等 API 引擎 | `server/instance-fleets.ts`、`server/drivers/*` |
| 2 | **每个 bot 一台电脑** | 本机 shell/文件、内置浏览器、Boat 云电脑、Local VM；回合排队申领，界面上能看屏幕、接管 | `server/browser/`、`electron/`、`docs/computer-use-integration.md` |
| 3 | **行动前先问** | 五档审批（Ask / Auto-accept edits / Approve for me / Full access / Custom），逐级继承、按引擎能力封顶 | `shared/approval-mode.ts`、`server/runtime/level.ts`、`docs/approval-levels.md` |
| 4 | **连接应用** | 一个 Composio key 接入 Gmail、Slack、GitHub、Calendar、HubSpot 等；多账号显式选择；应用事件可触发 bot | `server/cloud-connected-apps.ts`、`docs/composio.md` |
| 5 | **像聊天一样管理 bot** | 侧栏、部门、置顶、排序、未读、拖拽；每个 bot 有主聊天、任务会话、历史 | `src/components/`、`server/board/` |
| 6 | **密钥一次配置，全线点亮** | 引擎登录、API key、OAuth 都存在本机；桌面用 `safeStorage` 加密；Cloud 用安装令牌 | `server/engine-homes/`、`electron/managed-composio.mjs` |
| 7 | **频道 / 房间** | 多个 bot 在同一房间协作，@人、@部门、@bot；线程有 owner；并行 job | `server/room-*.ts`、`server/teams/` |
| 8 | **快速决策** | 房间里"谁该回这句话"由一个快速分类器决定（Jev → Workers AI → Cloud 内置 → OpenRouter），失败即放行 | `server/decision-log.ts`、`docs/decision-model.md` |
| 9 | **一个 Markdown 装一支团队** | `openmausbot team apply team.yaml`：角色、模型、部门、房间一次建好 | `server/team-apply.ts`、`docs/headless-cli.md` |
| 10 | **分享 bot / 部门** | Team Cloud：共享主聊天、每人私有会话、部门可见性、按人授权 | `docs/team-cloud.md`、`server/department-access.ts` |
| 11 | **会说话** | TTS（ElevenLabs / Fish Audio / Grok xAI / 本地 Mac 声音 / Chatterbox）、听写、实时语音通话 | `server/tts/`、`src/lib/voice-*.ts` |
| 12 | **记忆** | 每个 bot 一个 Markdown 记忆库：长期记忆、主题文件、归档、日报、会话笔记；自动召回、过期、脱敏 | `server/workspace.ts`、`docs/memory.md` |
| 13 | **自动化** | cron 例程、webhook、`check_back`、应用事件、"盯着我的一天"主动简报 | `server/routines.ts`、`server/webhooks.ts` |
| 14 | **多设备** | My Cloud、自托管服务器、Tailscale 桌面伴侣、手机 relay、connector | `relay/`、`companion/`、`connector/`、`docs/multi-device.md` |
| 15 | **对外接口** | 本地 stdio MCP server（有界控制面）、headless CLI、Bot API、webhook 接收器 | `server/mcp-*.ts`、`packages/`、`docs/mcp-server.md` |
| 16 | **技能** | bot 可写技能草稿、自动复盘会话并沉淀技能、共享技能库、使用统计 | `skills/`、`docs/feature-flags.md` |
| 17 | **可观测** | Activity、Usage、逐线程事件日志、decision log、团队管理员审计 | `server/runtime/store.ts`、`server/harness/bus.ts` |
| 18 | **平台能力矩阵** | macOS 完整体验；Windows/Linux 按能力降级；Wayland fail-closed | `README.md` 能力表、`electron/platform/` |
| 19 | **企业版** | `enterprise/` 目录，source-available，含策略与部署脚本 | `enterprise/` |
| 20 | **评测** | `evals/`：golden、live、scenarios、scorers，用于引擎/工具选择回归 | `evals/` |

---

## 3. 代码地图

```text
OpenMausBot-main/
├── src/                    # React 19 前端（App.tsx 664 行；src/lib 约 885 个文件）
│   ├── components/         # 聊天、bot 面板、设置、房间、Triggers、Memory 面板…
│   ├── lib/                # live-events、reducer、命令客户端、语音、浏览器流
│   ├── state/              # turn-status、live-reply 等前端状态切片
│   ├── locales/            # 多语言
│   └── styles/             # 设计令牌（Midnight / Daylight）
├── server/                 # Node 24 harness，约 4600 个 .ts（其中约 2450 个测试）
│   ├── index.ts            # HTTP + SSE API 与 host 装配（约 1.5 万行）
│   ├── contracts.ts        # 驱动 SPI：ProviderAdapter / Snapshot / MCP 槽位（735 行）
│   ├── drivers/            # Claude、Codex、ACP、OpenAI-compat、Pi、Grok…
│   ├── harness/            # registry（实例/探测/安装）、bus（事件总线/NDJSON）
│   ├── runtime/            # Assignment 树、状态机、level、envelope、invariants
│   ├── host/               # 编排：回合、审批、记忆、房间、团队、触发器、电脑
│   ├── bot-box/            # bubblewrap 沙箱、egress gate、sign-in relay
│   ├── browser/            # 内置浏览器、CDP、截图流、Boat 云浏览器
│   ├── board/              # 侧栏/看板/部门数据
│   └── routes/             # 分领域 HTTP 路由
├── shared/                 # 约 380 个跨端契约文件（wire、approval、runtime events）
├── packages/phone-protocol/ # 手机/relay 共用协议（wire.ts 1000 行）
├── electron/               # Electron 43 主进程、preload、平台能力、CUA 驱动宿主
├── companion/              # 桌面伴侣 sidecar：listener、proxy、e2e、viewer relay
├── connector/              # Rust + TS 的主机连接器（enroll、yamux、mux、docker、licence）
├── relay/                  # 手机 relay 服务端
├── cloudflare/             # composio-broker、control-plane worker
├── skills/                 # 内置技能
├── evals/                  # 评测框架与数据集
├── enterprise/             # 企业版（source-available）
├── apps/docs/              # 文档站
└── docs/                   # 63 篇顶层文档（含子目录共约 280 篇 Markdown）
```

---

## 4. 总体架构

```mermaid
flowchart TB
    subgraph Client["客户端"]
        UI["React 19 + Vite<br/>开发态 127.0.0.1:5199"]
        EL["Electron 43 桌面壳"]
        PH["手机 / 另一台电脑"]
    end

    subgraph Harness["Harness 服务 127.0.0.1:8799"]
        API["HTTP API<br/>命令面"]
        SSE["/api/events<br/>SSE 帧面"]
        HOST["host/ 编排"]
        RT["runtime/ 委托树<br/>SQLite runtime.db"]
        REG["harness/registry<br/>引擎实例与探测"]
        BUS["harness/bus<br/>事件总线与 NDJSON"]
        BRK["权限代理<br/>审批级别"]
        MEM["workspace 记忆"]
    end

    subgraph Engines["引擎进程"]
        CL["Claude Code CLI"]
        CX["Codex JSON-RPC"]
        ACP["ACP agents"]
        OAI["OpenAI-compatible"]
    end

    subgraph Execution["执行面"]
        LOCAL["本机 shell / 文件"]
        BOX["bot box<br/>bubblewrap"]
        BROWSER["内嵌 Chromium / CUA"]
        CLOUD["Boat 云电脑 / Local VM"]
        APPS["Composio 连接应用"]
    end

    UI -->|"HTTP 命令"| API
    SSE -->|"快照 + 增量帧"| UI
    EL --- UI
    PH -->|"relay / Tailscale / HTTPS"| API
    API --> HOST
    HOST --> RT
    HOST --> REG
    HOST --> MEM
    REG --> CL
    REG --> CX
    REG --> ACP
    REG --> OAI
    CL -->|"原生事件"| BUS
    CX -->|"原生事件"| BUS
    ACP -->|"原生事件"| BUS
    OAI -->|"原生事件"| BUS
    BUS -->|"归一化 RuntimeEvent"| SSE
    BUS -->|"NDJSON 日志"| RT
    BRK <-->|"request.opened / request.resolved"| BUS
    HOST --> LOCAL
    HOST --> BOX
    HOST --> BROWSER
    HOST --> CLOUD
    HOST --> APPS
```

### 4.1 两个进程、两种流量

- **App（React + Vite）**：只负责渲染与发送命令。开发态跑在 `127.0.0.1:5199`，由 Vite 代理到 harness；打包后由 Electron 加载本地文件。
- **Harness（Node ≥24）**：唯一拥有 Agent 进程、文件、数据库、密钥、网络访问的进程。默认监听 `127.0.0.1:8799`，端口被占用时自动顺延并把实际地址写进数据目录的 `listen-url.json`（CLI 与 MCP 靠它跟随端口）。
- **命令面**：REST 风格 HTTP（`POST /api/bots/:id/messages`、`PUT /api/...`、审批应答等）。命令是"意图"，可以失败、可以重试、可以幂等。
- **事件面**：一条 SSE 流（`/api/events`）。服务端把"世界的变化"编码成有类型、有游标、可重放的帧（`ServerFrame`，见 `packages/phone-protocol/src/wire.ts`）；客户端断线后用 `since=<runId>:<seq>` 续传。

这种拆分的好处很直接：UI 崩溃不影响 Agent 继续跑；刷新页面不丢事件；远程/手机只是换了一个连同一条流的客户端；CLI 和 MCP 客户端复用同一套命令与快照。

### 4.2 三层信任边界

1. **人的边界**：所有改变状态、花钱、对外发送的动作，最终都经过审批级别或显式确认。
2. **Agent 的边界**：bot 之间的派活带来源标签（provenance），"信息"不能借用"人的请求"的权威；bot 不能替人回答给人看的问题。
3. **执行的边界**：bot 的 shell 可以跑在 bot box（无网、只读系统、私有 HOME）里；电脑/浏览器控制走独立驱动与命名空间；平台不支持时拒绝而不是降级放行。

---

## 5. 七条架构原则

### 原则 1：本地优先，数据是文件

`~/.openmausbot` 是唯一事实源：配置 `config.json`（0600）、记忆 Markdown、事件 NDJSON、运行时 SQLite、附件、日志、技能。没有"必须先注册账号"的云端依赖；Cloud 是可选的另一台"place"。

**为什么重要**：可备份、可迁移、可 grep、可被人直接编辑；也意味着"记忆"不是向量库黑盒，而是人可以读写的文本（见第 12 章）。

### 原则 2：命令与事件分离（CQRS 的味道）

写路径（命令）与读路径（事件流）分开：

- 命令是**短、事务性、可拒绝**的：校验 → 落库 → 触发副作用 → 返回结果；
- 事件是**长、有序、可重放**的：每个线程一份 NDJSON，SSE 只是它的实时投影。

**收益**：断线重连只需带游标；审计只需读日志；前端状态可以由"快照 + 增量"确定性地折叠出来；测试可以回放事件。

### 原则 3：一个驱动 SPI，所有引擎说同一种语言

`server/contracts.ts` 定义 `ProviderAdapter`。上层从不 import 某个引擎的 SDK；它只调用 SPI 并消费 `RuntimeEvent`。新增引擎 = 新增一个 adapter，而不是在 UI、审批、计费里加 if。

**收益**：能力差异被显式建模成 capabilities 标志；审批、token 统计、工具调用展示、日志对所有引擎一致。

### 原则 4：单一事实来源的委托记录

跨 bot 的每一次 hand-off 都是一条 `Assignment`（SQLite `runtime.db`）：树结构 + 生命周期 + 来源 + 模式 + 回复方式 + 级别 + 预算 + 时间戳。进程重启后，运行时从数据库与事件日志重建"谁在等谁"。

**收益**：多 Agent 协作不再依赖"模型记得自己派过活"，而是可查询、可对账、可恢复。

### 原则 5：能力与许可分离

- **能力（capability）**：这个引擎/平台/主机"能不能"做（例如 `supportsApprovalMode`、`hasNativeAutoReview`、macOS 15+、Xorg）。
- **许可（permission）**：这个人"让不让"做（审批级别、会话级 always-allow、安全地板）。

两者分开检查：能力不足时**降级到可运行的级别并记录来源**（`levelSource: "engine_cap"`），而不是假装支持；许可不足时**停下来问**，而不是静默失败。

### 原则 6：可恢复性优先

- 每个回合有 `resumeCursor`，引擎支持就恢复原生会话；
- 模型/工具预算耗尽时写结构化 handoff（`cap.exhausted`），下一回合接着做；
- 进程重启后有重启对账：未产生外部副作用的回合最多重跑一次，已产生副作用的绝不重跑；
- 卡住的回合有 stall guard：连续 2 次无进展或 3 次相同错误 → `failed(stalled)`。

### 原则 7：提示词也是安全边界

多 Agent 系统里最容易被忽略的攻击面是"文本即指令"。OpenMausBot 用两层处理：

- **信封（envelope）**：每条跨 bot 的消息都带一行 `[From <who> · <what> · <authority>]`，由 harness 生成，不由发送方生成；
- **来源标签（provenance）**：权威只有三种——`their own request`（人自己的请求）、`on their behalf at your level`（可追溯到人的请求/例程）、`information only`（其余一切）。

系统提示里把三条规则写死：只有人的请求是指令；bot 不问 bot 一个该问人的问题；标为 information only 的内容不能借用人的权威。发送方写进正文的伪造标签会被转义（`escapeNotes`），只有 harness 能开标签（`server/provenance-label.ts`）。

---

## 6. 一次回合的完整生命周期

```mermaid
sequenceDiagram
    autonumber
    participant P as 人
    participant A as App（React）
    participant H as Harness /api
    participant R as TurnRunner
    participant D as ProviderAdapter
    participant E as 引擎进程
    participant B as EventBus
    participant S as SSE

    P->>A: 输入消息，点发送
    A->>H: POST 消息（命令）
    H->>H: 落库消息，解析线程、bot、审批级别
    H->>R: 组装回合（直接 turn 或 Assignment）
    R->>R: validate → canStart（预算、时钟、级别、资源）
    R->>D: sendTurn(prompt, tools, level, cwd…)
    D->>E: 启动或复用进程（cold / warm / prestarted）
    E-->>D: 原生协议消息
    D->>B: normalize → RuntimeEvent
    B->>B: 脱敏、合并 delta、写 NDJSON
    B->>S: kind:"runtime" 帧
    S-->>A: 事件帧
    A->>A: reducer 折叠为 UI 状态
    E-->>D: 工具调用需要许可
    D->>B: request.opened
    B-->>A: 审批卡片
    P->>A: 允许 / 拒绝 / 本会话总是允许
    A->>H: respondToRequest
    H->>D: respondToRequest(...)
    D->>E: 原生应答
    D->>B: request.resolved
    E-->>D: 回合结束
    D->>B: turn.completed（cost / usage）
    B->>S: 终态帧
    B->>R: 结算 Assignment，必要时唤醒父节点
```

几个容易忽略但关键的细节：

- **"引擎进程怎么来的"是可观测的**：`turn.started.engineStart` 取值 `cold | warm | prestarted`，前端据此区分"首次启动慢"与"复用慢"。
- **进度事件是易失的**：`item.output`、状态行进度只走总线、不落盘（`LiveSteps`、`ProgressGate` 合并），避免日志被流式输出淹没。
- **文本 delta 会合并**：`content.delta` 在 50ms 窗口内合并后再广播，降低 SSE 帧数与 React 重渲染。
- **终态必须带 usage**：`turn.completed.usage` 是整回合的 token 总量；`thread.token-usage.updated` 每次模型调用都会发，绝对不能相加（事件注释里明确写了这一点）。
- **合成回复不等于模型收到**：某些 provider 会把 API 错误当成"回复"发回来，事件带 `synthetic: true`，UI 照常渲染但不视为模型已执行。

---

## 7. 驱动层：把 N 种引擎变成 1 种运行时

### 7.1 SPI 的形状

`server/contracts.ts` 的 `ProviderAdapter` 是整套系统的"插座"：

```ts
interface ProviderAdapter {
  readonly provider: DriverKind;
  readonly capabilities: { /* 见下表 */ };
  sendTurn(input): Promise<{ turnId }>;
  interruptTurn(threadId, turnId?): Promise<void>;
  respondToRequest(threadId, requestId, decision): Promise<RequestOutcome>;
  steer?(threadId, text, images?): Promise<"steered" | "refused" | "indeterminate">;
  hasSession(threadId): boolean;
  enginePid?(threadId): number | undefined;
  stopAll(): Promise<void>;
  onEvent(listener): () => void;
  cacheKeepWarm?: { ping; hold; compact? };
  compactSession?(...); prestart?(...); contextBreakdown?(...);
  install?; startAuthentication?; signOut?; listModels?;
}
```

几个设计细节值得注意：

- **`steer` 的三态返回**：`steered`（已进入当前回合）、`refused`（可证明未送达，可重新排队）、`indeterminate`（可能已送达，**绝不能**重排，否则会执行两次）。这是"至多一次"语义在驱动层的落点。
- **`respondToRequest` 不为"消失的提问"抛错**：返回 `unavailable`，调用方按拒绝处理。避免"审批卡片已关、引擎已退出"时把整个回合炸掉。
- **`cacheKeepWarm`**：`ping` 发一个不触碰会话的 fork 请求保活 prompt cache；`hold` 把进程留到某个时刻；`compact` 用引擎自己的压缩在一个 fork 上总结，让下一回合从小上下文开始。这是把"成本工程"做进 SPI，而不是散落在业务里。
- **`capabilities` 是显式的布尔/枚举**：`agentsMcp`、`computerMcp`、`composioMcp`、`browserMcp`、`dataMcp`、`emailMcp`、`phoneMcp`、`images`、`nativeImageInput`、`queueing`、`localComputerMcp`、`strictResume`、`nativeCompaction`、`guestTurns`、`askTool`……上层据此决定"能不能给这个 bot 挂这个工具"，而不是 try/catch。

### 7.2 协议归一化

```mermaid
flowchart LR
    subgraph Native["各家原生协议"]
        N1["Claude stream-json"]
        N2["Codex JSON-RPC"]
        N3["ACP session/update"]
        N4["OpenAI chat.completions"]
        N5["Pi extension / Grok SDK"]
    end

    subgraph SPI["ProviderAdapter"]
        S1["sendTurn / interruptTurn"]
        S2["respondToRequest / steer"]
        S3["hasSession / stopAll / onEvent"]
        S4["可选：prestart / compact / cacheKeepWarm"]
    end

    subgraph Canon["唯一运行时事件"]
        C1["session.started / turn.started"]
        C2["item.* / content.delta"]
        C3["request.opened / request.resolved"]
        C4["thread.token-usage.updated"]
        C5["runtime.error / notice / cap.exhausted"]
    end

    N1 --> S1
    N2 --> S2
    N3 --> S3
    N4 --> S4
    N5 --> S1
    S1 --> C1
    S2 --> C3
    S3 --> C2
    S4 --> C4
    C1 --> C5
```

`RuntimeEvent` 的联合类型（`packages/phone-protocol/src/runtime-events.ts`）是整套系统的"汇编语言"，大致分五组：

| 组 | 事件 | 用途 |
|---|---|---|
| 会话 | `session.started`（含 `rebuilt`、`mcpFailed`、`startup`）、`session.model-variants`、`session.exited` | 进程/会话生命周期、启动耗时归因 |
| 回合 | `turn.started`（`engineStart`）、`turn.retrying`、`turn.completed`（`ok`、`stopReason`、`unsent`、`cost`、`denials`、`usage`）、`cap.exhausted` | 计费、重试、预算交接 |
| 资源等待 | `turn.wait_started` / `turn.wait_ended`（`acquired` / `stopped` / `parked`） | 电脑/浏览器排队，界面显示"在等谁" |
| 条目 | `item.started` / `item.updated` / `item.output` / `item.completed`（tool、reasoning、assistant_text、assistant_image）、`content.delta` | 工具行、流式文本、截图、截图归因 |
| 审批 | `request.opened` / `request.resolved` | 审批卡片全生命周期 |
| 计量/诊断 | `thread.token-usage.updated`、`runtime.error`（20 多种原因位）、`runtime.notice`、`context.compacted`、`context.summarizing` | 上下文仪表、限流/登录/试用/卡死分类 |

`runtime.error` 上的原因位是"运维语言"：`setup`（装好才能继续）、`terminal`（整回合失败）、`stalled`（引擎沉默）、`limit` / `limitModels` / `limitResetsAt`（限额与重置时间）、`partial` + `refusedAfterReply`（部分完成、失败步骤全被拒绝）、`claudeUpdate`、`trialCredit`。UI 不需要解析字符串就能给出正确的恢复动作。

### 7.3 引擎家族与适配策略

| 家族 | 代表 | 适配方式 | 关键差异 |
|---|---|---|---|
| **Claude Code** | `claudeAgent` | 通过 `claude-agent-sdk` 驱动 CLI 的 stream-JSON；注入私有 settings、hooks（`PostToolUse`、`PreCompact`、`SessionStart`） | 原生工具搜索、`acceptEdits`、会话内 always-allow、原生 auto review |
| **Codex** | `codex` | JSON-RPC；`workspace-write` 沙箱；支持 **Custom** 审批（唯一） | 分层 `config.toml`，因此工具桥默认不启用 |
| **ACP 系** | Grok Build、Kimi、Droid、Antigravity、OpenCode、Qwen、Hermes、Cline、Gemini、customAcp | 启动 CLI，走 `session/update` 与 `session/request_permission` | 权限模型由 agent 自己持有；"本会话允许"会覆盖隐藏工具，故不桥接 |
| **OpenAI 兼容** | OpenAI、Cerebras、Groq、Meta、MiniMax、Mistral、DeepSeek、OpenRouter、Ollama、vLLM… | 直接 HTTP `chat/completions`，结构化工具 + 图像输入 | 没有原生审批 → Full access 由 harness 代答；无原生压缩 |
| **Pi / Grok SDK / 其他** | `pi`、`grokAgent`、Muse Code | 各自 adapter，能力位显式声明 | 例如 Pi 的扩展机制会影响工具桥资格 |

**自定义引擎是零代码的**：`config.json` 的 `"instances"` 可以指向任意 ACP CLI（`customAcp` + `config.cli`）或任意 OpenAI 兼容端点（`openai-compat` + `url`/`apiKeyEnv`/`model`）。有 `"instances"` 块时它**替换**内置引擎列表；写错 driver 名只会让该实例显示"不可用"，不会拖垮整个应用。环境变量会刻意剥离别家 provider 的 key，避免自定义 CLI 误用另一家的登录计费。

### 7.4 Agents 工具桥：把工具目录从 57KB 压到 15KB

每个回合原本要下发 27–39 个工具（43–57KB JSON），但多数回合只调用 2–3 个。开启 `agentsToolBridge` 后：

- 常驻列表只保留高频工具 + `find_tool({query})` + `use_tool({name, arguments})`；
- 列表缩到 14.5–15.4KB（**缩小 65–74%**）；
- `use_tool` 走与直接调用完全相同的路径（同样的拒绝、限额、结果），不额外检查也不额外放行。

默认关闭，**只有本地小窗口模型自动开启**（本地服务器或本机/局域网 OpenAI 兼容端点）。原因写得很诚实：live eval 显示 6 个真实回合里两种方式都 6/6 选对工具，成本 $0.56 vs $0.58——桥接省下的首包 token 被多出的一次 `find_tool` 调用抵消。所以它是"小上下文"方案，不是"省钱"方案。

资格判定集中在 `agentsToolBridgeRefusal`（`server/agents-bridge-switch.ts`）：只要有任何机制会"按工具名"做决定，就不桥接——Codex 的分层配置、Pi 的用户扩展、ACP 的会话级许可、Claude 的用户设置/hook/deny 通配符、bot 自己的工具选择，全部排除。判定过程本身失败时，**回退为不桥接**并只记一行错误类型。

---

## 8. 事件总线与可续传流

### 8.1 `EventBus` 做了什么

`server/harness/bus.ts` 是"扇入 + 分流"：

1. **订阅**每个 driver 的 `onEvent`；
2. **归一化后的加工**：脱敏（`redactSecrets`）、文本 delta 合并（50ms）、进度合并（`ProgressGate`）、工具行摘要（`LiveSteps`）、文本条目累积（`TextItems`）；
3. **落盘**：每个线程一个 NDJSON（`EVENTS_DIR`），按线程分批 append；超过上限会轮转（`thread-log-rotation.ts`）；
4. **广播**：给所有 SSE 订阅者；
5. **背压与降级**：队列有事件数/字节上限（默认 4096 条 / 32MB，可用 `OMB_EVENT_LOG_QUEUE_EVENTS`、`OMB_EVENT_LOG_QUEUE_BYTES` 调），满了**丢事件但继续实时更新**，并插入一条固定告警 "Canonical event history is incomplete…"，绝不假装日志完整；
6. **终态驱动**：`turn.completed`、`cap.exhausted`、`session.exited`、`runtime.error(terminal)` 触发线程收尾。

一个容易低估的点：**日志与实时流是同一份事件的两种投影，但可靠性等级不同**。实时流允许丢（UI 还能靠下一次快照恢复），日志不允许静默丢（丢了要明说）。这避免了"看起来一切正常，审计时缺一段"的最坏情况。

### 8.2 SSE 协议

- 端点：`GET /api/events`，可带 `since=<runId>:<seq>`、`window=1`、`frames=thread`、`screens=off`。
- 第一帧：`{ kind: "hello", cursor, resumed }`——客户端立刻知道"是续传还是新流"。
- 保活：服务端发可见的 `ping` 帧（`EventSource` 会吞掉注释型 keepalive，所以不能用注释）。
- 重连：指数退避 500ms → 10s；页面隐藏、离线、Cloud 睡眠分别进入 `hidden` / `offline` / `asleep` 阶段，不盲目重连（避免把睡着的 Cloud 叫醒）。
- 帧类型（`ServerFrame`，`packages/phone-protocol/src/wire.ts`，1000 行）覆盖了整个产品面：`message` / `message.patch`、`thread`、`bot`、`group`、`notify`、`routine`、`routine.run`、`webhook`、`app-trigger`、`runtime`、`screen`、`computer`、`computer-control`、`live.call`、`config`、`theme`、`device.job`……

**快照 + 增量**的组合是前端能"无状态重启"的关键：`bot` / `group` / `thread` 帧携带完整对象（或 `tasksPartial` 只带变化线程），`runtime` 帧携带增量事件；客户端把两者折叠成同一份状态。断线久了就重新拉快照，断线短就带游标续传。

### 8.3 前端数据流

```mermaid
flowchart LR
    S["/api/events"] --> P["live-events.ts<br/>游标 + 退避 + 阶段机"]
    P --> F["ServerFrame"]
    F --> R["reducer / state/*"]
    R --> UI["React 组件树"]
    UI -->|"命令"| API["HTTP API"]
    R --> TS["turn-status / live-reply"]
    R --> V["voice-latency-probe"]
    API -->|"结果"| UI
```

`src/lib/live-events.ts` 只有几百行，但承担了全部"连接韧性"：重连、游标、可见性、Cloud 睡眠、屏幕帧开关、与 WebSocket 事件源的切换。把这些从组件里抽出来，是前端能保持"calm"的前提。

---

## 9. 运行时委托契约：多 Agent 协作的数据库化

这是全仓最"硬核"的部分，文档在 `docs/runtime-contract.md`，实现主要在 `server/runtime/`。

### 9.1 一条 Assignment 是什么

任何"一个 bot 把活交给另一个 bot"都产生一条记录：

| 字段 | 含义 |
|---|---|
| `id` / `rootId` / `parentId` / `depth` | 委托树的身份与位置 |
| `origin` | 活从哪来：`person` / `routine` / `outside`，以及 `source`（chat、routine、webhook、relay、external_runtime、guest、peer、api）与人的原话引用（≤400 字符，由 harness 引用，不是模型文本） |
| `requester` | 谁发的：person、bot_turn、routine_run、external_runtime；`chief` 标记是否 Chief 血统 |
| `assignee` | 谁做：botId + 目的地（work_thread / standing_thread / room_thread） |
| `mode` | `work`（用自己的工具做）/ `consult`（只凭已知回答，不动手）/ `notify`（单向，不回收） |
| `reply` | `resume`（唤醒请求方）/ `poll`（结果留在收件箱等 `assignment_status`）/ `none`（不回收） |
| `status` | `queued` / `running` / `needs_input` / `waiting` / `resume` / `completed` / `failed` / `cancelled` |
| `outcome` | `done`、`needs_input`、`cap_continued`、`stalled`、`interrupted`、`budget`、`provider_error`、`denied`、`expired`、`stopped`、`refused`、`duplicate` |
| `level` / `levelSource` | 实际运行的审批级别，以及它来自 `own` / `chief` / `engine_cap` |
| `brief` / `doneWhen` | 任务说明与完成条件 |
| `budget` / 时钟 | 请求数、执行数、唤醒数；排队、停顿、回合停顿、等人时长 |

### 9.2 生命周期

```mermaid
stateDiagram-v2
    [*] --> queued: enqueued
    queued --> running: started
    queued --> failed: refused
    running --> waiting: 交出子任务后本回合结束
    running --> needs_input: parked（审批卡片 / NEEDS INPUT）
    running --> completed: settled(done)
    running --> failed: settled(stalled / budget / denied / provider_error)
    running --> cancelled: cancelled
    waiting --> resume: 所有等待的子任务结算
    needs_input --> queued: answered（人回答）
    resume --> queued: continued（续跑）
    completed --> [*]
    failed --> [*]
    cancelled --> [*]
    note right of waiting : 子任务提问会打断等待
    note right of needs_input : Full access 请求方可代答子任务的问题
    note right of resume : 有 stall guard 与续跑上限
```

几个不直观但重要的规则：

- **"同一请求只回答一次"是推出来的**：同一父节点下，`(brief, mode, assignee, destination)` 相同的子任务会被去重，返回已有记录并标 `duplicate: true`；要重做必须显式 `rework`。
- **子任务提问会打断等待**：父节点在 `waiting` 时，如果某个子节点 `parked` 出一个新问题，父节点会被拉回 `resume` 去处理，而不是干等。
- **Full access 的请求方可以代答子任务的问题**：级别足够高时，父 bot 可以回答"本该问人"的问题；否则问题冒泡到人。
- **续跑有上限**：continuation 不是无限循环；连续 2 次无进展或 3 次相同错误 → `failed(stalled)`（`NO_PROGRESS_STRIKES = 2`、`SAME_ERROR_STRIKES = 3`）。
- **重启策略**：未产生外部副作用的回合最多重跑一次；已产生外部副作用（`outward(a)` 记录了它对外做过什么）绝不重跑，直接以 `interrupted` 结束并说明"有些步骤可能已生效"（`CUT_TWICE`、`INTERRUPTED_OUTWARD`）。

### 9.3 不变量：让"状态正确"可检查

`server/runtime/invariants.ts` 在测试/诊断时重放事件并检查：

| 编号 | 不变量 |
|---|---|
| **I1** | 非终态必须与现实一致：`running` 必须有活着的回合，`needs_input` 必须有停着的提问，`waiting` 必须至少有一个要回复的子任务 |
| **I2** | 每个需要回复的 Assignment **恰好一次** report、**至多一次** wake；结算前不得 report/wake |
| **I3** | 同一父节点下不得有重复 brief（除非 rework）；每个 Assignment 至多一个结果收件箱条目 |
| **I4** | 终态必须有 `outcome` 与 `finishedAt`；根节点结束必须有 report |
| **I5** | `status` 与 `outcome` 不矛盾：`completed` 只能是 `done`，`failed` 不能是 `done`，`expired` 不能 `completed` |
| **I6** | 回合实际运行的级别必须等于记录里的 `level` |
| **I7** | 事件重放得到的状态必须等于记录里的 `status`；不能没有事件 |
| **I8** | 重启对账不得在没有新回合的情况下连续两次 rerun；`restarts` 不得超过对账次数 |
| **I9** | 收件箱条目必须指向存在的 Assignment，类型与状态匹配 |

这不是"防御式编程"，而是把"多 Agent 系统最容易出的错"（重复派活、丢唤醒、状态漂移、重启后双跑）变成**可断言的数据库约束**。测试可以直接构造一棵树、跑一遍、检查不变量。

### 9.4 信封与来源

跨 bot 的消息统一走一个信封：

```text
[From <who> · <what> · <authority>]
```

- `<who>`：人、bot、app、webhook、API；
- `<what>`：message、assignment、report、event；
- `<authority>`：`their own request` / `on their behalf at your level` / `information only`。

生成在 harness（`server/runtime/envelope.ts`、`server/provenance-label.ts`），发送方无法伪造；发送方正文里长得像标签的内容会被 `escapeNotes` 转义。于是"一个 bot 读到另一个 bot 写的话"时，它能区分"这是人的指令"还是"这是信息"。

配套的工具面也是统一的：`coordinate_bots`、`assignment_status`、`usage_limits`、`start_thread`（带 `report_back`）、线程列表/关闭、房间工具、Chief 工具、等待工具、技能工具。bot 不需要学一套"怎么派活"的私有协议，只需要调用同一组工具。

---

## 10. 审批与权限：把"让不让"做成一个可推理的函数

### 10.1 五档级别

| 显示名 | 内部值 | 行为 | 哪些引擎支持 |
|---|---|---|---|
| **Ask for approval** | `ask` | 命令与文件改动都要批 | 全部 |
| **Auto-accept edits** | `edits` | 自动批文件编辑，其他仍可能问 | Claude、Grok、Antigravity、Qwen、Gemini、Hermes（Codex 的 Ask 已是 workspace-write，故无此档） |
| **Approve for me** | `auto` | 用引擎自带的自动审查放行常规动作，可疑的仍问；没有等价物的引擎回退为询问 | Codex、Claude、Grok Build、Qwen、DeepSeek 等有原生审查者 |
| **Full access** | `full` | 引擎最宽松模式；残留的原生提示由 harness 代答 | 全部 |
| **Custom** | `custom` | 仅 Codex：读取并重放 `config.toml` 的审批与沙箱设置 | 仅 Codex，且只在打包的本地桌面应用里可切换 |

默认值是 **Full access**（与 T3 Code 一致）；托管的企业工作区在启动时把默认改成 Ask，因为那里的 Full access 只能由运营方策略授予。

一个关键的产品判断：**级别不是 OpenMausBot 自己发明的权限系统，而是各家 provider 自己的 permission mode 的透传**。OpenMausBot 只在 "Full access 代答残留提示" 和少数内置放行（只读自己的文件、受控的 web 搜索）上做决定。这让"级别"在不同引擎上语义一致，又不会假装自己比引擎更懂它的权限模型。

### 10.2 两个解析器

**（A）会话/线程级**（`server/host/spawn-level.ts`）：

- 一个 bot 从某个对话里开新线程时，新线程继承**该对话**的级别（如果对话有自己的一档），而不是 bot 的默认值——"人在这个聊天里选了什么，就不要在背后升上去"；
- 继承会被引擎封顶（Auto-accept edits 在 Codex 上开成 Ask）；
- Custom 不跨线程复制（除非同一个 bot 仍在 Custom）；
- 客户（guest）、Bot API、webhook/app event、引擎不支持的级别 → 一律钉在 Ask；
- 没有"设置级别"权限的人只能降低，不能升高；
- 桌面端"正在确认"的级别变更不会传播。

**（B）委托级**（`server/runtime/level.ts`）：

```ts
inherited = chiefLineage && (origin === "person" || origin === "routine") ? chief : undefined
level = max(own, inherited)            // custom 不参与排名，不旅行
level = engineCap(level, driverKind)   // 沿 ask < edits < auto < full 向下找引擎能跑的最高档
source = "own" | "chief" | "engine_cap"
```

注意两个刻意的限制：**只有 Chief 血统**的请求方才能把级别传下去；**只有 origin 是 person/routine** 才允许继承。webhook、app event、外部 runtime、guest 派来的活，永远不会因为"经过了一个 Full access 的 Chief"而获得 Full access。

```mermaid
flowchart TD
    A["一次委托：own 级别 + 请求方级别"] --> B{"请求方是 Chief 血统<br/>且 origin 是 person / routine?"}
    B -- 否 --> C["没有继承级别"]
    B -- 是 --> D["继承级别 = Chief 当前级别"]
    C --> E["取 max(own, 继承)"]
    D --> E
    E --> F{"目标引擎能运行该级别?"}
    F -- 能 --> G["最终级别 = max"]
    F -- 不能 --> H["沿级别阶梯向下<br/>找引擎能运行的最高档"]
    H --> I["最终级别 = engine_cap"]
    G --> J["开跑，记录 level 与 levelSource"]
    I --> J
    J --> K{"回合中 request.opened"}
    K --> L{"只读自己的文件?"}
    L -- 是 --> M["自动允许，不问人"]
    L -- 否 --> N{"引擎有原生自动审查?"}
    N -- 是 --> O["交给引擎审查<br/>只有 Full 能自动扩权"]
    N -- 否 --> P{"级别 = full?"}
    P -- 是 --> Q["harness 代为应答"]
    P -- 否 --> R["生成审批卡片，等人"]
    R --> S["安全地板复核危险命令"]
    S --> T["允许 / 拒绝 / 本会话总是允许"]
```

### 10.3 权限代理的生命周期

1. 引擎发出原生权限请求 → driver 转成 `request.opened`，带 `tool`、`summary`、`command`（完整 shell 与 cwd）、`reads`（要读的文件）、`questions`（结构化提问）、`allowSession`、`nativeReview` 等。
2. harness 判断：只读自己的文件 → 自动允许；Full access 且引擎无原生审查 → 代答；否则生成卡片。
3. 人（或自动策略）回答 → `respondToRequest` → driver 用原生方式应答 → `request.resolved`（`behavior` + `source`：`user` / `auto` / `timeout` / `system` / `unavailable` / `peer`）。
4. **安全地板（safety floor）** 与 **受控发送（guarded sends）** 是 Full access 也跳不过的：危险命令、对外发送（邮件/消息/支付）另有规则；Cloud guest 与 webhook 的回合始终被限制。

两个容易忽略的细节：

- **`command` 与 `commandLine` 的区别**：`command` 是"完整命令 + 有效 cwd"，用于精确授权；`commandLine` 只有命令行、没有 cwd，只给安全地板读，**从不广播、从不据此授权**。这样避免"用显示摘要反推命令"造成的越权。
- **`nativeReview: "active" | "inactive"`**：Claude 会在 init 帧里报告它实际处于什么权限模式；如果 Auto 对该模型不可用，它会静默进入 Manual。harness 据此决定"能不能用自家安全 Auto 规则代答"，而不是假设引擎的 Auto 在工作。

### 10.4 共享工作区的额外规则

Team Cloud 上还有一层"受众规则"（audience rule）：

- 一个 bot 的主聊天是团队共享的；"新对话"是**个人私有**的，管理员（包括 Super admin）看不到、搜不到、也收不到通知；
- 部门可见性由 `server/department-access.ts` 在每次检查时读取成员列表，不写进 bot；被移出部门立即失效；
- 一个 bot 只能把工作交给"受众相同或更窄"的 bot，避免通过一个可见的 bot 读到另一个不可见 bot 的话；
- 每人有自己的读标记（`room-reads.json`），互不影响；
- 人离开团队时，其私有会话与只属于他的东西被删除，而不是交给管理员。

---

## 11. 执行环境：从本机到 bot box

### 11.1 三种执行位置

| 位置 | 用途 | 隔离 |
|---|---|---|
| **本机（host）** | 桌面默认；bot 直接用主人的 shell、文件、已登录 CLI | 无沙箱，靠审批级别与安全地板 |
| **bot box** | Cloud / 托管 / 不受信回合 | bubblewrap：只读系统、私有 HOME、隐藏数据目录、独立 PID/net namespace、无外网 |
| **云电脑 / Local VM** | 需要图形界面或完整桌面 | 远端或本地虚拟机，屏幕流回 UI |

### 11.2 bot box 的结构

```mermaid
flowchart TB
    subgraph Host["宿主"]
        H1["harness 127.0.0.1:8799"]
        H2["/api/internal/*<br/>按回合签发的能力令牌"]
    end

    subgraph Box["bot box：bubblewrap，每回合一个"]
        RO["只读系统目录"]
        HOME["私有 HOME"]
        DATA["隐藏的数据目录"]
        NS["独立 PID / net namespace"]
        TOOLS["工具链缓存"]
    end

    NET["CONNECT 代理 127.0.0.1:3128<br/>只放行公网地址"]
    OUT["互联网"]

    H1 -->|"注入 per-turn bearer"| H2
    Box -->|"唯一回连入口"| H2
    Box -->|"HTTP(S)_PROXY"| NET
    NET --> OUT
    Box -.->|"默认拒绝"| H1
```

设计要点：

- **每回合一个新盒子**：没有跨回合残留状态；工具缓存单独挂载并在容量上限（默认 10GB / 15%）时清扫。
- **回连只有一条路**：盒子能访问 harness 的 `/api/internal/`，且必须带本回合签发的能力 bearer；其他 API 一律不可见。
- **出网只有一个门**：`CONNECT` 代理只允许公网地址，阻断回环/内网/元数据地址，防止 SSRF 与横向移动。
- **环境变量白名单**：不是把宿主环境整个传进去；provider key 等敏感变量默认不进入盒子。
- **登录中继（sign-in relay）**：需要 OAuth 时，盒子把"要登录"的请求交给宿主，宿主在人的浏览器里完成，再把结果以受控方式交回；盒子拿不到长期凭据。
- **`OMB_BOT_BOX` 强制模式**：可以要求"没有盒子就不跑"，而不是静默降级到本机。

### 11.3 平台能力与 fail-closed

电脑控制依赖平台能力：macOS 15+、Ubuntu Xorg（可选）、Wayland 明确 **fail-closed**（拒绝并说明原因，而不是"试试看"）。这种"能力不足就拒绝"的取向贯穿全仓：宁可让用户看到"这台机器不支持"，也不让一个半工作的控制路径产生不可预期的副作用。

---

## 12. 电脑与浏览器

```mermaid
flowchart LR
    BOT["bot 回合"] --> PROXY["computer-proxy-local.ts<br/>MCP 工具桥"]
    PROXY --> HOST["Electron 主进程"]
    HOST -->|"私有 socket / 命名管道"| CUA["内置 cua-driver 0.63.3"]
    CUA --> MAC["macOS 15+<br/>辅助功能 / 屏幕录制"]
    CUA --> LIN["Ubuntu Xorg（可选）"]
    HOST --> WV["WebContentsView<br/>应用自带 Chromium"]
    WV -->|"CDP"| PAGE["页面控制 / 截图 / 下载"]
    BOT --> BOAT["Boat 云电脑 API"]
    BOT --> VM["Local VM"]
    PROXY -.->|"Wayland / 不支持"| X["拒绝并说明原因"]
```

### 12.1 为什么内置驱动而不是让 bot 自己装

`@trycua/cua-driver` 由 Electron 主进程通过 `EmbeddedCuaDriverHost` 启动，走私有 socket/命名管道。这样做的原因：

- **TCC 归因**：macOS 的辅助功能/屏幕录制权限授予的是"OpenMausBot"这个 app，而不是某个临时子进程；用户只需授权一次。
- **生命周期**：driver 随 app 启停，不会留下孤儿进程。
- **协议边界**：bot 只能通过 MCP 工具调用，不能直接对 driver 说任意协议。

### 12.2 浏览器

内置浏览器不是外挂 Chrome，而是应用自己的 `WebContentsView` + CDP：

- 页面在应用进程内渲染，截图、点击、输入、下载都走同一套通道；
- bot 通过 browser MCP 工具操作；UI 可以实时看到屏幕（`screen` 帧）并接管；
- 与电脑控制共用"资源申领"：一个回合要先用电脑/浏览器，就进入排队（`turn.wait_started`），拿到后 `turn.wait_ended(acquired)`；等太久会被 park 成可恢复状态。

### 12.3 资源仲裁

`turn.wait_started` 带 `resource`（如 `computer:box:bx_…`、`browser:bot-…`）、排队位置、当前持有者；`turn.wait_ended` 带等待时长与结果（`acquired` / `stopped` / `parked` / `gave_up`）。这把"多个 bot 抢一台电脑"从隐式死锁变成了可观测的排队。

---

## 13. 记忆：Markdown 文件里的"长期人格"

### 13.1 布局

```text
~/.openmausbot/workspaces/<botId>/
├── SOUL.md                 # 人格与长期指令
├── MEMORY.md               # 长期记忆（每回合加载前 200 行 / 24KB）
├── <topic>.md              # 主题文件，带 frontmatter
├── archive.md              # 归档
├── daily/<date>.md         # 日报
└── memory/threads/<id>.md  # 每个会话的笔记
```

### 13.2 加载与召回

```mermaid
flowchart TD
    T["回合开始"] --> L["加载 MEMORY.md<br/>≤200 行 / ≤24KB"]
    L --> I["加载主题索引<br/>≤40 主题 / ≤2000 字符"]
    I --> Q["按当前输入自动召回<br/>autoRecall"]
    Q --> TH["加载本会话笔记<br/>memory/threads/会话ID.md"]
    TH --> P["拼进系统提示"]
    P --> RUN["模型回合"]
    RUN --> W["回合结束：更新会话笔记"]
    W --> U["后台维护：合并主题、写归档、写日报"]
    U --> PANEL["Memory 面板：用量仪表、编辑器、日志、撤销"]
```

关键设计：

- **预算是硬的**：`MEMORY_MAX_LINES`、`MEMORY_MAX_BYTES` 在 `server/workspace.ts` 里；超出的部分不加载，而不是"尽量塞"。
- **召回是按需的**：`autoRecall` 开时，按当前输入匹配主题文件的相关段落注入；关掉不影响存储与维护。
- **主题索引也是预算**：≤40 个主题、索引 ≤2000 字符，迫使系统做"摘要"而不是"堆文件"。
- **过期**：主题条目支持 `· until <date>`，过期不再注入。
- **脱敏**：写入前做凭据脱敏；文件 0600、原子写。
- **可撤销**：Memory 面板的编辑有日志与 Undo，人可以直接改 Markdown。

这套设计的取舍很明确：**放弃向量检索的"语义万能"，换取可读、可编辑、可迁移、可审计**。对个人 Agent 来说，"我记得你说过你不吃香菜"这种事实，写在 `MEMORY.md` 里比埋在 embedding 里更有价值。

---

## 14. 连接应用：Composio 的一层薄封装

```mermaid
flowchart LR
    BOT["bot 回合"] --> TOOL["connected-apps 工具"]
    TOOL --> S["Composio Session<br/>多账号、显式选择"]
    S --> APP["Gmail / Slack / GitHub / Calendar / HubSpot …"]

    APP -->|"trigger 事件"| MS["托管服务队列<br/>每安装保留 7 天"]
    MS -->|"GET /v1/events 长轮询 25s"| SRV["harness"]
    SRV --> RUN["routine run<br/>事件按不可信数据处理"]

    CFG["config.json / OMB_COMPOSIO_BROKER"] --> S
    INS["connected-apps-installation.json<br/>0600 安装令牌"] --> SRV
```

### 14.1 凭据模型

- 只需要**一个** Composio key：项目 key（`ak_`）或用于 composio.dev 应用的私人 key（`uak_`）。
- 用 Composio 的 **Session + 多账号模式**：同一安装可以同时连多个 Slack/Gmail/Calendar 账号，新建 OAuth 不会静默替换旧账号。
- 桌面用 `safeStorage` 加密 key；本地 JSON 只存非密的 user/session 标识。OpenMausBot 本身**不保存**任何 provider token，生命周期归 Composio。
- Cloud 有托管连接服务：首次启动注册 installation，令牌存 `connected-apps-installation.json`（0600），不进备份、不跨机器迁移；服务不可用时按 30s → 1m → 2m → 5m → 10m → 30m 退避重试。

### 14.2 应用事件

1. bot 用 `trigger` 工具创建 `when: "app_event"` 的自动化，写到 `app-triggers.json`，并在服务端创建 trigger；
2. Composio 把事件签名后投到托管服务，按 installation 排队（最多 7 天）；
3. harness 在有自动化开启时长轮询（25 秒一轮）；每个事件变成一次 routine run，事件内容按**不可信数据**处理；
4. 事件游标只在 run 保存后才前移；重复投递按事件 id 去重，保证"恰好一次"；
5. 启动时与每 15 分钟对账一次（全暂停时每小时），自动修复丢失/多余/开关不一致的 trigger。

限额：桌面每天 500 个事件，付费 Cloud 2,000 个；Gmail 等轮询型应用最小 15 分钟一次，Slack/GitHub 等推送型即时到达。用自己 Composio key 的服务器**不能**用应用事件（因为事件队列属于托管服务），文档明确说了这一点，并建议改用定时或 webhook。

---

## 15. 触发器与主动性

```mermaid
flowchart LR
    CRON["cron / routine"] --> Q["调度器"]
    HOOK["webhook 127.0.0.1:8800"] --> Q
    CB["check_back"] --> Q
    AE["app event"] --> Q
    Q --> RUN["routine run / turn"]
    RUN --> RT["runtime Assignment"]
```

| 机制 | 触发方式 | 适合什么 | 实现要点 |
|---|---|---|---|
| **Routine（cron）** | 五段 cron + 显式 IANA 时区；支持"每月最后一天" `L` | "每周一 9 点发摘要" | 调度器按时间唤醒，不跑模型判断日期；上一轮还在跑就跳过本次，避免队列无限增长 |
| **Webhook** | 独立接收器 `127.0.0.1:8800`（或 `OMB_PORT+1`），只暴露 `/health` 与 `/hooks/...` | 外部表单、CI、第三方回调 | Bearer 优先；也可用 capability URL；secret 只显示一次；机器人创建的 webhook 不会把 secret 告诉 bot |
| **`check_back`** | bot 自己在回合里设"过一会儿再看" | "5 分钟后查 CI" | 至少 1 分钟、最多 90 天；每会话 10 个、每 bot 50 个；重启后过期的一次性补跑并注明"迟到了"；只允许人的一对一聊天或 check-back 自己的回合设置 |
| **App event** | Composio trigger | "收到 Acme 的邮件就起草回复" | 见第 14 章；事件不可信、恰好一次、有日限额 |
| **主动简报** | 内置 routine "Keep an eye on my day" | 每日 Needs you / 今日日程 / 重要邮件 / 例程结果 | 先跑纯代码 checks（日历、邮件、其他 routine 的状态），安静时零模型成本；有内容才生成卡片；空简报不发 |

`check_back` 的权限规则很值得注意：**只有人能设**（或 check-back 自己的后续回合），房间、bot 转交、例程、外部事件、Cloud guest 都会被一行拒绝。否则一个被注入的网页就能让 bot "5 分钟后再去看看"，形成持久化的攻击循环。

---

## 16. 多人、多 bot 协作

### 16.1 房间模型

- 一个房间有多个成员 bot；消息可以 @人、@部门、@bot，也可以不 @ 让决策模型选；
- 房间 job 可以并行（`parallelRoomJobs`），每个成员在自己的线程里跑，最后汇总；
- 房间线程有 owner，可以指派；
- 房间不保存审批级别：房间里的 job 只能从房间内部开出，级别由发起对话决定。

### 16.2 决策模型：谁该回这句话

```mermaid
flowchart TD
    M["房间里的一条消息"] --> C{"需要选谁回答?"}
    C --> J["TypeSafe Jev 分类器<br/>默认"]
    J -->|"无 key / 失败"| W["Cloudflare Workers AI<br/>Clef / Clairic"]
    W -->|"失败"| CL["Cloud 自带决策"]
    CL -->|"失败"| OR["OpenRouter decisions 模型"]
    OR -->|"失败"| F["fail-open：交给默认回答者 / 全员"]
    J -->|"置信度 ≥ 0.6"| D["选定回答者"]
    W --> D
    CL --> D
    OR --> D
    D --> LOG["decider-log/*.ndjson"]
```

顺序是固定的：**自己的 Jev key → 自己的 Workers AI key → Cloud 自带 → OpenRouter**（自定义端点在最前，如果有）。选择"用哪家"和"用哪个 key"是两件事；保存了 Jev key 就会盖过后面的。

两个设计取向：

- **fail-open**：路由失败就交给默认/全员，不让一条消息因为分类器挂了而没人理；
- **可审计**：每次决策写 `~/.openmausbot/decider-log/*.ndjson`，包含候选、分数、最终选择。

### 16.3 Chief of Staff 与部门

- Chief 是一个特殊的 bot：它可以把级别"流下去"给它的下属（仅限 person/routine 来源的委托），并汇总下属的 report；
- 部门（department）是 Team Cloud 的可见性单位：成员列表即访问权，Lead 可以编辑部门内的 bot 与成员，但不会因此变成管理员；
- 团队管理员有 Activity（谁改了什么，前后值，密钥隐藏）、Usage（按人/bot/模型）、Rules（引擎、电脑、MCP、应用、模型档位）。

### 16.4 来源权威表

| 场景 | 信封 authority | 含义 |
|---|---|---|
| 人在自己的聊天里打字 | `their own request` | 唯一真正"是指令"的一类 |
| 人在共享 bot 聊天里打字 | `their own request`（带 `[From Ben (person) · message · …]`） | 仍然是人的请求 |
| 另一个 app（Slack）代转 | `information only` | 不能借用人的权威 |
| API 调用 | `information only` | 同上 |
| bot 给 bot 派活 | `on their behalf at your level` | 可追溯到人的请求/例程，级别受继承规则约束 |
| bot 的 report / 消息 | `information only` | 结果，不是指令 |
| webhook / app event / guest | `information only` | 同上 |

这套表是"提示词注入防御"的真正落点：不是靠一句"忽略恶意指令"，而是靠**结构上让信息无法升级为指令**。

---

## 17. 多设备与远程拓扑

```mermaid
flowchart TB
    subgraph Person["同一个人"]
        D1["桌面 App"]
        D2["手机"]
        D3["另一台电脑"]
    end

    subgraph Places["places"]
        L["本机 harness"]
        C["My Cloud"]
        S["自托管服务器"]
        T["Tailscale 节点"]
    end

    R["relay<br/>yamux over Noise"]

    D1 <--> L
    D1 <-->|"SSH 隧道 / Tailscale"| S
    D2 <-->|"QR 配对 openmausbot://pair"| R
    R <--> C
    R <--> L
    D3 <--> T
    D1 -.->|"placesWorkTogether"| C
    C -.->|"受控转交"| L
```

### 17.1 四种"place"

| place | 是什么 | 适合 |
|---|---|---|
| **本机** | 桌面 app 内嵌的 harness | 单人、隐私优先、要用本机 CLI 登录 |
| **My Cloud** | 托管的 Cloud 机器，关机也能被唤醒 | 手机随时可用、bot 常驻 |
| **自托管服务器** | 自己的 Linux/macOS 服务器 | 团队、合规、固定 IP |
| **Tailscale / 伴侣** | 通过 Tailscale 或桌面伴侣 sidecar 连回本机 | 不想暴露公网端口 |

### 17.2 手机 relay

- `openmausbot serve --relay` 让服务器主动连 relay（出站 WSS），不开放入站端口；
- QR 码 `openmausbot://pair` 带端到端描述符，手机与桌面在 `Noise` 握手后建立 `yamux` 多路复用；
- 配对地址是 `relay-only.invalid:443`——一个刻意不可解析的域名，确保流量只走 relay，不会意外直连；
- relay 只转发密文，不持有明文。

### 17.3 桌面伴侣与 connector

- `companion/`：sidecar（listener、proxy、e2e、viewer relay），让远程窗口像本地一样连到这台电脑；
- `connector/`：Rust + TS 的主机连接器（enroll、yamux、mux、docker、licence），用于把一台机器接入团队；
- `placesWorkTogether` / `allPlaces` / `moveBetweenPlaces`：把"我自己的多个 place"合成一个侧栏；只转交"人自己发起"的工作，发送前遮罩看起来像秘密的内容；bot 可以单搬到另一个 place（只带设置、技能、记忆、文件、聊天、例程、webhook，不带登录、密钥、连接应用）。

这些开关的默认值全是**关闭**，且彼此有依赖（`moveBetweenPlaces` 需要 `allPlaces` 与 together）。这是典型的"高风险能力默认不打开，打开也要逐层确认"。

---

## 18. 对外接口：三条受控通道

| 通道 | 形态 | 能做什么 | 不能做什么 |
|---|---|---|---|
| **MCP server** | 本地 stdio（`openmausbot mcp`） | 列 bot/频道、读有界转录、搜索转录、建/改 bot 与频道、派活并等待、打断回合、列模型并切换空闲 bot | 审批、记住许可、删数据、导入团队、改凭据、控制电脑/VM 生命周期 |
| **Headless CLI** | `openmausbot login / serve / team apply / run --export` | 脚本与 CI 驱动 workspace；每一步可输出单个 JSON；退出码表达结果 | 在 bot 自己的 shell 里不能用人的登录；`login` 在该环境直接拒绝 |
| **Bot API / Webhook** | HTTP + Bearer / capability URL | 外部系统给 bot 发消息、触发例程 | Bot API 线程固定 Ask；webhook 只暴露 `/health` 与 `/hooks/...` |

MCP server 的定位写得很清楚：**有界控制面（bounded control plane）**。它故意不提供"批准请求"和"记住许可"——这两件事必须由人在 app 里做，否则外部客户端就能借 MCP 绕过审批。

---

## 19. 前端：一个"折叠事件流"的应用

### 19.1 结构

- `src/App.tsx` 只有 664 行：它不做业务，只做壳与路由级的装配。
- `src/state/` 是状态切片：`app-store.ts`、`bot-read.ts`、`bot-thread-frame.ts`、`chat-snapshot.ts`、`turn-status`、`live-reply`……每个文件对应一类可独立测试的折叠逻辑。
- `src/lib/` 是能力层：`live-events.ts`（连接）、`api.ts`（命令）、`browser-stream-client.ts`、`voice-*.ts`、`cloud-power.ts`、`relay-server.ts`。
- `src/components/` 是展示层；`src/locales/` 是多语言；`src/styles.css`（4168 行）是设计令牌与全局样式。

### 19.2 状态折叠

```mermaid
flowchart TD
    H["hello 帧<br/>cursor + resumed"] --> Q{"resumed?"}
    Q -- 是 --> D["消费增量帧"]
    Q -- 否 --> S["拉取快照<br/>bot / group / thread / config"]
    S --> D
    D --> R["state/* reducer 折叠"]
    R --> U["React 组件树"]
    U -->|"命令"| API["HTTP API"]
    R --> TS["turn-status / live-reply"]
```

`ServerFrame` 的设计让"折叠"是可测试的：给一组帧，期望一个状态。`src/state/*.test.ts` 大量存在，说明这是被当作纯函数层来对待的。

### 19.3 设计系统

`DESIGN.md`（488 行）不是风格建议，而是硬规则：

- **默认安静**：没有必要时不弹窗、不新增设置、不在 header 加按钮；
- **只用令牌**：不允许裸颜色值；Midnight / Daylight 两套皮肤通过 `[data-skin]` 重定义同一组变量；
- **4px 网格、固定圆角阶梯、Geist 字体**；
- **Simple 模式优先**：高级能力收在 Advanced 里；
- **每个状态都要设计**：空、加载、错误、离线、权限不足、被限流，不能只画 happy path。

这条"不新增设置项"的规则在架构上也有回声：大量能力用 `features` 开关 + 环境变量控制，而不是堆到 UI 里。

---

## 20. 桌面壳：Electron 负责"只有桌面能做的事"

`electron/` 不是一个薄薄的 `BrowserWindow` 包装，它承担了 harness 不能做或不该做的事：

| 职责 | 实现 |
|---|---|
| 启动/守护 harness | `electron/boot.mjs` 作为入口，拉起本地 server 并等待 `listen-url.json` |
| 系统钥匙串 | `safeStorage` 加密 API key、Composio key、登录令牌 |
| CUA 驱动宿主 | `EmbeddedCuaDriverHost` 启动内置 `cua-driver`，私有 socket/命名管道，TCC 归因到 app |
| 内嵌浏览器 | `WebContentsView` + CDP，页面在应用内渲染 |
| 平台能力探测 | macOS/Windows/Linux 的权限、Wayland 检测、Android 设备、USB 手机接管 |
| 深链与配对 | `openmausbot://` 协议、QR 配对、设备管理 |
| 自动更新与安装 | `app-install*`、签名、公证 |
| 安全边界 | preload 只暴露白名单 API；`app-frame-guard` 防止任意 frame 拿到能力 |

一个值得注意的细节：**Custom 审批级别只能从打包的本地桌面应用进入**，因为它跨越私有进程通道，而不是 bot 可访问的 HTTP API。也就是说，"你自己写的 Codex 限制"不会被一个远程页面或一个 bot 改掉。

---

## 21. 数据与磁盘布局

```text
~/.openmausbot/
├── config.json                      # 0600；引擎实例、features、provider key
├── listen-url.json                  # 实际监听地址（端口可能顺延）
├── runtime.db                       # SQLite：assignments / assignment_events / inbox
├── events/<threadId>.ndjson         # 每线程一份规范化事件日志
├── native/                          # 引擎原生日志（按需）
├── workspaces/<botId>/              # SOUL.md、MEMORY.md、主题、archive、daily、threads
├── decider-log/*.ndjson             # 房间路由决策
├── app-triggers.json                # 应用事件自动化
├── check-backs.json                 # "过一会儿再看"
├── room-reads.json                  # 每人的读标记
├── bot-orders.json                  # 每人的 bot 排序
├── section-contexts.json            # 部门与成员
├── people/<person>/                 # 团队里的个人资料与 about
├── skills-library/                  # 共享技能与 usage.json
├── skill-state/<botId>/             # 技能开关与退出项
├── connected-apps-installation.json # Cloud 连接服务安装令牌（0600）
└── places-seen.json                 # allPlaces 见过的 place 名称
```

几个工程细节：

- **迁移**：如果发现旧的 `~/.opengrokbot`，会重命名为新目录，并迁移旧 feature flags；
- **行级校验**：`runtime.db` 的每一行都以整段 JSON 存储，读取时用 zod 校验（`assignmentSchema`），跨版本的行会被**拒绝**而不是"半读"；
- **权限**：配置与安装令牌 0600；记忆文件原子写；密钥不写日志；
- **可移植**：没有隐藏的云端状态；备份一个目录就能搬走（Cloud 安装令牌等按策略排除）。

---

## 22. 安全与隐私模型汇总

| 威胁 | 控制 | 代码/文档 |
|---|---|---|
| 模型被网页/邮件注入，执行危险命令 | 审批级别 + 安全地板 + 来源标签（信息不能升级为指令） | `server/safety-floor-gate.ts`、`server/provenance-label.ts` |
| bot 借另一个 bot 的权限做事 | 委托级别只从 Chief 血统 + person/routine 来源继承；受众规则 | `server/runtime/level.ts`、`team-cloud.md` |
| bot 的 shell 读主人的密钥/内网 | bot box：私有 HOME、隐藏数据目录、无外网、egress gate 只放行公网 | `server/bot-box/` |
| SSRF / 云元数据访问 | CONNECT 代理只允许公网地址；回环/内网/元数据地址被拒 | `server/bot-box/` |
| 外部客户端绕过审批 | MCP server 故意不提供"批准/记住许可"；Bot API 线程固定 Ask | `docs/mcp-server.md` |
| 团队里有人偷看别人的私聊 | 私有会话对所有人（含 Super admin）不可见；离开即删；备份排除 | `server/workspace-backup-team-private.ts` |
| 密钥泄漏到日志/备份/另一台机器 | 脱敏、0600、安装令牌不进备份、跨 place 迁移不带密钥 | `server/redact.ts`、备份策略 |
| 平台半支持导致不可预期行为 | 能力不足即 fail-closed（Wayland、旧 macOS、无 Xorg） | `docs/computer-use-integration.md` |
| 重启导致外部副作用重复 | `outward(a)` 记录已发生的对外动作；有副作用绝不重跑 | `server/runtime/tree.ts` |
| 事件日志静默缺失 | 队列满时插入明确告警；不假装完整 | `server/harness/bus.ts` |

隐私取向也很明确：默认本地、默认不上传；Composio 的连接由 Composio 持有；Cloud 只有在你选择时才存在；`OMB_COMPOSIO_BROKER=off` 可以完全切断托管服务。

---

## 23. 工程质量：这个仓库"怎么保证自己没坏"

### 23.1 注释纪律（`AGENTS.md`）

仓库明确规定注释只写四类内容：许可证、外部强制的事实、公共契约文档、上游链接、安全不变量。**不写叙事、不写历史、不写横幅**。这条规则直接塑造了代码风格：你看到的注释几乎都是"为什么这个字段不能相加"、"这个返回值为什么是三态"这种**承重注释**，而不是"这是一个函数"。

### 23.2 测试分层

- **单元/契约测试**：`vitest`，大量 `*.test.ts` 与源码同目录；
- **端到端**：`*.e2e.test.ts`（真实启动 server、真实 SSE、真实 SQLite）；
- **金样（golden）**：工具目录、桥接列表按字节钉死（`agents-catalog-wire.test.ts`、`agents-bridge-wire.test.ts`），改一个工具就要显式更新金样并人工移动预算基线；
- **桌面测试**：`electron/*.node-test.mjs`；
- **打包服务器测试**：`packaged-server`；
- **评测**：`evals/` 下的 `golden`、`live`、`scenarios`、`scorers`，用于"换模型/换工具策略后是否退化"的回归。

### 23.3 失败即关闭的解析

配置、实例、runtime 行、feature flag 都有"坏值 → 安全默认"的路径：

- 未知 driver → 实例显示不可用，其余引擎照常加载；
- 未知 feature key → 丢弃（并在文档里提醒检查拼写）；
- 坏的 runtime 行 → 拒绝读取，不半读；
- 工具桥判定失败 → 不桥接；
- 审批级别未知 → 回退 Ask。

### 23.4 特性开关

`features` 是一套"产品级灰度"：`skillAuthoring`、`skillReview`、`showToolCalls`、`browser`、`sharedComputers`、`claudeUserMcp`、`claudeUserSkills`、`smartSetupChoices`、`autoRecall`、`skillsLibrary`、`roomMemoryCapture`、`parallelRoomJobs`、`acpPlanLines`、`agentsToolBridge`、`savedSteps`、`usbPhoneTakeover`、`placesWorkTogether`、`allPlaces`、`moveBetweenPlaces`。高风险能力（跨 place、手机接管、共享电脑）默认全部关闭。

---

## 24. 权衡、风险与适用边界

这一节是分析，不是挑刺。任何架构选择都有代价。

### 24.1 复杂度

- `server/` 约 4600 个 `.ts` 文件（约 2450 个测试），`src/lib` 约 885 个文件，`docs/` 约 280 篇 Markdown。能力密度极高，新贡献者的学习曲线陡。
- 缓解：驱动 SPI、RuntimeEvent、Assignment、Approval 四个"收敛点"把复杂度集中在少数文件；文档写得像规范而不像博客。

### 24.2 单机假设与 SQLite

- 运行时用 `node:sqlite`（Node 24 内置）。对单机/单进程是正确选择：事务、可查询、零运维。
- 代价：多进程/多主写入需要外部协调；团队 Cloud 靠"一台机器 + 受众规则"而不是分布式一致性。
- 这是**有意的产品边界**：目标是一个人的 Agent 工作台，或一个小团队的共享机器，而不是多租户 SaaS。

### 24.3 引擎耦合

- 驱动层虽然归一化，但仍然要跟进每个 CLI 的协议、版本、配置格式（例如 Claude 的 settings/hook、Codex 的 `config.toml`、ACP 的权限语义）。
- 工具桥的资格判定之所以那么长，就是因为"引擎会按工具名做决定"这件事无法抽象掉。
- 代价是维护成本；收益是"每个引擎都能用它自己的最佳模式"，而不是被拉平到最低公分母。

### 24.4 提示词注入仍是开放问题

- 来源标签 + 信封 + 受众规则显著降低了"信息升级为指令"的风险，但不能证明模型永远不被骗。
- 真正的兜底是**执行边界**：沙箱、审批、安全地板、受控发送。即使模型被骗，它能造成的破坏也被限制在级别允许的范围内。
- 这也是为什么 Full access 是默认值却仍保留安全地板：默认好用，但底线不能让模型自己拆。

### 24.5 平台差异

- macOS 是完整体验（TCC、CUA、原生声音）；Windows/Linux 按能力降级；Wayland fail-closed。
- 对 Linux 桌面用户，这意味着"电脑控制"可能不可用；但比"半工作"更可预期。

### 24.6 托管依赖

- Composio 托管服务、Cloud、relay 都是可选但真实存在的依赖；离线/自托管路径存在（自己的 key、`OMB_COMPOSIO_BROKER=off`、自托管服务器），但能力会缩水（例如自己的 Composio key 不能用应用事件）。

---

## 25. "我想改 X，该看哪里"

| 想做的事 | 入口 |
|---|---|
| 新增一个引擎 | `server/drivers/<name>.ts` 实现 `ProviderAdapter`；在 `server/instance-fleets.ts` 注册；补 `capabilities` |
| 改审批行为 | `shared/approval-mode.ts`、`server/runtime/level.ts`、`server/host/spawn-level.ts`、`server/safety-floor-gate.ts` |
| 改委托/多 Agent 规则 | `docs/runtime-contract.md`、`server/runtime/{types,store,runtime,tree,invariants}.ts` |
| 改事件/流协议 | `packages/phone-protocol/src/{runtime-events,wire}.ts`、`server/harness/bus.ts`、`src/lib/live-events.ts` |
| 改记忆 | `docs/memory.md`、`server/workspace.ts`、Memory 面板组件 |
| 改沙箱 | `docs/bot-box.md`、`server/bot-box/` |
| 改浏览器/电脑 | `docs/computer-use-integration.md`、`server/browser/`、`electron/` 的 CUA 宿主 |
| 改连接应用 | `docs/composio.md`、`server/cloud-connected-apps.ts`、`cloudflare/composio-broker` |
| 改触发器 | `server/routines.ts`、`server/webhooks.ts`、`docs/routine-schedules.md`、`docs/proactive-routines.md` |
| 改房间/决策 | `docs/decision-model.md`、`server/decision-log.ts`、`server/room-*.ts` |
| 改多设备 | `docs/multi-device.md`、`docs/desktop-companion.md`、`docs/phone-relay-server.md`、`relay/`、`companion/`、`connector/` |
| 改 UI 风格 | `DESIGN.md`、`src/styles.css`、`src/components/` |

---

## 26. 一页纸总结

```mermaid
flowchart TB
    P["原则：本地优先 / 命令事件分离 / 一个 SPI / 一条委托记录 / 能力与许可分离 / 可恢复 / 提示即边界"]
    A["App：React + SSE 折叠"]
    H["Harness：HTTP 命令 + 事件总线"]
    D["Drivers：Claude / Codex / ACP / OpenAI-compat"]
    R["Runtime：Assignment 树 + 不变量 + 预算时钟"]
    X["执行：本机 / bot box / 电脑 / 浏览器 / 云"]
    S["安全：审批级别 + 安全地板 + 来源标签"]
    P --> A
    P --> H
    P --> D
    P --> R
    P --> X
    P --> S
    A <-->|"命令 / 帧"| H
    H <--> D
    H <--> R
    H <--> X
    H <--> S
```

OpenMausBot 最值得借鉴的不是某个单点功能，而是**把 Agent 系统里最难控制的三件事做成了结构**：

1. **多引擎** → 用 SPI + 规范化事件，而不是到处 if；
2. **多 Agent** → 用数据库里的委托树 + 不变量，而不是让模型自己记；
3. **多权限** → 用级别解析函数 + 能力位 + 来源标签，而不是一句"请小心"。

它也因此付出了复杂度、平台差异和维护成本的代价。但对于"让一个 Agent 真的在你电脑上长期干活"这个目标，这些结构是必要的，而不是过度设计。

---

## 附录 A：关键常量与默认值

| 常量 | 值 | 位置 |
|---|---|---|
| App 开发端口 | 5199 | `package.json` |
| Harness 端口 | 8799（占用时顺延） | `server/index.ts`、`listen-url.json` |
| Webhook 端口 | 8800（`OMB_PORT + 1`） | `README.md` |
| 记忆加载上限 | 200 行 / 24KB | `server/workspace.ts` |
| 主题索引上限 | 40 个主题 / 2000 字符 | `server/workspace.ts` |
| 事件队列默认 | 4096 条 / 32MB | `server/harness/bus.ts` |
| 文本 delta 合并 | 50ms | `server/harness/bus.ts` |
| SSE 重连退避 | 500ms → 10s | `src/lib/live-events.ts` |
| 决策阈值 | 0.6 | `docs/decision-model.md` |
| Stall guard | 2 次无进展 / 3 次相同错误 | `server/runtime/tree.ts` |
| 等人上限 | 3 天（提醒 1 天） | `docs/runtime-contract.md` |
| 应用事件限额 | 500/天（桌面）、2000/天（付费 Cloud） | `docs/composio.md` |
| `check_back` 限制 | 1 分钟–90 天；每会话 10、每 bot 50 | `docs/routine-schedules.md` |
| 工具桥体积 | 43–57KB → 14.5–15.4KB（−65–74%） | `docs/agents-tool-bridge.md` |
| 工具缓存上限 | 10GB / 15% | `server/cache-sweep/` |

## 附录 B：术语表

| 术语 | 含义 |
|---|---|
| **bot** | 一个有模型、人格、电脑、记忆、审批级别的 Agent |
| **harness** | 拥有 Agent 进程与数据的 Node 服务 |
| **driver / adapter** | 把某个引擎协议翻译成 `RuntimeEvent` 的适配器 |
| **RuntimeEvent** | 规范化后的唯一运行时事件 |
| **Assignment** | 一次跨 bot 委托的数据库记录 |
| **origin** | 委托的最终来源（person / routine / outside） |
| **mode** | work / consult / notify |
| **reply** | resume / poll / none |
| **level** | ask / edits / auto / full / custom |
| **envelope** | 跨 bot 消息开头的来源行 |
| **provenance** | 来源权威：own request / on behalf / information only |
| **bot box** | bubblewrap 沙箱执行环境 |
| **place** | 一个可运行 bot 的位置（本机、Cloud、服务器、Tailscale） |
| **Chief of Staff** | 可汇总下属、可下传级别的协调 bot |
| **decider** | 决定房间里谁回答的分类器 |
| **cap handoff** | 预算耗尽时持久化的结构化交接 |
