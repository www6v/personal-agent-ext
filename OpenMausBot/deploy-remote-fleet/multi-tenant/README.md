# 多租户 / 多用户

这个目录讲清一件事：**在这套 Docker fleet 里，“加用户”有三种完全不同的做法**，
先选对层次，再用对应命令。

| 层次 | 是什么 | 隔离程度 | 用什么 |
| --- | --- | --- | --- |
| ① 登录用户 | 同一个工作区里，多个邮箱可以登录、共用同一批 bots 和聊天 | 无（同一个工作区） | `../users.sh` 或本目录 `add-user.sh` |
| ② 租户工作区 | 每个用户/客户一个**独立**容器、数据目录和子域名 | 容器 + 数据 + 域名 | `../create.sh` 或本目录 `add-tenant.sh` |
| ③ 操作系统账号 | Linux 系统用户（systemd 服务） | 系统级 | 本 Docker 版**不用**，见 `deploy-local-fleet` |

- 想“再加几个人能用现有工作区” → ①
- 想“再开一个客户/用户，互相看不到对方的东西” → ②（这是本目录的重点）
- fleet 里每个工作区进程都以容器内的 `maus`（uid 1001）运行，宿主上没有为租户建
  Linux 账号；不要用 `useradd`，那套属于 systemd 版 fleet。

---

## ② 新增租户工作区（推荐：一人一个）

每个租户 = 一个工作区：容器 `omb-<slug>`、数据 `/var/lib/openmausbot/<slug>`、
地址 `https://<slug>.buytoken.chat`、独立的 `config.json`（登录名单、密钥、额度）。

### 一条命令

```bash
cd /home/wei/personal-agent-ext/OpenMausBot/deploy-remote-fleet

# 最小用法：管理员邮箱默认 <slug>@openmausbot.local
sudo ./multi-tenant/add-tenant.sh guest1

# 完整用法
sudo ./multi-tenant/add-tenant.sh guest2 \
  --admin boss@guest2.example \
  --member ops@guest2.example \
  --cap 20 --memory 2G \
  --claude-endpoint https://apihub.agnes-ai.cn \
  --claude-key-file /root/guest2-agnes.key \
  --claude-model agnes-2.5-flash \
  --claude-fast-model agnes-2.5-flash \
  --claude-name Agnes
```

`add-tenant.sh` 做的事：校验 slug 和参数 → 调 `../create.sh`（注册表登记、写种子
`config.json`、实例 env、起容器、写 Caddy 站点、签证书、健康检查）→ 如果给了
`--claude-*`，再调 `../claude/install.sh` 和 `../claude/configure.sh` 装好并配置
Claude Code 的自定义终结点 → 最后打印地址、登录命令和验证命令。

选项

| 选项 | 说明 |
| --- | --- |
| `--admin EMAIL` | 管理员（默认 `<slug>@openmausbot.local`；可重复） |
| `--member EMAIL` | 成员，只有聊天与审批（可重复） |
| `--cap USD` | 该租户每月花费上限（`config.json` 的 `budgets.monthlyUsd`） |
| `--memory 2G` | 容器内存上限（`docker --memory`） |
| `--brand FILE` | 品牌 JSON，复制到 `brand.json` |
| `--claude-endpoint URL` | 给该租户配自定义 Claude 终结点（第三方 Anthropic 兼容 API，如 `https://apihub.agnes-ai.cn`） |
| `--claude-key-file F` | 终结点的 API key 文件（600；不要写进命令行） |
| `--claude-model M` / `--claude-fast-model M` | 主模型 / 快速模型 |
| `--claude-name NAME` | 终结点显示名 |

### 手工分步（等价）

```bash
sudo ./create.sh guest1 guest1@openmausbot.local [--member ...] [--cap ...] [--memory ...]
sudo ./claude/install.sh guest1
sudo ./claude/configure.sh guest1 --endpoint https://apihub.agnes-ai.cn \
  --api-key-file /root/guest1-agnes.key --model agnes-2.5-flash --fast-model agnes-2.5-flash --name Agnes
```

### 创建后

```bash
sudo ./list.sh                     # 所有租户
sudo ./status.sh                   # 健康 / HTTPS / 证书
sudo ./claude/verify.sh guest1 guest2 --live   # Claude 实测
sudo ./users.sh guest1 list        # 该租户的登录名单
```

登录：邮件验证码需要 `FLEET_SIGNIN_SMTP_URL`（当前**未配置**），所以现在只能用一次性
配对链接，在服务器上生成、只打印在你的终端：

```bash
sudo ./pair.sh guest1
sudo ./pair.sh guest2
```

把链接发给对应的人；链接一次性，默认有效期 3650 天（约 10 年，`--ttl` 可改短），不要贴进聊天或工单。

### 日常运维

```bash
sudo ./suspend.sh guest1           # 暂停（保留数据/域名，访问 503）
sudo ./resume.sh guest1            # 恢复
sudo ./delete.sh guest1 --yes      # 删除（默认连数据一起删；--keep-data 只退役）
sudo ./upgrade.sh                  # 升级镜像，所有运行中的租户一起重建
```

### 注意

- **DNS**：`*.buytoken.chat` 必须泛解析到本机公网 IP（当前已生效）。新租户不需要单独配 DNS。
- **证书**：Caddy 自动为每个新子域申请 Let's Encrypt 证书，续期自动。
- **资源**：空闲租户约 220 MB 内存；装了 Claude Code 后每个数据目录约 0.9 GB 磁盘。
  创建前用 `free -m`、`df -h /var/lib/openmausbot` 看一眼。
- **密钥隔离**：每个租户的 API key 只写进自己的 `config.json`（600）。给租户配独立的
  key 时，`--claude-key-file` 只读一次，不落盘、不回显。
- **备份**：`sudo ./suspend.sh guest1 && sudo tar -C /var/lib/openmausbot -czf guest1.tgz guest1 && sudo ./resume.sh guest1`
  （备份文件含密钥，按密钥对待）。

---

## ① 给已有工作区加登录用户（多个邮箱共用一个工作区）

登录名单在 `<数据目录>/.openmausbot/config.json` 的 `signIn.admins`（全权限）与
`signIn.members`（只有聊天与审批）。改动**立即生效，不用重启**。

```bash
# 单个工作区（users.sh 就是为此而生）
sudo ./users.sh guest1 list
sudo ./users.sh guest1 add alice@example.com --chat-only
sudo ./users.sh guest1 add boss@example.com            # 默认全权限

# 同一个用户加到多个/全部工作区
sudo ./multi-tenant/add-user.sh add alice@example.com --chat-only --tenant guest1 guest2
sudo ./multi-tenant/add-user.sh add boss@example.com   # 不带 --tenant：所有工作区
sudo ./multi-tenant/add-user.sh remove alice@example.com --tenant guest1
sudo ./multi-tenant/add-user.sh list
```

- 邮箱也支持 `@domain.com` 后缀形式（整个域放行）。
- `admin` 与 `member` 的区别只是权限范围，不隔离数据：同一个工作区里大家看到同样的 bots 和聊天。
- 登录仍然要过“邮件验证码或配对链接”这一关：没有 SMTP 时，用 `sudo ./pair.sh <slug>`
  生成一次性链接，或者给该用户一个已登录的浏览器。
- 邮件验证码：在 `.env` 设 `FLEET_SIGNIN_SMTP_URL`（和 `FLEET_SIGNIN_SMTP_FROM`），
  对已有工作区把 `OMB_SIGNIN_SMTP_URL` 追加进 `/etc/openmausbot/instances/<slug>.env`，
  再 `sudo ./resume.sh <slug>`（重建容器）。之后用户就能在 `https://<slug>.buytoken.chat`
  输入邮箱收验证码登录。

---

## ③ 操作系统账号（本 Docker 版不用）

`deploy-local-fleet`（systemd 版）为每个客户建 Linux 账号 + systemd 模板单元。
本目录是 Docker 版：容器内固定以 `maus` 运行，宿主上没有租户系统账号，也不应该在
宿主 `useradd` —— 那样得到的账号既不能进容器，也不会出现在 OpenMausBot 的登录名单里。
需要“每个客户一个系统账号”的形态时，改用 `deploy-local-fleet`。

---

## 本机现状（2026-12-11）

| 租户 | 地址 | 管理员 | Claude |
| --- | --- | --- | --- |
| demo（内部名，域名 personal） | https://personal.buytoken.chat | admin@openmausbot.local | Agnes 自定义终结点（agnes-2.5-flash） |
| guest1 | https://guest1.buytoken.chat | guest1@openmausbot.local | Agnes 自定义终结点（agnes-2.5-flash） |
| guest2 | https://guest2.buytoken.chat | guest2@openmausbot.local | Agnes 自定义终结点（agnes-2.5-flash） |

> 2026-12-12：Claude 引擎已从 MiniMax 切到 **Agnes**（`https://apihub.agnes-ai.cn`，
> 模型 `agnes-2.5-flash`）。`apihub.agnes-ai.com` 在国内不可达（DNS 污染 + SNI 封锁），
> `.cn` 入口与 `.com` 是同一套账号，key 通用。三个工作区都实测通过（Claude Code 返回 OK）。

## 排错

| 现象 | 处理 |
| --- | --- |
| `create.sh`：`工作区 ... 已在注册表里` | 先 `./list.sh` 看是不是已存在；删除用 `./delete.sh <slug> --yes` |
| 新子域 HTTPS 报证书错误 | DNS 泛解析是否生效（`getent hosts <slug>.buytoken.chat`）；`docker logs omb-fleet-caddy --tail 50` |
| 页面“没有可用的模型提供方” | 该租户还没配 Claude 终结点：`sudo ./claude/configure.sh <slug> --endpoint ...` |
| 请求报 429 / 「用量上限」 | 该 key 的额度用完：换 key 或在供应商控制台充值；配置本身有效，额度恢复即用 |
| 用户收不到验证码 | SMTP 未配置（见上）；先用 `./pair.sh <slug>` |
| 创建后 240 秒不健康 | `sudo ./logs.sh <slug> -n 100`；常见是磁盘满或数据目录属主不对 |