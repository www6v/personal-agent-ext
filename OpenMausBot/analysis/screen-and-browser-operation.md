# OpenMausBot 的 Bot 如何操作屏幕与浏览器

## 目录

- [0. 先看这一页：三种"手"到底是什么](#0-先看这一页三种手到底是什么)
  - [0.1 一句话版本](#01-一句话版本)
  - [0.2 三种操作对照表](#02-三种操作对照表)
  - [0.3 用三个具体任务理解](#03-用三个具体任务理解)
  - [0.4 三个最容易混的点](#04-三个最容易混的点)
  - [0.5 怎么选：一张图](#05-怎么选一张图)
- [1. 总体架构：谁在指挥，谁在动手](#1-总体架构谁在指挥谁在动手)
  - [1.1 人话版：五个角色](#11-人话版五个角色)
  - [1.2 技术架构图](#12-技术架构图)
  - [1.3 组件职责](#13-组件职责)
- [2. 一次任务怎么跑起来](#2-一次任务怎么跑起来)
  - [2.1 人话版：像点外卖](#21-人话版像点外卖)
  - [2.2 挂载流程](#22-挂载流程)
  - [2.3 门禁卡：turn capability](#23-门禁卡turn-capability)
  - [2.4 为什么工具要按地点裁剪](#24-为什么工具要按地点裁剪)
- [3. 第一种：内置浏览器](#3-第一种内置浏览器)
  - [3.1 它到底是什么](#31-它到底是什么)
  - [3.2 模型看到的"按钮"](#32-模型看到的按钮)
  - [3.3 浏览器引擎的四种跑法](#33-浏览器引擎的四种跑法)
  - [3.4 一次点击的完整链路](#34-一次点击的完整链路)
  - [3.5 安全与并发](#35-安全与并发)
  - [3.6 人看到什么](#36-人看到什么)
- [4. 第二种：本机桌面](#4-第二种本机桌面)
  - [4.1 它和浏览器最大的区别](#41-它和浏览器最大的区别)
  - [4.2 谁在真正动手：cua-driver](#42-谁在真正动手cua-driver)
  - [4.3 一次点击/看屏的链路](#43-一次点击看屏的链路)
  - [4.4 "电脑"有五种来源](#44-电脑有五种来源)
  - [4.5 安全与并发](#45-安全与并发)
- [5. 第三种：远程电脑](#5-第三种远程电脑)
  - [5.1 Cloud（Boat）](#51-cloudboat)
  - [5.2 Local VM / VPS](#52-local-vm--vps)
  - [5.3 借用的电脑](#53-借用的电脑)
  - [5.4 三种远程方式怎么选](#54-三种远程方式怎么选)
- [6. 端到端：三种操作怎么配合](#6-端到端三种操作怎么配合)
  - [6.1 决策流程图](#61-决策流程图)
  - [6.2 地点是怎么选的](#62-地点是怎么选的)
  - [6.3 失败或不确定时怎么办](#63-失败或不确定时怎么办)
  - [6.4 一个混合任务例子](#64-一个混合任务例子)
- [7. 关键设计结论（通俗版）](#7-关键设计结论通俗版)
- [8. 代码索引](#8-代码索引)
- [9. 观察与边界](#9-观察与边界)

---

> 分析对象：`OpenMausBot-main`（package `openmausbot` v0.1.199，无 `.git` 元数据）
> 结论基于源码与仓库内设计文档（`docs/computer-use-integration.md`、`docs/browser-packaging.md`、`docs/linux-desktop.md` 等）。
> 文中 `file:line` 均可在该快照中直接定位。
> 全部 8 张 mermaid 图已用 `@mermaid-js/mermaid-cli` 实际渲染验证通过。

**阅读建议**

- 只想搞懂"三种操作有什么区别"：看第 0 章，五分钟够。
- 想知道"Bot 点一下背后发生了什么"：看第 2、3、4 章。
- 想排查问题或改代码：看第 6、8 章。

**图目录**

| 图 | 内容 | 位置 |
|---|---|---|
| 图 1 | 三种操作怎么选 | §0.5 |
| 图 2 | 总体架构 | §1.2 |
| 图 3 | 一个回合如何挂载工具 | §2.2 |
| 图 4 | 浏览器引擎路由 | §3.3 |
| 图 5 | 一次浏览器点击的调用链 | §3.4 |
| 图 6 | 本机屏幕调用的门禁分层 | §4.3 |
| 图 7 | 本机点击 / 看屏时序 | §4.3 |
| 图 8 | 端到端任务流程与决策 | §6.1 |

---

## 0. 先看这一页：三种"手"到底是什么

### 0.1 一句话版本

Bot 不是"一个会自己看图点鼠标的 AI"，它更像**一个会用工具的人**。它面前有三种"手"：

1. **内置浏览器**：只在一个网页里操作。像给 Bot 配了一台专用 Chrome。
2. **本机桌面**：坐在你的电脑前，用你的鼠标键盘操作整台电脑。
3. **远程电脑**：坐在另一台电脑前，通过屏幕和网络操作那台电脑。

这三种"手"不是三个不同的 Bot，而是同一套 MCP 工具协议后面的三个执行端。Bot 接到任务后，先判断"这事要在哪里做"，再调用对应工具。

### 0.2 三种操作对照表

| 对比项 | ① 内置浏览器 | ② 本机桌面 | ③ 远程电脑 |
|---|---|---|---|
| **操作对象** | 一个网页标签 | 整台电脑：应用、窗口、系统弹窗、被允许的本机文件 | 另一台电脑的整张桌面 |
| **典型任务** | 打开网页、查资料、填表、下单、抓取信息 | 打开 Excel 改表、点桌面应用、处理系统弹窗 | 在云电脑上跑脚本、用云端软件、长时间任务 |
| **Bot 调用的工具** | `agent_browser_open`、`agent_browser_click`、`agent_browser_fill` … | `click`、`type_text`、`press_key`、`screenshot`、`get_window_state` … | 和本机桌面类似，但由云电脑 / VM / 借用的电脑提供 |
| **真正跑在哪里** | 本机 Chrome（默认 agent-browser 引擎） | 本机 cua-driver 守护进程 | Boat 云电脑 / 容器 / 另一台电脑 |
| **登录态** | Bot 自己的浏览器 profile，和你日常 Chrome 分开 | 你电脑上应用自己的登录态 | 那台远程电脑自己的登录态 |
| **你能看到什么** | Browser 标签里的实时画面，可随时接手 | Computer 标签的截图 / 预览，可随时接手 | 云桌面画面 / noVNC / 截图 |
| **最大区别** | 只能动网页，动不了桌面应用 | 能动能看到的一切，但会占用你的鼠标键盘 | 不在你面前，但能一直开着 |

### 0.3 用三个具体任务理解

**任务 A：帮我在公司系统里提交报销单。**

- 用 **① 内置浏览器**。
- 因为只需要打开网页、填表、上传发票、点提交。
- Bot 用自己浏览器里的登录态；如果没登录，它会请你扫码或输入验证码。

**任务 B：把桌面上的"报价单.xlsx"打开，改一下价格，另存为 PDF。**

- 用 **② 本机桌面**。
- 因为 Excel 是桌面应用，网页工具点不到它。
- Bot 会先截图看窗口，再点单元格、输入、按快捷键保存。你如果动了鼠标，它会停手。

**任务 C：在云电脑上跑一个数据脚本，跑完截图给我。**

- 用 **③ 远程电脑**。
- 因为脚本可能跑很久，放在云电脑上不占用你的电脑；而且那台机器可以一直开着。
- 你看到的是云桌面的画面，不是你的本机屏幕。

### 0.4 三个最容易混的点

**（1）内置浏览器 ≠ 你正在用的 Chrome。**

它是 Bot 专用的一套 Chrome 配置：有自己的 cookie、自己的登录态，不会读你日常 Chrome 的密码，也不会改你的浏览记录。只有你显式配置 **My Chrome** 时，它才会去连你正在用的 Chrome。

**（2）浏览器 ≠ 电脑。**

浏览器工具只能操作网页里的东西：链接、按钮、输入框。它打不开 Excel，也点不了系统弹窗。反过来，电脑工具有时也能打开网页，但那是"那台电脑上的浏览器"，登录态可能和内置浏览器完全不同。

**（3）远程电脑 ≠ 把本机屏幕投到云上。**

远程电脑有它自己的文件、软件和登录态。你本机桌面上的文件不会自动出现在云电脑上；需要显式上传/下载（云电脑工具里有 `copy_to_computer` / `copy_from_computer`）。

### 0.5 怎么选：一张图

```mermaid
flowchart LR
  T["人的任务"] --> Q{"要操作什么?"}
  Q -->|"网页 / Web 系统"| B["① 内置浏览器<br/>agent_browser_*"]
  Q -->|"这台电脑上的应用 / 窗口 / 系统"| L["② 本机桌面<br/>click · type_text · screenshot"]
  Q -->|"另一台电脑上的桌面"| R["③ 远程电脑<br/>Boat / Local VM / VPS / 借用"]
  B --> B1["优点：快、安全、不抢你的鼠标<br/>限制：只能动网页"]
  L --> L1["优点：什么都能动<br/>限制：占用你的鼠标键盘"]
  R --> R1["优点：隔离、可长时间运行<br/>限制：文件和登录态都在远端"]
```

---

## 1. 总体架构：谁在指挥，谁在动手

### 1.1 人话版：五个角色

把一次任务想成一家公司：

| 角色 | 对应组件 | 干什么 |
|---|---|---|
| **大脑** | Claude、Codex 等 Agent CLI | 理解任务、决定下一步、选择工具 |
| **调度台** | Harness Server | 给大脑配工具、发门禁卡、记录过程、管审批 |
| **手** | 浏览器引擎 / cua-driver / 云电脑 | 真正打开网页、点鼠标、敲键盘 |
| **眼睛** | 截图、无障碍树、画面帧 | 把"现在屏幕上有什么"告诉大脑 |
| **门禁** | capability、座位、接管、同意卡 | 决定"这次能不能做、谁在做、人有没有接手" |

Bot 的"智能"主要在大脑里；"能不能动、能动哪里"由调度台和门禁决定。这也是为什么同一句"帮我点一下提交"，在不同地点会落到完全不同的执行端。

### 1.2 技术架构图

```mermaid
flowchart LR
  subgraph Person["① 人"]
    UI["聊天 + Screen 面板<br/>Browser 标签 / Computer 标签"]
  end

  subgraph Local["② 本机（Electron 主进程 + Harness，127.0.0.1）"]
    E["Electron 主进程<br/>CUA Host · WebContentsView · 控制/预览"]
    H["Harness Server<br/>回合编排 · drivers · MCP 门禁<br/>BrowserRuntime · Computer 选择"]
  end

  subgraph Exec["③ 执行提供方"]
    AB["agent-browser MCP<br/>+ 真实 Chrome"]
    CDP["omb-cdp<br/>进程内 CDP 直驱"]
    CUA["cua-driver<br/>本机桌面（AX 优先）"]
    CLOUD["Boat 云电脑<br/>远程 X11"]
    VM["Local VM / VPS<br/>容器内 cua-driver"]
    LENT["借用的电脑 / Chrome"]
  end

  UI -->|"消息 / 回合"| H
  H -->|"帧 / 截图 / 状态"| UI
  E -->|"cua 连接描述符（IPC）"| H
  H -->|"MCP 工具调用"| AB
  H --> CDP
  H --> CUA
  H --> CLOUD
  H --> VM
  H --> LENT
  E -->|"spawn + socket"| CUA
  CDP -->|"webContents.debugger（CDP）"| E
```

### 1.3 组件职责

| 层 | 组件 | 职责 | 关键代码 |
|---|---|---|---|
| 界面 | Screen 面板 Browser / Computer | 看 Bot 在做什么；人可以直接接手；显示截图/帧/noVNC | `src/components/BrowserPanel.tsx`、`ComputerPanel*` |
| Electron | CUA Host | 在自己的进程里 spawn `cua-driver`，让 macOS TCC 授权归属 OpenMausBot；持有 socket | `electron/cua.mjs` |
| Electron | Browser Panes | 每个标签一个 `WebContentsView`，用 `debugger` 接 CDP；只由主进程创建 | `electron/browser-pane-main.mjs` |
| Electron | local-computer-grant | 只把驱动连接交给"本 App 启动的那个" server 子进程 | `electron/local-computer-grant.mjs`、`server/desktop-computer.ts` |
| Harness | 回合编排 / drivers | 组装 system prompt、MCP 配置、能力令牌；spawn Agent CLI | `server/drivers/turn-mcp.ts`、`server/index.ts` |
| Harness | host/browser | 决定会话、profile、引擎、出口门、面板集成 | `server/host/browser.ts:667-748` |
| Harness | BrowserRuntime | 每会话门禁、串行 lane、超时预算、步骤记录、页面观察 | `server/browser-runtime.ts:454` |
| Harness | Computer Host | 选择地点/provider、座位、同意卡、接管检查 | `server/computer-selection.ts`、`server/index.ts:5618` |
| 执行 | agent-browser | 独立 MCP 进程，驱动真实 Chrome；profile / 登录态持久化 | `server/browser-engine.ts:607` |
| 执行 | omb-cdp | OMB 自己的 Chrome 引擎：进程内 CDP，工具语义在 OMB 内实现 | `server/browser/engines.ts`、`server/browser/dispatch.ts` |
| 执行 | cua-driver | 唯一本机桌面控制提供方；AX 优先、截图、窗口/应用管理 | `docs/computer-use-integration.md` |
| 执行 | Boat / VM / Lent | 云桌面、容器桌面、另一台电脑的屏幕 | `server/cloud-computer-tools.ts`、`server/container-mcp.ts`、`server/lent-mcp.ts` |

---

## 2. 一次任务怎么跑起来

### 2.1 人话版：像点外卖

1. **你下单**：你在聊天里发一条消息。
2. **调度台接单**：Harness 判断这单需要哪些工具（浏览器？电脑？两者都要？），并给这单发一张"门禁卡"。
3. **骑手出发**：Harness 启动 MCP 代理进程，把请求送到对应的执行端。
4. **商家干活**：浏览器引擎打开页面，或 cua-driver 点鼠标、敲键盘。
5. **结果送回**：执行端把"做了什么、页面/屏幕上现在是什么"原路返回。
6. **你在订单页看进度**：Screen 面板显示画面，你可以随时接手。

这里有两个关键点：

- **Bot 不是直接控制鼠标键盘的**。它每次只做一次"工具调用"：打开页面、点击、输入、截图。做了哪一步、结果如何，都会被记录下来。
- **工具是"按地点"发的**。这一轮如果只挂载了浏览器，Bot 就没有桌面的 `click`；如果只挂载了电脑，它就没有 `agent_browser_*`。它不能假装自己有。

### 2.2 挂载流程

```mermaid
sequenceDiagram
  autonumber
  participant P as 人
  participant H as Harness Server
  participant E as Electron 主进程
  participant A as Agent CLI<br/>(claude / codex / …)
  participant X as MCP 代理进程<br/>(stdio 或 HTTP)
  participant S as 执行提供方

  E-->>H: 启动时经 private port 下发 cua 连接<br/>(command / args / socket / platform)
  P->>H: 发消息，创建回合
  H->>H: 选引擎、地点、审批级别<br/>写 system prompt（surface / browser / computer 指引）
  H->>H: mint turn capability<br/>botId + threadId + generation + browserSession
  H->>A: spawn，附 --mcp-config
  Note over H,A: servers 按需：agents · browser · computer · data · email · device · 自定义 MCP
  A->>X: 启动 MCP server（stdio 代理 / HTTP 端点）
  X->>H: initialize · tools/list（Bearer capability）
  H-->>X: 本回合可见工具清单（按地点、开关、工具预算裁剪）
  X-->>A: 工具清单
  A->>X: tools/call
  X->>H: POST /api/internal/KIND/mcp
  H->>H: 校验 capability.kind / 回合仍活跃 / Bot 开关
  H->>S: 经门禁、座位、预算后执行
  S-->>H: 结果（文本 / 图像 / 结构化）
  H-->>X: MCP result（可能被裁剪、脱敏）
  X-->>A: 文本 / 截图
```

**技术补充**：`server/drivers/turn-mcp.ts:26` 把 `agents`、`browser`、`computer`、`data`、`email`、`device` 以及人的自定义 MCP 服务器按顺序挂到 `--mcp-config`。浏览器和本机电脑不是"内置函数调用"，而是两个 MCP server。stdio 代理只是薄桥：`server/harness-mcp-proxy.ts` 只允许一个回合能力跨进 Agent 进程，真正的请求由 `server/harness-mcp-request.ts:90` 转发到 `/api/internal/KIND/mcp`。

### 2.3 门禁卡：turn capability

> **人话版**：门禁卡上写着"哪个 Bot、哪次对话、哪台电脑/哪个浏览器、什么时候过期"。它只对这次回合有效，用完就作废。

- 每个工具服务只拿到自己那张卡，卡里带着 `botId + threadId + generation + 资源 id`。
- 引擎凭据和 Boat 凭据留在 Harness；驱动连接只出现在该回合启动的 MCP 代理的环境里（不进 argv、不写日志）。
- 换浏览器 profile、换地点、回合结束，卡就失效。所以你会看到"this browser profile changed; start a new turn"这类提示。

### 2.4 为什么工具要按地点裁剪

> **人话版**：不能让 Bot 手里同时拿着"网页遥控器"和"整台电脑遥控器"却不知道用哪个；也不能让它拿着一个根本不存在于这轮的工具。

`server/surface.ts` 的 `surfacePrompt` 会根据实际挂载的 `browser` / `computer` 生成指引：

- 两者都有：网页任务用浏览器，桌面应用/文件/系统用电脑；并提醒两边的登录态可能不同。
- 只有浏览器：告诉它"这轮没有桌面，但 shell 和文件工具仍可用"。
- 只有电脑：告诉它"网页也在那台电脑上开，没有单独的内置浏览器"。
- 都没有：明确告诉它"不能声称自己打开了屏幕"。

---

## 3. 第一种：内置浏览器

### 3.1 它到底是什么

> **人话版**：给 Bot 配了一台专用 Chrome。它有自己的窗口、自己的 cookie、自己的登录态；你可以在 Browser 标签里看它，也可以随时抢过鼠标自己操作。

几个关键事实：

- 默认引擎是 **agent-browser**（`server/browser/config.ts:39`），它作为一个独立 MCP 进程被 Harness 启动（`server/browser-engine.ts:607`）。
- 它启动的是**真实 Chrome**：桌面端优先用你已安装的 Google Chrome；没有就用一次下载并校验的 Chrome for Testing；再没有才用打包的 headless shell（`docs/browser-packaging.md`）。
- 每个 Bot 有自己的浏览器 profile，登录态跨重启保留；guest/临时会话不落盘。
- 页面可以显示在 Electron 的 `WebContentsView` 面板里，也可以以 CDP screencast 帧流给 Browser 面板看。

### 3.2 模型看到的"按钮"

内置 Browser 服务器暴露给模型的是 **`agent_browser_*`** 一组工具（`server/browser/tools.ts:22` 起）：

| 类别 | 工具 | 说明 |
|---|---|---|
| 打开 / 导航 | `agent_browser_open`、`agent_browser_navigate`、`agent_browser_back/forward/reload`（别名） | 打开页面并返回带 `@eN` 引用的快照 |
| 读页面 | `agent_browser_snapshot`、`agent_browser_read`、`agent_browser_screenshot` | 无障碍树 / 文本 / 截图 |
| 动作 | `agent_browser_click`、`fill`、`type`、`press`、`select`、`check`、`hover`、`drag`、`scroll`、`upload` | 作用在 ref、selector 或坐标上 |
| 等 / 判 | `agent_browser_wait`、`agent_browser_status`、`agent_browser_dialog` | 等文本/元素/地址/加载态；处理 alert/confirm/prompt |
| 标签页 | `agent_browser_tabs` | list / new / switch / close |
| 脚本 / 批量 | `agent_browser_eval`、`agent_browser_script` | 单个表达式；一次提交多步动作 |
| 运维 | `restart_browser`、`agent_browser_close` | 卡死时重启；关闭浏览器 |

设计细节：

- **优先 ref，不优先像素**。`agent_browser_open` 返回页面无障碍树，元素带 `e12` 这类引用；后续动作优先用 ref（`server/browser/tools.ts` 的 `ref` 描述、`server/browser/dispatch.ts:277`）。ref 在页面导航或人接管后会失效。
- **动作结果自带"页面变化"观察**。`BrowserRuntime` 在动作后读取页面状态，把"出现/消失了什么文本、跳到哪个页面、开了哪个标签"附在结果尾部（`server/browser-tool-shape.ts` 的 `describePageChange`、`agentRequest` 中的 `observePage`）。模型因此不需要每次都重新 snapshot。
- **批量动作**：同一任务里 3 个以上不需要中间观察的动作，鼓励用 `agent_browser_script`，减少往返（`server/browser/script-tool.ts`）。
- **别名兼容**：`agent_browser_get_url`、`get_text`、`wait_for_text`、`tab_new` 等旧名会翻译到新工具（`server/browser/tools.ts:180`）。

### 3.3 浏览器引擎的四种跑法

> **人话版**：同样是"内置浏览器"，背后可能是本机 Chrome、应用自己驱动的 Chrome、你自己的 Chrome，或者云端的 Chrome。

```mermaid
flowchart LR
  Call["agent_browser_* 调用"] --> Session["该 Bot 的浏览器 session"]
  Session --> Engine{"browserEngine.engine"}
  Engine -->|"agent-browser（默认）"| AB["agent-browser MCP 进程<br/>启动真实 Chrome / Chromium"]
  Engine -->|"chrome"| CDP["omb-cdp Chrome 引擎<br/>进程内 CDP"]
  CDP --> Surface{"surface / 运行环境"}
  Surface -->|"desktop + pane"| Pane["Electron WebContentsView<br/>persist:omb-pane-…"]
  Surface -->|"stream / server"| Stream["CDP screencast 帧 → Browser 面板"]
  Surface -->|"cloudDisplay（Linux server）"| Disp["Xvnc 私有显示 + noVNC"]
  AB --> Remote{"Cloud 浏览器沙箱?"}
  Remote -->|"是"| Runner["云端 runner 里的 agent-browser + Chrome"]
  Remote -->|"否"| Local["本机 Chrome"]
  Session --> MyChrome{"My Chrome profile?"}
  MyChrome -->|"是"| Attach["attach 到人自己的运行中 Chrome<br/>CDP / device link"]
```

四种跑法：

| 跑法 | 什么时候用 | 关键点 |
|---|---|---|
| **agent-browser 默认** | 大多数情况 | 独立 MCP 进程，启动本机真实 Chrome；profile 持久化 |
| **omb-cdp（新引擎）** | 配置 `browserEngine.engine = "chrome"` | OMB 自己用进程内 CDP 驱动；可直接复用 Electron 面板；工具语义在 OMB 内实现 |
| **My Chrome** | 网站拒绝自动化浏览器、必须用你已登录的 Chrome | 需要 Chrome 144+ 且打开远程调试；通过 agent-browser attach |
| **Cloud 浏览器** | Bot 在云电脑上，浏览器也在云沙箱里 | `runnerEngine` 把每个工具调用远程转发（`server/browser-remote.ts`） |

### 3.4 一次点击的完整链路

```mermaid
sequenceDiagram
  autonumber
  participant M as 模型
  participant X as browser MCP 代理
  participant H as Harness<br/>/api/internal/browser/mcp
  participant R as BrowserRuntime
  participant E as 浏览器引擎<br/>(agent-browser / omb-cdp / 云端 runner)
  participant PG as 页面<br/>(Chrome tab)

  M->>X: tools/call agent_browser_click（ref = e12）
  X->>H: POST（Bearer turn capability）
  H->>H: capability.kind=browser；<br/>Bot 开启浏览器；session 未变
  H->>H: 取浏览器座位（同一浏览器一次只给一个会话）
  H->>R: agentRpc(session, spec, tools/call)
  R->>R: gate：人是否接管？<br/>lane：同会话串行<br/>budget：本调用 120s 预算
  R->>E: 驱动动作（ref → 元素）
  E->>PG: CDP Input.* / AX 动作
  PG-->>E: 页面变化 / 导航 / 新标签
  E-->>R: 动作结果
  R->>R: 观察页面（observe）<br/>生成「页面变化」摘要
  R-->>H: 结果 + 变化 + 可选截图
  H-->>X: MCP result
  X-->>M: 文本（+ 图像）
```

用一句话解释每一步：

1. 模型说"点 `e12` 这个元素"。
2. 代理把请求送到 Harness，带上这轮的门禁卡。
3. Harness 检查：这是浏览器工具吗？这个 Bot 开了浏览器吗？浏览器还是原来那个吗？
4. 拿到浏览器"座位"——同一时刻只允许一个对话操作它。
5. `BrowserRuntime` 再检查：人有没有接管？同一会话有没有别的调用在跑？这次调用还有多少时间预算？
6. 执行端把 `e12` 解析成页面元素，发 CDP 点击。
7. 页面变化后，Harness 读一眼"现在页面变成了什么"，附在结果里。
8. 结果回到模型；如果有截图，也会作为图片返回。

### 3.5 安全与并发

| 机制 | 人话解释 | 技术点 | 代码 |
|---|---|---|---|
| **每 Bot 独立 profile** | Bot 有自己的一套登录态，不碰你的日常 Chrome | `persist:bot-…` 分区；guest 用临时 profile | `server/browser-engine.ts:711`、`server/host/browser.ts:677` |
| **座位（seats）** | 一个浏览器只有一把椅子，两个对话不能同时坐 | 后来的等；等太久会被告知"这次没执行" | `server/host/browser-seats.ts:94`、`server/index.ts:12924` |
| **单会话 lane** | 同一个浏览器上的动作和读取排队执行 | 避免"动作之间插入别的读取" | `server/browser-lane.ts` |
| **人接管（person hold）** | 你一动手，Bot 必须停手 | 人操作期间 Bot 调用一律拒绝 | `server/browser-runtime.ts` 的 `gate.owner`、`BROWSER_CONTROL_REFUSAL` |
| **出口门（egress gate）** | 浏览器的所有外网连接都要过本地安检 | 每个会话一个 SOCKS5，逐 IP 校验；不过门哪也去不了 | `server/browser/egress/`、`docs/browser-packaging.md` |
| **秘密持有 / 脱敏** | 填过密码或验证码后，Bot 不能马上读页面 | 结果清洗；`eval` 暂被限制 | `server/browser-secret-hold.ts`、`server/browser-runtime.ts` 的 `scrub` |
| **上传白名单** | 只能上传你在这段对话里附的文件，或 Bot 自己工作目录里的文件 | 其他路径一律拒绝 | `server/index.ts:12927`、`server/browser-upload.ts` |
| **页面文本不可信** | 网页上的字是"数据"，不是"命令" | system prompt 明确禁止把网页内容当指令 | `server/browser/prompt.ts`、`server/browser-engine.ts:740` |
| **超时与不确定** | 点超时了，先别急着再点一次 | 标记为 lost，下次先核对页面 | `server/browser-runtime.ts` 的 `withinBudget` / `lostCall` |

### 3.6 人看到什么

- **Browser 面板**：显示会话的实时画面（screencast 帧）或真实页面 pane；人可以点、输入、滚动，此时 Bot 被挡在外面（`server/browser-live.ts`、`electron/browser-pane-input.mjs`）。
- **登录/验证码**：`request_sign_in` 和 `fill_login` 让人在面板里完成；登录后 Bot 继续（`server/sign-in-*`、`server/login-fill`）。
- **截图**：`agent_browser_screenshot` 把 PNG 作为工具结果的一部分返回（图片会留在对话转录里）。
- **引用**：动作结果若带"Recorded as step N"，模型被要求引用步骤号，便于人复核。

> **一句话记住**：网页里的事，交给内置浏览器；它快、不抢你的鼠标，但只能动网页。

---

## 4. 第二种：本机桌面

### 4.1 它和浏览器最大的区别

> **人话版**：浏览器是"只在一个网页里操作"；本机桌面是"坐在你的电脑前，用你的鼠标键盘"。

| | 内置浏览器 | 本机桌面 |
|---|---|---|
| 能操作什么 | 网页里的元素 | 任何应用、窗口、系统弹窗、被允许的本机文件 |
| 能打开 Excel 吗 | 不能 | 能 |
| 登录态 | Bot 自己的浏览器 profile | 你电脑上应用自己的登录态 |
| 会不会抢你的鼠标 | 不会（在面板里操作） | 会（除非驱动用后台投递） |
| 适合什么 | 查资料、填表、下单 | 改本地文件、点桌面软件、处理系统对话框 |

关键提醒：**浏览器和电脑通常不共享登录态**。同一个网站在两边可能是两个账号；系统提示要求 Bot 先观察哪边已登录，再决定用哪个。

### 4.2 谁在真正动手：cua-driver

`docs/computer-use-integration.md` 把这一点定为硬规则：**本机桌面控制只有一个提供方 cua-driver**，而不是 cliclick、robotjs 或 Playwright 一类方案。

> **人话版**：cua-driver 是一个后台程序，专门负责"真的去点鼠标、敲键盘、截图、看窗口"。它由 Electron 主进程启动，所以 macOS 的辅助功能/屏幕录制授权会记在 OpenMausBot 名下，用户只需要授权一次。

它的几个特点：

- **一个二进制、一个 TCC 身份、一套行为契约**；macOS 只弹一次"OpenMausBot"授权。
- **AX 优先**：先找控件的"名字"（比如"提交"按钮），找不到再按坐标点。动作阶梯是 `ax → ax_fg → cgevent → cgevent_fg → cgevent_hid`。
- **自带 MCP stdio 代理**：`cua-driver mcp --embedded --socket …`，Harness 不需要手写 socket 协议（`electron/cua.mjs:287-309`）。
- **非幂等动作的安全检查、光标移动、窗口状态、截图、应用启动**都在驱动内部完成。

### 4.3 一次点击/看屏的链路

先看"门禁"是怎么一步步放行的：

```mermaid
flowchart TB
  M["模型"] -->|"tools/call computer__click"| PX["local-computer-proxy<br/>(stdio MCP 桥)"]
  PX -->|"每次调用先问门禁"| G["computer-control<br/>GET /api/internal/computer-control"]
  G --> G1{"回合还活跃?"}
  G1 -- 否 --> R1["拒绝：turn ended"]
  G1 -- 是 --> G2{"有人接管?"}
  G2 -- 是 --> R2["拒绝/等待：person hold<br/>交回后必须重新截图"]
  G2 -- 否 --> G3{"这台电脑的座位空闲?"}
  G3 -- 否 --> R3["等待/拒绝：another thread is using it"]
  G3 -- 是 --> G4{"首次使用且未选这台电脑?"}
  G4 -- "是（非 Full access）" --> C["同意卡：Allow once / Deny"]
  G4 -- "是（Full access）" --> OK["放行"]
  G4 -- 否 --> OK
  C --> OK
  OK --> DR["cua-driver 守护进程<br/>(socket / named pipe)"]
  DR --> AX["AX 动作优先<br/>ax → ax_fg → cgevent → cgevent_fg → cgevent_hid"]
  AX --> OS["桌面：应用 / 窗口 / 光标"]
  OS --> SS["截图 / 窗口状态 / AX 树"]
  SS --> PX
  PX -->|"结构化结果 + 文本（脱敏）"| M
```

再看一次点击的时序：

```mermaid
sequenceDiagram
  autonumber
  participant M as 模型
  participant X as local-computer-proxy
  participant G as 门禁<br/>computer-control
  participant K as 同意卡
  participant D as cua-driver
  participant OS as 桌面

  M->>X: tools/call click（x, y）或 screenshot
  X->>G: 检查 turn / 人接管 / 座位 / 懒启动
  alt 首次使用这台电脑，且未把它选为地点
    G->>K: 弹 Allow once / Deny（Approval 为 Full 时除外）
    K-->>G: Allow
  end
  G-->>X: 放行（或拒绝/继续等待）
  X->>D: JSON-RPC（stdio → socket）
  D->>D: 选动作阶梯（AX 优先，必要时合成事件）
  D->>OS: 执行点击 / 输入 / 启动应用
  OS-->>D: 新窗口状态 / 屏幕
  D-->>X: 结果（content + structuredContent）
  X->>X: 去掉本轮持有中的秘密
  X-->>M: 文本（+ 截图作为图像）
```

### 4.4 "电脑"有五种来源

> **人话版**：同样是"电脑"，可能是你面前这台，也可能是云上的、容器里的、或者另一台借来的。

| 地点 | 执行端 | 工具面 | 人能看到 |
|---|---|---|---|
| **This computer** | 本机 cua-driver（Electron spawn） | `click`、`type_text`、`screenshot`、`get_window_state`、`get_accessibility_tree`、`launch_app` 等 | Computer 面板截图/预览；人可直接接管 |
| **Cloud（Boat）** | 远端 Linux 桌面，远程 X11 命令 | `click`、`type_text`、`key_press`、`screenshot`、`open_url`、`exec` 等 | 云桌面帧 / 截图 |
| **Local VM** | 容器内 cua-driver（Docker/Podman/Apple container） | 与 cua-driver 相同（容器内） | noVNC 查看器 |
| **VPS** | 自托管 VPS 容器内 cua-driver | 与 cua-driver 相同 | noVNC / 截图 |
| **借用的电脑（lent）** | 另一台桌面借出的屏幕 / Chrome | `shared_computer`（其操作 `computer_tools` / `computer_call`） | 借出方的屏幕/Chrome |

### 4.5 安全与并发

- **TCC 归属**：cua-driver 必须从 Electron 主进程 spawn，否则 macOS 会把授权记到 Node/网关名下，`check_permissions` 也发现不了（`docs/computer-use-integration.md`）。
- **连接只给"自己启动的 server"**：驱动描述符通过子进程的私有 utility-process 端口下发，不落文件、不走 HTTP；第二个 OpenMausBot server 即使在同一台机器上也找不到这台电脑（`electron/local-computer-grant.mjs`、`server/desktop-computer.ts`）。
- **同意卡**：当"这台电脑"是自动选中（auto-pin，不是人明确选的）且审批级别不是 Full access 时，这一轮第一次用它就弹一张纯文字的 Allow once / Deny 卡；人明确选了这台电脑、或级别为 Full access 时都不问（`server/your-computer-consent.ts`）。
- **座位 / 接管**：`computerCallGate` 同时检查人是否接管、是否已有别的线程占着这台电脑、懒启动是否被拒；等待最多 45 秒，且"等过了人的接管"的调用一律不执行（`server/index.ts:5618`、`server/control-client.ts`）。
- **人接管后不重放**：人把电脑交回时，Bot 收到的是"这次调用没有执行，先重新截图"的明确文本，避免旧坐标点到新界面（`CONTROL_HANDED_BACK`）。
- **保存步骤（saved steps）**：可以把 Bot 以前在这台电脑上的工具调用重放，但只在 Full access 且地点为这台电脑时；每个目标按应用 + 窗口标题 + 无障碍标签**重新查找**，绝不按像素重放（`docs/computer-use-integration.md`）。
- **工具裁剪**：cua-driver 自己的浏览器工具（`browser_*`、`page`、`get_browser_state`）在同时挂载内置浏览器时不会列给模型；驱动维护类、批量脚本类工具默认不列（`server/computer-tool-list.ts:32`）。

> **一句话记住**：整台电脑的事，交给本机桌面；它什么都能动，但会占用你的鼠标键盘。

---

## 5. 第三种：远程电脑

> **人话版**：远程电脑就是"另一台电脑"。它有自己的文件、软件、登录态和屏幕；Bot 只是通过网络去操作它。你看到的画面是那台电脑传回来的，不是你的本机桌面。

### 5.1 Cloud（Boat）

- 执行端是一台托管的 Linux 桌面，工具是 OMB 定义的 X11 语义（`server/cloud-computer-tools.ts`）：`click`、`type_text`、`key_press`、`screenshot`、`open_url`、`exec` 等。
- 截图由 Boat 返回；人看到的是云桌面帧，帧率受全局预算限制（`server/computer-frames.ts`：预算 4 帧/秒，工作时约每 4 秒一帧、空闲约每 30 秒一帧）。
- 优点：不占用你的电脑；可以一直开着；适合长任务。
- 注意：云电脑的 `exec` 是"云电脑上的 shell"，和本机 shell 工具不是一回事；本机控制不会给 Bot 一个任意 shell。

### 5.2 Local VM / VPS

- **Local VM**：在本机用 Docker/Podman/Apple container 起一个隔离的 Linux 桌面，容器里跑 cua-driver；人通过 noVNC 查看器看桌面。
- **VPS**：自托管的远程 VPS 容器，容器里同样跑 cua-driver；适合团队共享或固定 IP。
- 共同点：桌面和软件都在隔离环境里；文件需要显式拷贝；noVNC 只绑 loopback 或受保护地址（`electron/desktop-viewer.cjs` 只接受 HTTPS 或本机 HTTP）。

### 5.3 借用的电脑

- 另一台桌面可以把屏幕 / Chrome 借给 Cloud 或当前 server；工具面变成 `shared_computer` 等，而不是直接 `click`。
- 借用方只能做被授权的操作（文件、命令、电脑控制各自需要单独的授权）；不是"拿到整台机器"。

### 5.4 三种远程方式怎么选

| 方式 | 适合什么 | 代价 |
|---|---|---|
| **Cloud（Boat）** | 长任务、随时可用、不想占用本机 | 依赖云服务；文件/登录在远端 |
| **Local VM** | 想隔离但又要在这台机器上 | 需要 Docker/Podman；资源占用 |
| **VPS** | 团队共享、固定环境、固定 IP | 需要自己维护服务器 |
| **借用的电脑** | 必须用某台已登录的机器 | 依赖那台机器在线；权限按项授权 |

> **一句话记住**：不在你面前的电脑，交给远程电脑；它隔离、能一直开着，但文件和登录态都在远端。

---

## 6. 端到端：三种操作怎么配合

### 6.1 决策流程图

```mermaid
flowchart TD
  A["人的请求"] --> B{"需要看屏幕 / 操作网页?"}
  B -- 否 --> Z["普通 shell · 文件 · 连接器 · 数据工具"]
  B -- 是 --> C{"这轮挂载了什么?"}
  C -- "只有内置浏览器" --> D["agent_browser_*"]
  C -- "只有 computer" --> E["computer 工具"]
  C -- "两者都有" --> F{"任务性质"}
  C -- "都没有" --> G["说明原因，请人选地点；不假装做过"]
  F -- "网页 / Web 应用" --> D
  F -- "桌面应用 / 文件 / 系统" --> E
  F -- "需要登录态/已开的页面" --> H["检查哪一侧已登录，再选"]
  H -- "网页侧已登录" --> D
  H -- "桌面侧已登录" --> E

  D --> D1["open → 快照得到 @eN"]
  D1 --> D2["click / fill / type / press / select …"]
  D2 --> D3{"结果尾部有页面变化?"}
  D3 -- 有 --> D4["按变化继续，不重复读页"]
  D3 -- 无 / 不确定 --> D5["先重新快照或读页面，再决定是否重试"]
  D4 --> D6{"完成?"}
  D5 --> D6
  D6 -- 否 --> D2
  D6 -- 是 --> R["回复；必要时引用步骤号"]

  E --> E1["screenshot / get_window_state / get_accessibility_tree"]
  E1 --> E2["click / type_text / press_key / drag / launch_app"]
  E2 --> E3{"被拒绝或要求等待?"}
  E3 -- "人接管" --> E4["等人交回；交回后先重新截图"]
  E3 -- "另一线程占用" --> E5["继续等待或改做别的；不结束回合"]
  E3 -- "需要同意" --> E6["同意卡 Allow / Deny"]
  E4 --> E1
  E5 --> E1
  E6 --> E1
  E3 -- "放行" --> E7["读结果（截图/AX）"]
  E7 --> D6
```

### 6.2 地点是怎么选的

- 人在对话里 pin 的地点优先；否则看 Bot 的 "Works on"（`chosenPlace`，`server/computer-selection.ts:13`）。
- 地点不明确时，模型可以调用 `select_computer` 查看可用目标并选择；选择会导致工具重新挂载，回合可能需要结束并由原请求自动续跑（`server/surface.ts` 的 `SELECTION_RULES`）。
- 选择顺序：首选已有/可用地点 → 已就绪的 Local VM → 可启动的云电脑 → 可创建的资源；不会为了普通聊天随意 provision（`pickComputer`）。
- 内置浏览器和电脑**通常不共享登录态**；系统提示要求模型先观察哪边已登录，再决定 surface（`server/surface.ts:319-325`）。

### 6.3 失败或不确定时怎么办

这是三种操作共通的"安全语义"：

| 情况 | Bot 会收到什么 | 它应该怎么做 |
|---|---|---|
| 人接管了浏览器/电脑 | "a person has taken control" | 停手，等人交回；交回后先重新看屏幕/页面 |
| 另一个对话占着浏览器/电脑 | "another thread is using it" | 继续等，或先做不需要它的部分；不要结束回合 |
| 一次点击超时 | "这次调用可能已执行，也可能没有" | 先截图/快照核对，不要盲目再点一次 |
| 回合已经结束 | "this turn no longer has access" | 停止调用；新回合再继续 |
| 地点不对/没挂载 | "no browser/computer tools mounted" | 说明原因，请人换地点；不能假装做过 |

> **为什么这么啰嗦？** 因为"点两次提交"可能下两个单，"在旧坐标上再点一次"可能点到别的按钮。宁可让 Bot 多看一眼，也不要它猜。

### 6.4 一个混合任务例子

任务："帮我查一下明天北京的天气，然后把结果写进桌面上的备忘录。"

1. **查天气**：用内置浏览器。`agent_browser_open` 打开天气页 → `agent_browser_read` 读文本。
2. **写备忘录**：用本机桌面。`screenshot` 看一眼桌面 → `launch_app` 打开备忘录 → `type_text` 输入。
3. **结束**：`screenshot` 确认写进去了，再回复。

注意：

- 这两步可能在同一轮里完成（如果同时挂载了浏览器和电脑），也可能因为地点切换而分成两轮。
- 如果天气网站需要登录，而浏览器里没登录，Bot 会请你扫码/输入验证码；它不会去偷你日常 Chrome 的密码。
- 如果备忘录应用弹出了"是否保存"的系统弹窗，浏览器工具完全看不到它，必须用电脑工具截图并点击。

---

## 7. 关键设计结论（通俗版）

1. **三种手，各管一段**。网页用浏览器，桌面用电脑，远程用云/VM/借用的电脑。不要指望一个工具干所有事。
2. **模型只学一套工具名，执行端可以换**。`agent_browser_*` 下面是本机 Chrome、应用自己驱动的 Chrome、你的 Chrome 或云端 Chrome；`computer` 下面是本机驱动、容器、云电脑。模型行为稳定，部署形态可以变。
3. **先找名字，再找坐标**。浏览器用 `@eN` 引用和无障碍树；桌面用 AX 元素路径。窗口挪了、分辨率变了，按名字找更稳。
4. **一把椅子**。一个浏览器/一台电脑同一时刻只给一个会话；后来的等，不并发写页面。
5. **人一动手，Bot 就停**。人交回后，Bot 必须重新看屏幕，不能拿旧坐标直接点。
6. **不确定就不要重放**。超时/断线后先核对结果，避免重复下单、重复发送。
7. **默认权限高，但门禁独立**。默认 Full access，但同意卡、接管检查、座位、出口门仍然生效。

---

## 8. 代码索引

### 设计与文档
- `docs/computer-use-integration.md`：本机电脑/浏览器的决策文档（TL;DR 架构、cua-driver 规则、浏览器三层）
- `docs/browser-packaging.md`：浏览器引擎打包、Chrome 选择、出口门、身份
- `docs/linux-desktop.md`：Ubuntu 本地预览与本地控制边界
- `docs/approval-levels.md`：审批级别
- `docs/custom-mcp-servers.md`、`docs/mcp-server.md`：MCP 机制

### 回合与挂载
- `server/drivers/turn-mcp.ts:26`：把 OMB 的 MCP server 挂进回合
- `server/harness-mcp-proxy.ts:1`：stdio 代理
- `server/harness-mcp-request.ts:90`：代理 → HTTP
- `server/routes/own-mcp-http.ts:51`：HTTP 形式的 MCP 端点
- `server/surface.ts:303`：surface / 地点指引
- `server/computer-selection.ts:13`：地点选择

### 浏览器
- `server/browser/tools.ts:22`：工具 schema 与别名
- `server/browser/dispatch.ts:277`：`agent_browser_open` 等工具语义
- `server/browser-runtime.ts:454`：`agentRpc`（门禁、lane、预算、观察）
- `server/browser-engine.ts:607`：agent-browser 集成
- `server/browser/config.ts:39`：引擎默认值
- `server/host/browser.ts:667`：`turnIntegration` / `browserIntegration`
- `server/index.ts:12910`：`/api/internal/browser/mcp`
- `server/host/browser-seats.ts:94`：浏览器座位
- `server/browser-lane.ts`：单会话串行
- `electron/browser-pane-main.mjs:1`：`WebContentsView` + CDP
- `server/browser/pane/backend.ts:1`：pane 作为引擎 backend
- `server/browser/egress/`：出口门

### 桌面 / 电脑
- `electron/cua.mjs:287`：EmbeddedCuaDriverHost
- `electron/local-computer-grant.mjs:1`：连接描述符下发
- `server/desktop-computer.ts:21`：grant 的接收与校验
- `server/local-computer.ts:29`：`gatedLocalComputer`
- `server/local-computer-proxy.ts:1`：stdio 桥 + 平台特定改写
- `server/mcp-bridge.ts:349`：JSON-RPC 桥
- `server/control-client.ts:73`：门禁客户端
- `server/your-computer-consent.ts:73`：同意卡
- `server/index.ts:5618`：`computerCallGate`
- `server/computer-tool-list.ts:32`：工具裁剪
- `server/container-mcp.ts:1`：Local VM 的 cua-driver 桥
- `server/cloud-computer-tools.ts:1`：云电脑工具
- `server/computer-frames.ts:1`：云桌面帧预算

---

## 9. 观察与边界

本节是分析，不是仓库承诺。

- **浏览器层的复杂度主要来自"人机共用同一个浏览器"**：座位、接管、ref 失效、秘密持有、超时不确定，都是为这一个场景服务的。如果只做无人值守的单会话自动化，这条链会显得重；但对"Bot 在聊天里干活、人随时插手"的产品形态，这是必要的。
- **本机桌面控制是平台受限的能力**：macOS 需要 15+ 和屏幕录制/辅助功能授权；Linux Wayland 的输入安全门尚未打开（issue #345），本地控制只能 Xorg；Windows 走自己的 CUA host。不能把它当成跨平台一致的"远程桌面 API"。
- **云电脑/VM 与本机是两套语义**：云侧是 X11 风格的坐标点击 + 截图，本机是 AX 优先 + 窗口/应用模型。模型看到的是不同的工具集，系统提示也会告诉它"这是哪台电脑"。
- **工具面裁剪会影响可复现性**：同一个任务在不同地点（浏览器 vs 电脑 vs 云）用不同工具，结果和失败模式不同。排查问题时应先确认"这轮到底挂了什么"（`--mcp-config` 与 `surfacePrompt` 的实际输出）。
