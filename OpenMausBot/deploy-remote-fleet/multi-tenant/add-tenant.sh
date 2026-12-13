#!/usr/bin/env bash
# 新建一个租户工作区（一个用户/客户）：独立容器、独立数据目录、独立子域名，
# 可选地装好并配置该租户自己的 Claude Code 自定义终结点。
#
# 用法：sudo ./multi-tenant/add-tenant.sh <slug> [选项]
# 选项：
#   --admin EMAIL           管理员（默认 <slug>@openmausbot.local；可重复）
#   --member EMAIL          成员，只有聊天与审批（可重复）
#   --cap USD               每月额度（config.json budgets.monthlyUsd）
#   --memory 2G             容器内存上限
#   --brand FILE            品牌 JSON
#   --claude-endpoint URL   自定义 Claude 终结点（第三方 Anthropic 兼容 API，如 https://apihub.agnes-ai.cn）
#   --claude-key-file F     终结点的 API key 文件（600）
#   --claude-model M        主模型 id
#   --claude-fast-model M   快速模型 id（可省）
#   --claude-name NAME      终结点显示名（默认 URL 的主机名）
#
# 例：
#   sudo ./multi-tenant/add-tenant.sh guest1
#   sudo ./multi-tenant/add-tenant.sh guest1 --cap 20 --memory 2G
#   sudo ./multi-tenant/add-tenant.sh guest1 --claude-endpoint https://apihub.agnes-ai.cn \
#        --claude-key-file /root/agnes.key --claude-model agnes-2.5-flash --claude-name Agnes
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

CLI_PATH=/data/.openmausbot/tools/npm/bin/claude

usage() {
  sed -n '2,24p' "$0" >&2
}

[[ $# -ge 1 ]] || { usage; exit 2; }
slug="$1"; shift
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug（小写字母开头，只含 a-z 0-9 -，2–31 位）"

admins=()
members=()
cap=""
memory=""
brand=""
ep_url=""
ep_key=""
ep_model=""
ep_fast=""
ep_name=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --admin) admins+=("${2:?--admin 需要邮箱}"); shift 2 ;;
    --member) members+=("${2:?--member 需要邮箱}"); shift 2 ;;
    --cap) cap="${2:?--cap 需要金额}"; shift 2 ;;
    --memory) memory="${2:?--memory 需要值}"; shift 2 ;;
    --brand) brand="${2:?--brand 需要文件}"; shift 2 ;;
    --claude-endpoint) ep_url="${2:?--claude-endpoint 需要 URL}"; shift 2 ;;
    --claude-key-file) ep_key="${2:?--claude-key-file 需要文件}"; shift 2 ;;
    --claude-model) ep_model="${2:?--claude-model 需要模型 id}"; shift 2 ;;
    --claude-fast-model) ep_fast="${2:?--claude-fast-model 需要模型 id}"; shift 2 ;;
    --claude-name) ep_name="${2:?--claude-name 需要名称}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

# Claude 选项要么都不给，要么 url + key + model 齐全。
if [[ -n "$ep_url$ep_key$ep_model$ep_fast$ep_name" ]]; then
  [[ -n "$ep_url" && -n "$ep_key" && -n "$ep_model" ]] \
    || die "配置 Claude 终结点需要同时给 --claude-endpoint、--claude-key-file、--claude-model"
  [[ -f "$ep_key" ]] || die "找不到 key 文件：$ep_key"
  [[ "$ep_url" == http://* || "$ep_url" == https://* ]] || die "--claude-endpoint 需要 http(s) URL"
fi

registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
container_running "$CADDY_CONTAINER" || die "Caddy 容器未运行：先运行 sudo ./deploy.sh"
[[ -z "$(workspace_field "$slug" slug || true)" ]] || die "工作区 $slug 已存在（./list.sh）"
container_exists "omb-$slug" && die "已有同名容器 omb-$slug；先清理再重试"

if (( ${#admins[@]} == 0 )); then
  admins=("$slug@openmausbot.local")
fi

say "== 1/3 创建工作区 $slug（管理员 ${admins[*]}）=="
cargs=("$slug" "${admins[0]}")
for ((i = 1; i < ${#admins[@]}; i++)); do
  cargs+=(--admin "${admins[$i]}")
done
for member in "${members[@]}"; do
  cargs+=(--member "$member")
done
[[ -n "$cap" ]] && cargs+=(--cap "$cap")
[[ -n "$memory" ]] && cargs+=(--memory "$memory")
[[ -n "$brand" ]] && cargs+=(--brand "$brand")
"$DEPLOY_DIR/create.sh" "${cargs[@]}"

# 终结点条目必须在 config.json 里显式写 cli：新建工作区时还没有 instances.claude
# 可以继承，configure.sh 创建终结点时 cli 会是空的，驱动就找不到 claude。
# 同时补上默认 claude 实例（与已配置好的工作区一致）和 settings.json 模板。
finish_claude_config() {
  local data="$FLEET_DATA_ROOT/$1" cfg="$FLEET_DATA_ROOT/$1/.openmausbot/config.json" uid gid
  uid="$(stat -c %u "$data")"
  gid="$(stat -c %g "$data")"
  python3 - "$cfg" "$CLI_PATH" <<'PY'
import json, os, sys, tempfile
path, cli = sys.argv[1:3]
with open(path, encoding="utf-8") as fh:
    cfg = json.load(fh)
st = os.stat(path)
instances = cfg.setdefault("instances", {})
changed = False
for entry in instances.values():
    if not isinstance(entry, dict) or entry.get("driver") != "claudeAgent":
        continue
    conf = entry.setdefault("config", {})
    if not isinstance(conf.get("endpointModels"), list):
        continue
    if conf.get("cli") != cli:
        conf["cli"] = cli
        changed = True
base = instances.get("claude")
if not isinstance(base, dict):
    instances["claude"] = {"driver": "claudeAgent", "config": {"cli": cli}}
    changed = True
else:
    if not base.get("driver"):
        base["driver"] = "claudeAgent"
    conf = base.setdefault("config", {})
    if not conf.get("cli"):
        conf["cli"] = cli
        changed = True
if not changed:
    print("unchanged")
    raise SystemExit(0)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
os.chmod(tmp, 0o600)
os.chown(tmp, st.st_uid, st.st_gid)
os.replace(tmp, path)
print("patched")
PY
  install -d -m 0700 -o "$uid" -g "$gid" "$data/.claude"
  [[ -f "$data/.claude/settings.json" ]] || \
    install -m 0600 -o "$uid" -g "$gid" "$DEPLOY_DIR/claude/settings.json" "$data/.claude/settings.json"
}

if [[ -n "$ep_url" ]]; then
  say ""
  say "== 2/3 给 $slug 安装 Claude Code 并配置自定义终结点 =="
  "$DEPLOY_DIR/claude/install.sh" "$slug" --no-restart
  cep=("$slug" --endpoint "$ep_url" --api-key-file "$ep_key" --model "$ep_model" --no-restart)
  [[ -n "$ep_fast" ]] && cep+=(--fast-model "$ep_fast")
  [[ -n "$ep_name" ]] && cep+=(--name "$ep_name")
  "$DEPLOY_DIR/claude/configure.sh" "${cep[@]}"
  finish_claude_config "$slug"
  say "  重启 omb-$slug 让 OpenMausBot 重新读取配置 …"
  docker restart "omb-$slug" >/dev/null
  if wait_health "$slug" 240; then
    ok "$slug 已重启并健康"
  else
    warn "$slug 重启后未健康：sudo ./logs.sh $slug -n 60"
  fi
else
  say ""
  say "== 2/3 跳过 Claude 配置（没给 --claude-endpoint）=="
fi

say ""
say "== 3/3 完成 =="
host="$(workspace_field "$slug" host)"
ok "租户 $slug：https://$host"
say "  管理员    ${admins[*]}"
(( ${#members[@]} > 0 )) && say "  成员      ${members[*]}"
say "  数据      $FLEET_DATA_ROOT/$slug"
if [[ -n "$ep_url" ]]; then
  say "  Claude    $ep_url（$ep_model${ep_fast:+ / $ep_fast}）"
fi
say ""
say "登录（一次性配对链接，只显示在你的终端）：sudo ./pair.sh $slug"
say "验证：sudo ./status.sh；sudo ./claude/verify.sh $slug --live"