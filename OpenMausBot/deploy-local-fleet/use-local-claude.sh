#!/usr/bin/env bash
# 让工作区的 Claude Code 走本机已有的 Claude Code 配置（cc-switch 等
# 自定义 ANTHROPIC_BASE_URL 的服务），不需要 claude auth login。
#
# 用法：
#   sudo ./use-local-claude.sh [slug] [--url http://127.0.0.1:15721] [--bots] [--model claude-opus-5]
#
# 不给 --url 时，从执行 sudo 的那个用户的 ~/.claude/settings.json 里读
# .env.ANTHROPIC_BASE_URL（cc-switch 写入的位置）；读不到就用 127.0.0.1:15721。
#
# --bots 会把该工作区里模型仍然是别的引擎的机器人切到 claude（默认
# claude-opus-5），方便直接开聊。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

SLUG="$FLEET_WORKSPACE"
URL=""
SWITCH_BOTS=0
MODEL="claude-opus-5"
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --url) URL="${2-}"; shift 2 ;;
    --url=*) URL="${1#*=}"; shift ;;
    --bots) SWITCH_BOTS=1; shift ;;
    --model) MODEL="${2-}"; shift 2 ;;
    --model=*) MODEL="${1#*=}"; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    -*) die "未知参数：$1" ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done
if [[ ${#POSITIONAL[@]} -gt 0 ]]; then SLUG="${POSITIONAL[0]}"; fi
[[ "$SLUG" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$SLUG"

port="$(workspace_field "$SLUG" port || true)"
host="$(workspace_field "$SLUG" host || true)"
status="$(workspace_field "$SLUG" status || true)"
[[ -n "$port" && -n "$host" ]] || die "注册表里没有工作区 $SLUG（先 ./list.sh）"
[[ "$status" == "running" ]] || die "工作区 $SLUG 状态是 $status；先 sudo ./resume.sh $SLUG"

envfile="$FLEET_INSTANCES/$SLUG.env"
[[ -f "$envfile" ]] || die "找不到 $envfile"
account="omb-$SLUG"
id "$account" >/dev/null 2>&1 || die "系统账号 $account 不存在"

# 1) 找 BASE_URL：优先 --url，其次 sudo 用户的 ~/.claude/settings.json
if [[ -z "$URL" && -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
  user_home="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
  if [[ -n "$user_home" && -f "$user_home/.claude/settings.json" ]]; then
    URL="$(python3 - "$user_home/.claude/settings.json" <<'PY' || true
import json, sys
try:
    print(json.load(open(sys.argv[1], encoding="utf-8")).get("env", {}).get("ANTHROPIC_BASE_URL", "") or "")
except Exception:
    print("")
PY
)"
  fi
fi
URL="${URL%/}"
[[ -n "$URL" ]] || URL="http://127.0.0.1:15721"
say "Claude Code 端点：$URL"

# 2) 从工作区账号确认能连上（fence 只拦工作区自己的端口，回环代理不受影响）
if command -v curl >/dev/null 2>&1; then
  code="$(runuser -u "$account" -- curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "$URL/" 2>/dev/null || true)"
  if [[ -z "$code" || "$code" == 000 ]]; then
    die "$account 连不上 $URL。确认这个服务在本机监听、且不是只允许其他用户的 socket。"
  fi
  ok "$account 可以访问 $URL（HTTP $code）"
else
  warn "没有 curl，跳过连通性检查。"
fi

# 3) 写入实例 env（systemd 读取；重启后生效）
backup="$envfile.bak.$(date +%Y%m%d-%H%M%S)"
cp -a "$envfile" "$backup"
python3 - "$envfile" "$URL" <<'PY'
import sys
path, url = sys.argv[1:3]
want = {"ANTHROPIC_BASE_URL": url}
lines = open(path, encoding="utf-8").read().splitlines()
have = {l.split("=", 1)[0].strip(): i for i, l in enumerate(lines) if "=" in l and not l.lstrip().startswith("#")}
for key, value in want.items():
    line = f"{key}={value}"
    if key in have:
        lines[have[key]] = line
    else:
        lines.append(line)
if "ANTHROPIC_AUTH_TOKEN" not in have:
    # Claude Code 需要一个非空 token 才会认为已登录；本地代理不校验它。
    lines.append("ANTHROPIC_AUTH_TOKEN=local-proxy")
open(path, "w", encoding="utf-8").write("\n".join(lines).rstrip("\n") + "\n")
PY
chown root:root "$envfile"
chmod 600 "$envfile"
ok "已写入 $envfile（备份：$backup）"

# 4) 重启并等健康检查
systemctl restart "openmausbot@$SLUG.service"
if wait_http "http://127.0.0.1:$port/api/health" 60; then
  ok "$SLUG 已重启，/api/health 正常"
else
  warn "$SLUG 重启后没有应答；journalctl -u openmausbot@$SLUG -n 50"
  exit 1
fi

# 5) 可选：把机器人切到 claude
if (( SWITCH_BOTS == 1 )); then
  if ! command -v curl >/dev/null 2>&1; then
    warn "没有 curl，跳过机器人切换。"
  else
    bots="$(curl -sS --noproxy '*' --max-time 10 "http://127.0.0.1:$port/api/bots" 2>/dev/null || true)"
    if [[ -z "$bots" ]]; then
      warn "读不到机器人列表；稍后在界面里选 Claude 模型即可。"
    else
      printf '%s' "$bots" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("\n".join(b["id"] for b in d.get("bots", []) if b.get("modelSelection", {}).get("instanceId") != "claude"))
' | while IFS= read -r bot; do
        [[ -n "$bot" ]] || continue
        if curl -sS --noproxy '*' --max-time 10 -X PATCH "http://127.0.0.1:$port/api/bots/$bot" \
            -H 'content-type: application/json' \
            -d "{\"modelSelection\":{\"instanceId\":\"claude\",\"model\":\"$MODEL\"}}" >/dev/null; then
          say "  机器人 $bot → claude / $MODEL"
        else
          warn "机器人 $bot 切换失败"
        fi
      done
    fi
  fi
fi

say ""
say "完成。打开 https://$host，Claude 引擎应显示为已连接（authenticated）。"
say "如果机器人还在用别的引擎，在设置里把模型改成 Claude，或重跑："
say "  sudo ./use-local-claude.sh $SLUG --bots --model $MODEL"
say ""
say "注意：这个端点由本机用户进程提供（cc-switch 等），它退出后工作区就会连不上。"
