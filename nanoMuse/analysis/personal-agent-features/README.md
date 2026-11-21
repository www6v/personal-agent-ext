# nanoMuse「个人 Agent 独有特性」分析

> 分析对象：`nanoMuse-main/`（v1.0.9 Tiller，GPL-3.0-or-later）
> 分析目标：找出 nanoMuse 区别于「通用 Agent 框架（LangChain / AutoGPT / OpenHands / dsh 原生）」的**个人 Agent 独有特性**，
> 说明**每一条是怎么实现的（代码级）**，以及**特性之间的关系**，配 mermaid 架构图与流程图。

## 阅读顺序

| 文件 | 内容 | 关键图 |
|---|---|---|
| [01_特性总览与关系.md](01_特性总览与关系.md) | **（含目录）** 12 条独有特性清单、五大支柱、总体架构图、特性关系图 | `graph` 架构总图、`mindmap`、关系依赖图 |
| [02_Sentinel_护栏与授权.md](02_Sentinel_护栏与授权.md) | 先问再做、能力化授权、污点追踪、Vault、bwrap 沙箱、审计、hand_over | 决策 `flowchart`、审批 `sequenceDiagram`、污点 `stateDiagram` |
| [03_记忆与主动性.md](03_记忆与主动性.md) | **（详版，含目录，21 张图）** 长期记忆的表结构/分词/IDF/嵌入 RRF 融合/写入去重/撤销日志/整理守卫全清单；**目标的四层跨会话持久化、render 载体、两种续跑路径、提案制全生命周期（含三方案对比与三个「人说了算」的结构性保证）**；调度器逐步骤、唤醒、reminders、四类 triggers、邮件轮询的崩溃安全顺序、webhook 防突发、Outbox 三段状态、QUIET_MARKER；Feed 三端实现对比、Ideas、Library、nudges；一条例行任务的端到端时序；可搬走的参数表 | 记忆检索/融合、整理守卫、目标四层持久化与状态机、两种续跑与提案生命周期 `sequenceDiagram`、调度器 `flowchart`、唤醒链、邮件轮询与投递 `sequenceDiagram`、注入三重防御、Feed 到期判定、三端对比、端到端时序 |
| [04_Hands_屏幕操作.md](04_Hands_屏幕操作.md) | 四级阶梯、手机/电脑 operator 内循环、坐标空间、胶囊 Stop、轨迹回放 | 阶梯 `flowchart`、operator `sequenceDiagram`、坐标 `graph` |
| [05_跨设备Hub与数据主权.md](05_跨设备Hub与数据主权.md) | Hub 帧协议、action vs task、审批回传/跨端推送、@设备、会话同步、账号数据归属 | 拓扑 `graph`、任务 `sequenceDiagram`、同步 `flowchart` |
| [06_身份拟人化与渠道.md](06_身份拟人化与渠道.md) | 首次对话命名、人格文档、头像工作室、情绪状态机、聊天软件渠道 | 命名 `stateDiagram`、头像 `flowchart`、情绪 `stateDiagram` |
| [07_特性关系矩阵与借鉴清单.md](07_特性关系矩阵与借鉴清单.md) | 特性×特性关系矩阵、共享底座、耦合点、trade-off、自建 personal agent 的落地清单 | 关系矩阵、分层依赖 `graph` |

## 一句话结论

nanoMuse 的「个人 Agent」不是靠更强的模型，而是靠**四层工程约束**把一个通用 agent loop 变成可以托付私事的助手：

1. **可托付（Sentinel）**：每个工具调用都过一道独立的策略闸门，授权是「工具+目标」的能力（capability），读过隐私后的外发一律要问。
2. **有记性（Memory/Goals）**：记忆是可读可改的结构化事实 + 可撤销的整理；目标是跨会话的计划，且**计划改动必须走提案**由人确认。
3. **会自己动（Scheduler/Feed/Triggers）**：后台 tick 驱动目标推进、检查、提醒、触发器、每日 Feed，产物默认「静默进 Feed，不打断聊天」。
4. **在你身边（Hands/Hub/Identity）**：屏幕是最后一档执行手段且随时可刹车；一个账号下的多台设备互为手脚、审批跨端回传；有名字、有脸、有情绪、住在你常用的聊天软件里。

## 代码入口速查

| 特性 | 主要文件 |
|---|---|
| 组合根 | `nanomuse/app.py`（`NanoMuseApp`：settings → llm/tools/vault/sentinel/memory/goals/agent） |
| Agent loop | `nanomuse/agent/core.py`（`MuseAgent.run`、`Incoming.run` 溯源、上下文裁剪、卡死检测） |
| 提示词 | `nanomuse/prompts.py`（SYSTEM_PROMPT、语言规则、ADVANCE/CHECK_IN/REMINDER/ROUTINE/TRIGGER、QUIET_MARKER、SURFACING） |
| Sentinel | `nanomuse/sentinel/{gate,policy,grants,audit}.py` |
| Vault / 私密文件 | `nanomuse/vault/vault.py`、`nanomuse/private.py` |
| 沙箱 | `nanomuse/sandbox.py`、`docs/sentinel.md#the-sandbox` |
| 记忆 | `nanomuse/memory/{store,consolidate,embeddings}.py` |
| 目标 | `nanomuse/goals/store.py`、`nanomuse/tools/goal_tools.py` |
| 提醒 / 触发器 | `nanomuse/reminders/store.py`、`nanomuse/triggers/{store,mail}.py` |
| 后台服务 / 调度 | `nanomuse/server/{service,outbox,api,webui,events}.py` |
| Feed / Ideas | `nanomuse/server/service.py`（`_run_feed_routine`、`write_feed_posts`、`refresh_ideas`） |
| 手机 Hands | `nanomuse/phone/{link,screen,operator,trace}.py`、`nanomuse/tools/phone.py` |
| 电脑 Hands | `nanomuse/computer/{hands,screen,operator,coords,link,mac_window}.py`、`nanomuse/tools/computer.py`、`nanomuse/tools/surface.py` |
| Hub / 跨设备 | `nanomuse/hub/{client,service,actions,profile}.py`、`nanomuse/tools/devices.py`、`cloud/nanomuse_cloud/hub.py` |
| 会话同步 / 归属 | `nanomuse/sync/{engine,client,mention}.py` |
| 身份 / 头像 | `nanomuse/server/firstrun.py`、`nanomuse/fences.py`、`nanomuse/avatar/studio.py`、`web/src/mood.ts` |
| 技能库 | `nanomuse/skills/library.py` + `nanomuse/skills/builtin/*` |
| 聊天软件渠道 | `nanomuse/channels/{manager,feishu,dingtalk,wecom,telegram,store}.py` |
| 桌面端同构实现 | `harness/dsh-nanomuse/src/{rooms,fences,firstrun,avatar-flow,hub,actions,nudges,record}.ts` |
| 手机端同构实现 | `android/src/android/.../io/github/nanomuse/{guard,hands,feed,goals,ideas,hub,sync,account,avatar,onboarding}/` |
