# 04 · F6/F7 Hands（屏幕操作）与 F8 四级阶梯

> 代码：`nanomuse/phone/{link,screen,operator,trace}.py`、`nanomuse/tools/phone.py`、
> `nanomuse/computer/{hands,screen,operator,coords,link,mac_window}.py`、`nanomuse/tools/{computer,surface,browser,browser_backends}.py`、
> `nanomuse/skills/library.py`
> 文档：`docs/gui.md`、`docs/desktop-muse.md`、`docs/every-device.md`、`docs/services.md`
> 端上实现：Android `io/github/nanomuse/hands/*`（无障碍服务 + 胶囊 + 覆盖层）、iOS `NanoMuse*`、桌面 nut-js operator + Swift helper

## 1. 为什么 personal agent 必须有 Hands

西方服务大多有 API，中国日常（12306、微信、支付宝、美团、淘宝、滴滴）**没有个人可调的 API**。要「替你做事」而不是「告诉你怎么做」，就必须能像人一样看屏幕、点屏幕。nanoMuse 因此有第二双手：手机的手（无障碍服务 / MobileGym 模拟器）与电脑的手（nut-js / pyautogui / xdotool / macOS Swift helper）。

但同时它给出两个反向约束，这正是「个人」二字的体现：

1. **屏幕是最后一档**（每一步都是一次带图片的模型调用，慢且贵，且是在动用户真实的手机/桌面）。
2. **手随时可被主人刹住**（胶囊上的 Stop、hand_over 交还屏幕、每一步都在聊天里可见）。

## 2. F8 四级阶梯

```mermaid
flowchart TD
    REQ["用户请求"] --> Q1{"有精确的技能 / CLI / MCP 吗?"}
    Q1 -->|有| R1["第 1 档：skill · CLI · MCP<br/>feishu→lark-cli · amap→MCP · 12306-mcp · tmeet<br/>邮件/日历/文件/联系人"]
    Q1 -->|没有| Q2{"登录后的一页网页就能回答?"}
    Q2 -->|能| R2["第 2 档：browser action=fetch / web_fetch"]
    Q2 -->|不能| Q3{"是个需要点几下的网站?"}
    Q3 -->|是| R3["第 3 档：内置浏览器逐页操作<br/>（Playwright 或手机 WebView）"]
    Q3 -->|不是| R4["第 4 档：屏幕<br/>phone_task / computer_task"]
    R1 -.失败.-> Q2
    R2 -.失败.-> Q3
    R3 -.失败.-> Q4{"用户没主动要求动屏幕?"}
    Q4 -->|是| ASK["先用一句话说明要在哪个 app 做什么<br/>再 ask_user 征得同意"]
    Q4 -->|否| R4
    ASK --> R4
    R4 --> ACT["Activity 视图统计本次会话有多少步落在屏幕上<br/>（阶梯是否被遵守是可观测的）"]
```

阶梯是**可声明的**：技能 front matter 里的 `channel: api | cli | web | browser | gui | mixed`（`app-only`/`phone` 是 `gui` 的别名）。标了 `gui` 的技能在技能索引里显示为 *[on the phone's screen]*，于是模型「看见一个第 4 档的活」。内置的 `train-tickets`、`phone-messages` 就是范例。

`docs/services.md` 还给出阶梯第 1 档的诚实清单与规则：**没在手机 rootfs 里真跑过并留下 trace 的服务，不许进 showcase**；并列出「不推荐」的一档（微信/小红书自动化 MCP、商户支付 MCP、需要把密码写进配置的方案）——因为那些会封号或违背「密码不该由 agent 持有」。

## 3. F6 手机 Hands

### 3.1 三个工具与它们的风险

| 工具 | 风险 | 说明 |
|---|---|---|
| `phone_screen` | `safe` + `reads_private_data` | 截图 + 一行说明：`铁路12306 (railway12306) · /station-select · 360×800 · keyboard hidden`；**读屏即污染会话** |
| `phone_act` | `moderate`，命中条件升 `sensitive`+warning | 单步动作：tap/long_press/double_tap(x,y,label)、swipe、type、enter/back/home/recents、open_app、wait；返回动作后的屏幕 |
| `phone_task` | 随其步骤 | 把一个目标交给 operator 内循环；每步仍是一个 `phone_act`，仍过 Sentinel |

`phone_act` 升级为 sensitive 的条件（`[gui] sensitive_words` 可配，默认中英双语）：

- `label` 含 确认支付 / 立即付款 / 转账 / 提交订单 / 立即购买 / 发送 / 删除 / 注销 / pay now / place order / send / delete …（**app 名豁免**：点支付宝图标不算支付步骤）；
- `type` 带 `submit`（一边输入一边提交）——operator 从不这么做，它先输入、下一步再点发送，好让那一步带着字段里的文字被检查；
- 指向性动作**必须带 `label`**（手指下面那几个字）；没有 label 也能跑，但带 warning「没有文字说明手指下面是什么」；
- 若最近一次屏幕报告了点下面的元素（Android 无障碍树），Sentinel 会**同时读该元素的文本，两者取严**。

### 3.2 operator 内循环（MemGUI `mobile_use` 方言）

```mermaid
sequenceDiagram
    autonumber
    participant Main as 主 Agent
    participant OP as PhoneOperator（独立模型，temperature=0）
    participant Dev as 设备（无障碍服务 / MobileGym）
    participant S as Sentinel
    Main->>OP: phone_task(goal, app?, max_steps?)
    OP->>Dev: task begin → 胶囊出现（脸 + 目标 + Stop）
    loop 直到终局
        OP->>Dev: screen（720px 宽下采样后上传）
        Dev-->>OP: 截图 + app/route/keyboard + 最多 120 个元素节点
        OP->>OP: 组装观察：目标 + 历史步骤一句话 + 前 60 个元素行<br/>（字段优先，`- "密码" · EditText [editable,password] @ 500,375`）
        OP->>OP: 模型输出固定形状：Thought: / Action:（用户语言）/ 一个 mobile_use 调用<br/>click long_press swipe type open system_button wait answer ask_user terminate<br/>坐标在 999×999 网格 → 缩放回像素
        Note over OP: 形状不对 → 带提醒重发，最多 3 次
        OP->>S: phone_act(action, x, y, label=Action 那句)
        S-->>OP: 允许 / 审批结果 / 拒绝
        OP->>Dev: act（覆盖层画指痕，但**覆盖层被排除在截图之外**）
        Dev-->>OP: 等 UI 稳定（MobileGym 650ms；Android 无障碍静默 450ms，最多 3s）后的新屏幕
        Note over OP: 同一动作连续 3 次 → 在历史里加提示让它换路子<br/>连续 6 步屏幕毫无变化 → failed（MAX_IDLE_STEPS）
    end
    OP->>Dev: task end（胶囊收起，App 回到前台）
    OP-->>Main: Outcome(status, message, steps)
```

**终局状态**：`done`（模型 `answer`，读到的文字带回）· `ask`（模型 `ask_user` 或 Sentinel 要决定 → 主 Agent 问用户，把答案放进 `context` 再调）· `blocked`（连续两次被拒）· `stopped`（用户按了 Stop）· `abort`/`failed`（`terminate(failure)`、超过 `max_steps`、设备不响应、6 步无进展）。

**operator 自己的规矩**（写在其提示词里，是 Sentinel 之外的第二道）：绝不输入密码/PIN/卡号/验证码（先 `ask_user`）；绝不确定一笔未被明确要求的支付或转账；只做查询要求的范围，「查一下」就只读并 `answer`，不多点。

### 3.3 胶囊与 Stop：主人随时能刹车

```mermaid
stateDiagram-v2
    [*] --> NoTask
    NoTask --> Capsule: task begin（目标文字）
    Capsule --> Capsule: 每步更新「Muse · 点击『查询车票』」
    Capsule --> Notice: ask / blocked → 长成一张卡（问题 + Open 按钮，1 分钟后自动折回）
    Notice --> Capsule: 用户回答
    Capsule --> Stopped: 用户按 Stop（一次点击，无长按无菜单）
    Stopped --> NoTask: 在飞的请求以 nanomuse:stop 失败<br/>后续请求一并失败直到下一次 begin
    Capsule --> NoTask: task end（打勾一瞬间 → 回到 nanoMuse 看汇报）
    note right of Capsule
      胶囊与指痕覆盖层都不进截图（模型看不到自己的标记）
      任务状态随 hello 的 phone.task 下发，
      重连时胶囊能恢复；socket 永久关闭或长时间无请求则自行收起
    end note
```

被 Stop 后，主 Agent 得到的指示是「不要再操作手机，去问用户下一步怎么办」。

### 3.4 轨迹（可解释、可回放、可提 issue）

每次 `phone_task` 写一份 JSONL：`<data_dir>/phone-traces/pt-<ts>-<id>.jsonl`，含 `task`（目标/app/上下文）、每步 `step`（app 与路由、截图路径、模型 Thought 与 Action、工具调用、真正下发的设备动作、耗时、错误）、`end`（状态/步数/秒数）。保留最近 200 份 trace、400 张截图。
`nanomuse phone trace <id> -o trace.html` 生成**自包含 HTML**（截图内联，点击画成环、滑动画成线，画在模型当时看到的那张图上），可以直接贴进 issue。

## 4. F7 电脑 Hands：「图片就是单位」

历史上 Linux 点击总偏一点，根因是三个坐标空间被混用：X11 的物理像素（4K = 3840×2160）、Electron 的逻辑尺寸（1920×1080）、给模型看的图片（1596×896）。修复方式是把**图片定为唯一单位**：

```mermaid
graph LR
    A["hands 空间<br/>Linux: X root 像素<br/>macOS: points（scale=1）<br/>Windows: 物理像素"] --> B["picture_size()<br/>① 按 [hands] max_image_width=1600 缩放<br/>② 像素预算 ≤ 2 Mpx（PICTURE_MAX_PIXELS）<br/>③ smart_resize 对齐 28 像素网格（Qwen-VL 自身预处理）<br/>→ 模型内部的 resize 变成恒等，它说的像素就是它看的像素"]
    B --> C["模型输出 x,y / box / x2,y2<br/>或 coords='norm1000' 的 0–1000 网格"]
    C --> D["Mapping：图片像素 → hands 像素（用于真正点击）<br/>→ 屏幕比例（用于画标记/辉光）"]
    D --> E["computer_act：click/drag/scroll/type/key …"]
    C --> F["trajectory：把动作画回该步截图上"]
```

`computer_screen` 的首行报图片尺寸，末行明确写 *Coordinates: pixels of this 1596×896 picture, (0,0) top-left.*；客户端拿到 `picture_size` 与 `screen_size` 两个字段分别使用。

后端与权限（`docs/gui.md`、`docs/desktop.md`）：

| 后端 | hands 空间 | 说明 |
|---|---|---|
| `desktop`（桌面 App） | 逻辑尺寸 × scale（macOS scale=1） | App 自带 operator（`@computer-use/nut-js`，UI-TARS-desktop 的移植）走 loopback HTTP；`NANOMUSE_OPERATOR_URL` 存在时 `auto` 就用它 |
| `pyautogui` | `pyautogui.size()` | macOS 下 App 内不用它 |
| `xdotool` | X11 root 像素 | 仅 X11 |

- **macOS 只有一条路径**：截图与输入都由 *nanoMuse Computer Use*（App 包内的 Swift 小程序，自己持有 Screen Recording + Accessibility 两项授权，ScreenCaptureKit 截图 + CGEvent 输入）完成；缺授权返回 `403` 并把系统设置的原话带回聊天；**不回退** `desktopCapturer`/`mss`，因为那会二次向 TCC 请求、或把一张全黑图当成屏幕喂给模型。
- **窗口模式（macOS）**：`GET /windows` 列窗口，`POST /window {id}` 用 `SCContentFilter(desktopIndependentWindow:)` 只截该窗口（无阴影无光标，附 frame 以便像素↔点换算）；鼠标键盘事件仍由运行时 `CGEventPostToPid` 发到目标进程，所以 Accessibility 面板里 *nanoMuse* 那一行也要开。
- **Linux 只支持 X11**：Wayland 下 `/info` 直接说手不可用、`/screenshot` 返回 `503`，绝不「退到 XWayland 下的 xdotool 移动一个你看不见的指针」。
- **每个应用一次授权**：一个会话里对某 App 的第一次 `computer_act` 会问 *Let <Muse> use <App>?*，答案是 `computer_app:<id>` 授权（可在 Permissions 撤销）；应用内部的动作级规则照旧生效。
- **轨迹回放**：宿主在内存里保留每次 run 最多 40 步、4 次 run、64 MB 图片，经 `GET /nanomuse/cloud/trajectory?session=` 与 `.../stage/frame?seq=N` 供窗口绘制：每步截图上画出点击环、拖拽箭头、滚动 V 形、输入的字符或组合键，配该步之前 agent 说的话。
- 桌面端的可见性：屏幕边缘呼吸辉光（蓝=working、琥珀=waiting）、动作点标记、拖拽虚线、顶部胶囊（脸 + Step N + 步骤文字 + *I'll take it* + *Stop*，仅在 nanoMuse 窗口不在前台时显示）；把鼠标甩到屏幕角也能停。所有光效 2.4s 呼吸，尊重 *reduce motion*。

## 5. Hands 与其它特性的耦合

```mermaid
graph TB
    subgraph Hands["F6/F7 Hands"]
        OP["operator 内循环"]
        LBL["label（模型自己那句 Action）"]
    end
    LBL -->|"是裁决的唯一可读依据"| SENT["F1 Sentinel<br/>sensitive_words / 元素文本取严 / 只给 once"]
    OP -->|"phone_screen reads_private_data"| TAINT["taint：读屏即污染<br/>此后向白名单外发数据必问"]
    SENT -->|"审批卡"| WHERE{"这一步是谁发起的?"}
    WHERE -->|"本机聊天"| CARD1["本机卡片 / 终端提问"]
    WHERE -->|"另一台设备转派的 task"| CARD2["event{stage:approval} 回到发起设备"]
    WHERE -->|"电脑的定时任务、无人在电脑前"| CARD3["event_push（any_device）→ 账号下所有手机<br/>锁屏后也能答，含支付词也推"]
    OP -->|"hand_over"| HOLD["F1 holds：密码/验证码/CAPTCHA/支付确认由人输入"]
    OP -->|"trace / trajectory"| EXP["可解释性：JSONL + 自包含 HTML + 桌面轨迹卡"]
    LADDER["F8 阶梯 + 技能 channel:"] -->|"决定要不要动屏幕"| OP
    HUB["F9 Hub"] -->|"手机与电脑互为手脚<br/>device_screen / delegate"| OP
    ID["F11 身份"] -->|"胶囊与辉光上是它的脸"| OP
```

三条值得借鉴的结论：

1. **GUI 操作的安全性不来自「看懂 UI」，而来自「让模型说出它要点什么」**：`label` 是 operator 的自然语言 Action 句，它同时充当审批卡文案、Sentinel 的判据、trace 的记录。有元素树时再取严，没树（WebView/Flutter/游戏/`FLAG_SECURE`）时循环照跑。
2. **屏幕内容天然是隐私**，所以「读屏」直接进入污点体系，与「读邮件」同级——这一条把 GUI agent 与数据外泄防线接在了一起。
3. **可见 + 可停 + 可回放**是三件套：覆盖层指痕（但排除在截图外）、胶囊 Stop、JSONL/HTML 轨迹。缺任何一件，用户都无法建立信任。
