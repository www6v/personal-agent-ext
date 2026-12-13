#!/usr/bin/env bash
# 检查工作区里的 Claude Code：CLI 是否安装、OpenMausBot 是否指向它、认证配置、settings.json、自定义终结点。
# 加 --live 会真的发一次最小请求（claude -p "Reply with exactly: OK"），用来确认网络和密钥可用。
#
# 用法：sudo ./claude/verify.sh [slug ...] [--all] [--live] [--timeout 120]
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

live=0
probe_timeout=120
want_all=0
slugs=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --live) live=1; shift ;;
    --timeout) probe_timeout="${2:?--timeout 需要秒数}"; shift 2 ;;
    --all) want_all=1; shift ;;
    -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
    -*) die "未知参数：$1" ;;
    *) slugs+=("$1"); shift ;;
  esac
done

registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
if (( want_all == 1 )) || [[ ${#slugs[@]} -eq 0 ]]; then
  mapfile -t slugs < <(workspace_slugs)
fi
[[ ${#slugs[@]} -gt 0 ]] || die "注册表里没有工作区。"

fail=0

# 宿主侧读 config.json / settings.json：输出 cli、是否有 key、base url、settings 是否存在、是否有订阅令牌。
read_state() {
  local slug="$1"
  python3 - "$FLEET_DATA_ROOT/$slug/.openmausbot/config.json" \
           "$FLEET_DATA_ROOT/$slug/.claude/settings.json" <<'PY'
import json, sys

def load(path):
    try:
        with open(path, encoding="utf-8") as fh:
            value = json.load(fh)
        return value if isinstance(value, dict) else {}
    except FileNotFoundError:
        return {}

cfg = load(sys.argv[1])
settings = load(sys.argv[2])
entry = ((cfg.get("instances") or {}).get("claude") or {})
cli = ((entry.get("config") or {}).get("cli") or "")
key = bool((cfg.get("anthropic") or {}).get("key"))
url = (cfg.get("anthropic") or {}).get("url") or "-"
token = bool(((settings.get("env") or {}).get("CLAUDE_CODE_OAUTH_TOKEN")))
print("\t".join([
    cli or "/data/.openmausbot/tools/npm/bin/claude",
    "key" if key else "no-key",
    url,
    "settings" if settings else "no-settings",
    "token" if token else "no-token",
]))
PY
}

# 宿主侧列出 config.json 里的自定义终结点：id、名称、cli、configDir、URL、模型、是否已存 token。
read_endpoints() {
  local slug="$1"
  python3 - "$FLEET_DATA_ROOT/$slug/.openmausbot/config.json" <<'PY'
import json, sys

def load(path):
    try:
        with open(path, encoding="utf-8") as fh:
            value = json.load(fh)
        return value if isinstance(value, dict) else {}
    except FileNotFoundError:
        return {}

cfg = load(sys.argv[1])
for iid, entry in (cfg.get("instances") or {}).items():
    if not isinstance(entry, dict) or entry.get("driver") != "claudeAgent":
        continue
    config = entry.get("config")
    if not isinstance(config, dict) or not isinstance(config.get("endpointModels"), list) or config.get("bedrock") is True:
        continue
    env = entry.get("environment") or {}
    print("\t".join([
        iid,
        entry.get("displayName") or iid,
        config.get("cli") or "claude",
        config.get("configDir") or "",
        env.get("ANTHROPIC_BASE_URL") or "-",
        ",".join(str(model) for model in config["endpointModels"]),
        "token" if (env.get("ANTHROPIC_AUTH_TOKEN") or env.get("ANTHROPIC_API_KEY")) else "no-token",
    ]))
PY
}

probe() { # slug cli → 跑一次最小请求；stdout 是 CLI 输出
  local slug="$1" cli="$2"
  timeout "$((probe_timeout + 15))" docker exec -i -u maus -e "CLAUDE_BIN=$cli" -e "PROBE_TIMEOUT=$probe_timeout" \
    "omb-$slug" sh -s <<'SH'
cfg=/data/.openmausbot/config.json
key=$(node -e 'const fs=require("fs");let c={};try{c=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{};process.stdout.write((c.anthropic&&c.anthropic.key)||"")' "$cfg" 2>/dev/null || true)
url=$(node -e 'const fs=require("fs");let c={};try{c=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{};process.stdout.write((c.anthropic&&c.anthropic.url)||"")' "$cfg" 2>/dev/null || true)
[ -n "$key" ] && export ANTHROPIC_API_KEY="$key"
[ -n "$url" ] && export ANTHROPIC_BASE_URL="$url"
export CLAUDE_CONFIG_DIR=/data/.claude
cd /data
timeout -k 5 "$PROBE_TIMEOUT" "$CLAUDE_BIN" -p "Reply with exactly: OK" --max-turns 1 > /tmp/omb-claude-probe.txt 2>&1
rc=$?
cat /tmp/omb-claude-probe.txt
rm -f /tmp/omb-claude-probe.txt
exit $rc
SH
}

probe_endpoint() { # slug id cli configDir → 用终结点自己的环境跑一次最小请求；stdout 是 CLI 输出
  local slug="$1" id="$2" cli="$3" dir="$4"
  timeout "$((probe_timeout + 15))" docker exec -i -u maus -e "CLAUDE_BIN=$cli" -e "PROBE_TIMEOUT=$probe_timeout" -e "EP_ID=$id" -e "EP_DIR=$dir" \
    "omb-$slug" sh -s <<'SH'
cfg=/data/.openmausbot/config.json
get() {
  node -e 'const fs=require("fs");let c={};try{c=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{};const e=(c.instances||{})[process.argv[2]]||{};const env=e.environment||{};process.stdout.write(env[process.argv[3]]||"")' "$cfg" "$EP_ID" "$1" 2>/dev/null || true
}
base="$(get ANTHROPIC_BASE_URL)"
key="$(get ANTHROPIC_API_KEY)"
token="$(get ANTHROPIC_AUTH_TOKEN)"
model="$(get ANTHROPIC_MODEL)"
[ -n "$base" ] && export ANTHROPIC_BASE_URL="$base"
[ -n "$key" ] && export ANTHROPIC_API_KEY="$key"
[ -n "$token" ] && export ANTHROPIC_AUTH_TOKEN="$token"
[ -n "$model" ] && export ANTHROPIC_MODEL="$model"
export CLAUDE_CONFIG_DIR="$EP_DIR"
mkdir -p "$CLAUDE_CONFIG_DIR"
cd /data
if [ -n "$model" ]; then set -- --model "$model"; else set --; fi
timeout -k 5 "$PROBE_TIMEOUT" "$CLAUDE_BIN" -p "Reply with exactly: OK" --max-turns 1 "$@" > /tmp/omb-claude-probe.txt 2>&1
rc=$?
cat /tmp/omb-claude-probe.txt
rm -f /tmp/omb-claude-probe.txt
exit $rc
SH
}

# 实测通过的摘要：取输出的最后一个非空行（模型的回复），这样 Claude Code 的提示行（stderr）不会挡在前面。
last_line() {
  printf '%s' "$1" | grep -v '^[[:space:]]*$' | tail -n 1 | cut -c1-120
}

say "== Claude Code 检查 =="
for slug in "${slugs[@]}"; do
  [[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
  [[ -n "$(workspace_field "$slug" slug || true)" ]] || die "注册表里没有工作区 $slug（./list.sh）"
  say ""
  say "-- $slug（$(workspace_field "$slug" status)）"

  if ! container_running "omb-$slug"; then
    warn "容器没在运行；先 sudo ./resume.sh $slug"
    fail=1
    continue
  fi

  IFS=$'\t' read -r cli key_state base settings_state token_state < <(read_state "$slug")
  mapfile -t endpoint_rows < <(read_endpoints "$slug")

  version="$(docker exec -u maus "omb-$slug" sh -lc "$cli --version 2>/dev/null" 2>/dev/null | head -n1 || true)"
  if [[ -n "$version" ]]; then
    ok "CLI      $cli（$version）"
  else
    warn "CLI      未安装或不可执行：$cli（先 sudo ./claude/install.sh $slug）"
    fail=1
  fi

  if [[ "$key_state" == "key" ]]; then
    extra=""
    [[ "$base" != "-" && -n "$base" ]] && extra="，base URL $base"
    ok "认证     ANTHROPIC_API_KEY（config.json anthropic.key$extra）"
  elif [[ "$token_state" == "token" ]]; then
    ok "认证     CLAUDE_CODE_OAUTH_TOKEN（Claude 订阅，settings.json）"
  else
    auth="$(docker exec -u maus "omb-$slug" sh -lc "CLAUDE_CONFIG_DIR=/data/.claude '$cli' auth status 2>/dev/null" 2>/dev/null || true)"
    logged="$(printf '%s' "$auth" | python3 -c 'import json,sys
raw = sys.stdin.read().strip()
try:
    data = json.loads(raw)
except Exception:
    print("unknown"); raise SystemExit
method = data.get("authMethod") or "none"
print(("signed-in " if data.get("loggedIn") else "signed-out ") + str(method))' 2>/dev/null || echo unknown)"
    case "$logged" in
      signed-in*) ok "认证     Claude Code 自带登录：$logged" ;;
      signed-out*)
        if (( ${#endpoint_rows[@]} > 0 )); then
          say "认证     默认 Claude 账号未登录（页面上的「Claude 未登录」指它；用下面的自定义终结点不受影响）"
        else
          warn "认证     未配置：用 sudo ./claude/configure.sh $slug --api-key-file <文件>，或在工作区 UI 里 Settings → AI → Claude 登录"
        fi ;;
      *) warn "认证     读不出来；用 ./claude/configure.sh 配置后重试" ;;
    esac
  fi

  if [[ "$settings_state" == "settings" ]]; then
    ok "设置     $FLEET_DATA_ROOT/$slug/.claude/settings.json（自动更新/遥测已按模板关闭）"
  else
    say "设置     还没有 settings.json（sudo ./claude/configure.sh $slug ... 会写入模板）"
  fi

  if (( ${#endpoint_rows[@]} == 0 )); then
    say "终结点   没有自定义终结点（需要时：sudo ./claude/configure.sh $slug --endpoint URL --api-key-file F --model M）"
  fi
  for row in "${endpoint_rows[@]}"; do
    [[ -n "$row" ]] || continue
    IFS=$'\t' read -r ep_id ep_name ep_cli ep_dir ep_url ep_models ep_token <<< "$row"
    if [[ "$ep_token" == "token" ]]; then
      ok "终结点   $ep_id（$ep_name）→ $ep_url"
    else
      warn "终结点   $ep_id（$ep_name）→ $ep_url：没有 token"
      fail=1
    fi
    say "         模型 $ep_models；CLI $ep_cli"
    if (( live == 1 )); then
      if [[ -z "$version" ]]; then
        warn "         跳过实测：CLI 不可用"
        fail=1
        continue
      fi
      say "         实测：发送最小请求（最多 ${probe_timeout}s）…"
      rc=0
      out="$(probe_endpoint "$slug" "$ep_id" "$ep_cli" "$ep_dir")" || rc=$?
      tail_out="$(printf '%s' "$out" | tail -n 3)"
      if [[ -n "$out" && "$rc" -eq 0 && "$out" != *"Invalid API key"* && "$out" != *"not logged in"* && "$out" != *"Please run /login"* ]]; then
        ok "         实测通过：$(last_line "$out")"
      else
        warn "         实测失败（rc=$rc）：$(printf '%s' "$tail_out" | tr '\n' ' ' | cut -c1-200)"
        fail=1
      fi
    fi
  done

  if (( live == 1 )); then
    if [[ -z "$version" ]]; then
      warn "跳过实测：CLI 不可用"
      fail=1
      continue
    fi
    say "实测     默认 Claude 实例：发送最小请求（最多 ${probe_timeout}s）…"
    rc=0
    out="$(probe "$slug" "$cli")" || rc=$?
    tail_out="$(printf '%s' "$out" | tail -n 3)"
    if [[ -n "$out" && "$rc" -eq 0 && "$out" != *"Invalid API key"* && "$out" != *"not logged in"* && "$out" != *"Please run /login"* ]]; then
      ok "实测通过：$(last_line "$out")"
    else
      warn "实测失败（rc=$rc）：$(printf '%s' "$tail_out" | tr '\n' ' ' | cut -c1-200)"
      if (( ${#endpoint_rows[@]} == 0 )); then
        fail=1
      else
        say "         （默认 Claude 实例本来就没配凭据；有自定义终结点时不计入失败）"
      fi
    fi
  fi
done

say ""
if (( fail == 0 )); then
  ok "全部检查通过。"
else
  warn "有项目需要处理（见上面的 ✗/!）。"
  exit 1
fi
