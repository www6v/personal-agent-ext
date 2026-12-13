# Claude Code（`claude/`）

让每个 OpenMausBot 工作区都装好、配好 **Claude Code**，这样 OpenMausBot 的
「Claude」引擎（`claudeAgent` driver）可以直接用它出活。

## 这是怎么工作的

- OpenMausBot 的 Claude 引擎不是一个内置 API 客户端，而是**启动工作区里的 `claude` CLI**
  （Claude Agent SDK → Claude Code）。
- CLI 装在**工作区数据目录**里：容器内 `/data/.openmausbot/tools/npm`，宿主上
  `/var/lib/openmausbot/<slug>/.openmausbot/tools/npm`；OpenMausBot 把
  `config.json` 的 `instances.claude.config.cli` 指向
  `/data/.openmausbot/tools/npm/bin/claude`。
- 登录态与 CLI 设置存在容器内 `/data/.claude`（宿主 `/var/lib/openmausbot/<slug>/.claude`），
  跟工作区数据一起持久化、一起备份。
- 认证有三条路，应用都会给 CLI 用上：
  1. **API key**：写进 `config.json` 的 `anthropic.key`（可带 `anthropic.url`）。
     应用把它注入每个 Claude 实例的 `ANTHROPIC_API_KEY` / `ANTHROPIC_BASE_URL`。
  2. **Claude 订阅登录**：在工作区 UI 里 Settings → AI → Claude → Sign in，
     登录态落在 `/data/.claude`。也可以用 `claude setup-token` 生成的长期令牌
     （写进 `settings.json` 的 `env.CLAUDE_CODE_OAUTH_TOKEN`）。
  3. **自定义终结点**（第三方 Claude API，例如 Agnes、MiniMax、DeepSeek、GLM）：在 `config.json` 的
     `instances` 里加一个独立的 `claudeAgent` 实例（页面上是 Settings → AI → 自定义终结点）。
     它有自己的 `ANTHROPIC_BASE_URL`、token、模型列表和 CLI 配置目录
     （`/data/.openmausbot/providers/<实例 id>`），不碰默认 Claude 账号，也不碰工作区密钥。
     页面上模型选择器提示「没有可用的模型提供方」、Claude 显示「未登录」，缺的就是这一项。

> 这台服务器没有装 Node，Claude Code 只装进**容器**里（每个工作区自己的数据目录），
> 不污染宿主机，也不需要重建镜像。

## 文件

| 文件 | 作用 |
| --- | --- |
| `install.sh` | 给工作区安装 Claude Code（装进 `/data/.openmausbot/tools/npm`，可指定版本/registry；缺 `config.json` 的 `instances.claude.config.cli` 时补上，并重启让它生效） |
| `configure.sh` | 写认证（API key / base URL / 订阅令牌）或自定义终结点（第三方 Claude API）到 `config.json`，并把 `settings.json` 模板合并进工作区的 `.claude/settings.json`，默认重启工作区 |
| `settings.json` | Claude Code 设置模板：关掉自动更新、遥测和非必要网络请求（更新由 OpenMausBot/npm 管理） |
| `verify.sh` | 检查：CLI 版本、应用指向的路径、认证方式、settings、自定义终结点；`--live` 会真发一次最小请求 |

所有脚本都复用 `../lib/common.sh`（`.env`、注册表、健康检查），除查看外都需要 root。

## 快速开始

```bash
cd /home/wei/personal-agent-ext/OpenMausBot/deploy-remote-fleet

# 1) 安装（缺省对所有工作区；OpenMausBot 一般已经装过，会显示版本并跳过）
sudo ./claude/install.sh --all

# 2) 配置认证（三选一）
#    a. Anthropic API key（按量计费）：
sudo ./claude/configure.sh demo --api-key-file ./anthropic.key
#       可选第三方网关：--base-url https://your-gateway.example
#    b. Claude 订阅：在工作区 UI → Settings → AI → Claude → Sign in
#       或者用本机 `claude setup-token` 生成的令牌：
sudo ./claude/configure.sh demo --oauth-token-file ./claude-token
#    c. 自定义终结点（Agnes 国内站，Anthropic 兼容接口）：
sudo ./claude/configure.sh demo \
  --endpoint https://apihub.agnes-ai.cn --api-key-file ./agnes.key \
  --model agnes-2.5-flash --fast-model agnes-2.5-flash --name Agnes

# 3) 验证（--live 会真实发一次 "OK" 请求，用量极小）
sudo ./claude/verify.sh demo --live
```

### Agnes（`apihub`）怎么填

- **用 `.cn` 入口**：`https://apihub.agnes-ai.cn`。`.com` 那个域名
  （`apihub.agnes-ai.com`）在国内服务器上**不可达**：DNS 被污染（解析到假 IP），
  直连真实 Cloudflare IP 也会因 SNI 被重置。两边是同一套账号，**key 通用**。
- 接口是 Anthropic 兼容的：Claude Code 请求 `POST <base>/v1/messages`，
  token 走 `x-api-key` 或 `Authorization: Bearer`，流式 SSE 正常。
- 模型 id 从这里查（需要 key）：

  ```bash
  curl -s -H "Authorization: Bearer $(cat ./agnes.key)" https://apihub.agnes-ai.cn/v1/models
  ```

  常用的文本模型：`agnes-2.5-flash`、`agnes-3.0-flash`、`agnes-2.5-pro`、`agnes-3.0-pro`。
  带 `video` / `image` 的是多媒体模型，不能用于聊天。
- `--endpoint` 填**不带 `/v1`** 的基址（`https://apihub.agnes-ai.cn`）；CLI 自己会拼 `/v1/messages`。

`--api-key-file` 里只放一行 key（`sk-ant-…`、`sk-cp-…`）。不要用 `--api-key` 直接传：会留在
shell 历史里。脚本只在写入后打印掩码（`sk-ant-…abcd`），完整值不落日志、不回显。

## 选项

### install.sh

```bash
sudo ./claude/install.sh [slug ...] [--all] \
  [--version 2.1.337]      # 固定版本；缺省装 npm 的 latest
  [--registry URL]         # 缺省用 .env 的 FLEET_NPM_REGISTRY（npmmirror）
  [--force]                # 已装也重装/升级
  [--no-restart]           # 改了 config.json 也不重启
```

- 安装位置就是 OpenMausBot 自己的引擎前缀，所以装完 `config.json` 不用改也能用；
  只有 `instances` 块里缺 `claude` 或 `config.cli` 为空时才会补写。
- 静默安装的平台包缺失（npm 偶尔发生）会被 `--version` 检查抓到，加 `--force` 重试一次即可。

### configure.sh

```bash
sudo ./claude/configure.sh <slug|--all> (--api-key-file F | --api-key K | --oauth-token-file F | --oauth-token T | --clear)
  [--base-url URL]   # 与 API key 一起用（ANTHROPIC_BASE_URL，自建/第三方兼容网关）
  [--no-restart]     # 只改文件，下次重启生效
  [--no-settings]    # 不写 .claude/settings.json

sudo ./claude/configure.sh <slug|--all> --endpoint URL (--api-key-file F | --api-key K) --model M
  [--fast-model M2]  # CLI 小任务用的模型（haiku / small-fast）；缺省用 --model
  [--name NAME]      # 页面上显示的名字；缺省用终结点的主机名
  [--id ID]          # 指定实例 id；缺省按 URL 找到已有的就更新，否则新建 claude-<uuid>
  [--no-restart]

sudo ./claude/configure.sh <slug|--all> --remove-endpoint ID   # 删除一个自定义终结点
```

- 写 `config.json` 的 `anthropic.key` / `anthropic.url`，文件保持 `600`、属主 `1001:1001`（镜像里的 `maus`）。
- `settings.json` 是**合并**写入：模板只补缺失的键，工作区里已有的设置不会被覆盖；
  订阅令牌写在 `env.CLAUDE_CODE_OAUTH_TOKEN`。
- 选订阅令牌时会把 `anthropic.key` 移除（API key 优先于订阅，避免误按量计费）。
- `--clear` 清掉 key/url 和令牌，回到未配置状态。
- `--endpoint` 写的实例和页面上「添加终结点」保存的结构一致：`environment` 里是
  `ANTHROPIC_BASE_URL` / `ANTHROPIC_AUTH_TOKEN` / `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL`，
  opus、sonnet、haiku 都指向 `--model`，`config.endpointModels` 是页面上可选的模型。
  同一个 URL 再配一次是**更新**，不会堆重复项；token 只进这个实例，不写 `anthropic.key`。
- `config.json` 只在应用启动时读取，所以默认会 `docker restart omb-<slug>` 并等健康。

### verify.sh

```bash
sudo ./claude/verify.sh [slug ...] [--all] [--live] [--timeout 120]
```

逐项打印 CLI 路径/版本、应用配置、认证方式、settings、自定义终结点（id、地址、模型）；
`--live` 在容器里用工作区自己的配置跑 `claude -p "Reply with exactly: OK"`（默认实例和每个
终结点各一次），确认网络与凭据真的可用。有失败项时退出码为 1。

## 与镜像构建的关系（可选）

不想让应用在首次启动时自己下载，也可以把 CLI 烤进镜像：在 `.env` 里设

```
FLEET_ENGINES=@anthropic-ai/claude-code
```

再 `sudo ./upgrade.sh`（npm 构建模式）。两条路可以并存：`config.json` 指向的
`/data/.openmausbot/tools/npm/bin/claude` 永远优先，镜像里的只是兜底。

## 排障

| 现象 | 处理 |
| --- | --- |
| 页面模型选择器说「没有可用的模型提供方」 | 没有可用的引擎：配一个自定义终结点（`--endpoint …`）或登录 Claude |
| 页面里 Claude 一直显示「未登录 / 需要处理」 | 那是官方 Claude 账号；用自定义终结点时它保持未登录是正常的，在模型选择器里选终结点的模型 |
| `install.sh` 里 npm 拉包超时/404 | `--registry https://registry.npmjs.org` 重试；或检查容器出网（npm 代理） |
| 装完 `claude --version` 仍失败 | npm 漏装平台包：`--force` 重装；仍不行看 `docker logs omb-<slug>` 里的引擎安装错误 |
| `verify.sh --live` 报 401 / invalid key | key 复制不完整，或用了别人的 base URL；`--clear` 后重配 |
| 终结点实测报 `model … is no longer available` / `unknown model` | 模型 id 不对：先 `curl -H "Authorization: Bearer $KEY" https://apihub.agnes-ai.cn/v1/models` 查一遍；Agnes 常用 `agnes-2.5-flash`、`agnes-3.0-flash`、`agnes-2.5-pro`、`agnes-3.0-pro` |
| 实测报 429 / 「用量上限」 | 供应商额度用完（配置本身没问题）：MiniMax 提示 Token Plan、Agnes 提示额度不足；在对应控制台充值或换 key，额度恢复后 `verify.sh --live` 即可通过 |
| 终结点域名连不上（curl 超时 / `connection reset`） | 域名被墙或 DNS 污染：Agnes 用 `https://apihub.agnes-ai.cn`（`.com` 不可达，key 通用） |
| 报 `not logged in` / `Please run /login` | 没配认证：用 `configure.sh`，或在 UI 里登录 |
| 订阅登录后在容器重建后丢失 | 不会：`/data/.claude` 在数据目录里；若换工作区要重新登录 |
| 想确认 OpenMausBot 认定的 CLI | `sudo ./claude/verify.sh <slug>` 第一行就是 `config.json` 里的路径 |

## 安全

- `config.json`、`.claude/settings.json` 都是 `600`，只有 root（宿主）和容器里的 `maus` 能读。
- 终结点的 token 存在 `config.json` 的实例 `environment` 里，同样是 `600`。
- `settings.json` 里可能含订阅令牌；备份（`tar`）按密钥对待。
- 不要把这些文件提交进 git；`.env` 与密钥文件同理。
