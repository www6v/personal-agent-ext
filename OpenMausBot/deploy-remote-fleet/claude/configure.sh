#!/usr/bin/env bash
# 配置工作区里的 Claude Code，让 OpenMausBot 能直接用它：
#   1) 认证写进 OpenMausBot 的 config.json（anthropic.key / anthropic.url）——
#      应用会把它们注入每个 Claude 实例的 ANTHROPIC_API_KEY / ANTHROPIC_BASE_URL；
#   2) 把 Claude Code 的设置模板（claude/settings.json）合并进工作区的
#      <数据目录>/.claude/settings.json（关闭自动更新/遥测等）；
#   3) 重启工作区，让配置立即生效。
#
# 用法：
#   sudo ./claude/configure.sh <slug|--all> --api-key-file ./anthropic.key [--base-url URL]
#   sudo ./claude/configure.sh <slug|--all> --api-key sk-ant-...        # 会留在 shell 历史，慎用
#   sudo ./claude/configure.sh <slug|--all> --oauth-token-file ./tok    # Claude 订阅的 setup-token
#   sudo ./claude/configure.sh <slug|--all> --clear                     # 清掉密钥/令牌
#   sudo ./claude/configure.sh <slug|--all> --endpoint URL --api-key-file F --model M
#        [--fast-model M2] [--name NAME] [--id ID]                      # 自定义终结点（第三方 Claude API）
#   sudo ./claude/configure.sh <slug|--all> --remove-endpoint ID        # 删除一个自定义终结点
# 选项：--no-restart（只改文件）  --no-settings（不合并 settings.json）
#
# 认证二选一：API key（按量计费）或 Claude 订阅的 OAuth token。
# 订阅登录还有更省事的方式：在浏览器里打开工作区 → Settings → AI → Claude → Sign in，
# 登录态存在 <数据目录>/.claude，同样持久。
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

TEMPLATE="$DEPLOY_DIR/claude/settings.json"

usage() {
  sed -n '2,20p' "$0" >&2
}

api_key=""
key_file=""
base_url=""
oauth_token=""
token_file=""
endpoint_url=""
ep_model=""
ep_fast=""
ep_name=""
ep_id=""
remove_endpoint=""
clear=0
no_restart=0
no_settings=0
want_all=0
slugs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --api-key) api_key="${2:?--api-key 需要值}"; shift 2 ;;
    --api-key-file) key_file="${2:?--api-key-file 需要文件}"; shift 2 ;;
    --base-url) base_url="${2:?--base-url 需要 URL}"; shift 2 ;;
    --oauth-token) oauth_token="${2:?--oauth-token 需要值}"; shift 2 ;;
    --oauth-token-file) token_file="${2:?--oauth-token-file 需要文件}"; shift 2 ;;
    --endpoint) endpoint_url="${2:?--endpoint 需要 URL}"; shift 2 ;;
    --model) ep_model="${2:?--model 需要模型 id}"; shift 2 ;;
    --fast-model) ep_fast="${2:?--fast-model 需要模型 id}"; shift 2 ;;
    --name) ep_name="${2:?--name 需要名称}"; shift 2 ;;
    --id) ep_id="${2:?--id 需要实例 id}"; shift 2 ;;
    --remove-endpoint) remove_endpoint="${2:?--remove-endpoint 需要实例 id}"; shift 2 ;;
    --clear) clear=1; shift ;;
    --no-restart) no_restart=1; shift ;;
    --no-token|--no-settings) no_settings=1; shift ;;
    --all) want_all=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "未知参数：$1" ;;
    *) slugs+=("$1"); shift ;;
  esac
done

read_secret() { # 文件 → 单个值；兼容 "ANTHROPIC_API_KEY=..." 这样的 .env 风格行
  local f="$1"
  [[ -f "$f" ]] || die "找不到文件：$f"
  local v
  v="$(tr -d '\r' < "$f" | awk 'NF{print; exit}')"
  v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
  if [[ "$v" =~ ^[A-Z_][A-Z0-9_]*= ]]; then
    v="${v#*=}"
    v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
  fi
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  [[ -n "$v" ]] || die "文件里没有内容：$f"
  printf '%s' "$v"
}

[[ -n "$key_file" ]] && api_key="$(read_secret "$key_file")"
[[ -n "$token_file" ]] && oauth_token="$(read_secret "$token_file")"

modes=0
[[ -n "$api_key" && -z "$endpoint_url" ]] && modes=$((modes + 1))
[[ -n "$oauth_token" ]] && modes=$((modes + 1))
(( clear == 1 )) && modes=$((modes + 1))
[[ -n "$endpoint_url" ]] && modes=$((modes + 1))
[[ -n "$remove_endpoint" ]] && modes=$((modes + 1))
if (( modes != 1 )); then
  usage
  die "请且只请选择一种：--api-key/--api-key-file、--oauth-token/--oauth-token-file、--clear、--endpoint 或 --remove-endpoint"
fi
if [[ -n "$base_url" && -z "$api_key" ]]; then
  die "--base-url 只能和 API key 一起用（应用只在有 key 时注入 ANTHROPIC_BASE_URL）"
fi
if [[ -n "$api_key" ]]; then
  [[ "$api_key" =~ ^[^[:space:]]+$ ]] || die "API key 不能包含空白/换行"
fi
if [[ -n "$oauth_token" ]]; then
  [[ "$oauth_token" =~ ^[^[:space:]]+$ ]] || die "OAuth token 不能包含空白/换行"
fi
if [[ -n "$base_url" && ! "$base_url" =~ ^https?:// ]]; then
  die "base URL 必须以 http:// 或 https:// 开头"
fi
if [[ -n "$endpoint_url" ]]; then
  [[ -n "$api_key" ]] || die "--endpoint 要和 --api-key-file/--api-key 一起用（终结点的 token）"
  [[ -n "$ep_model" ]] || die "--endpoint 需要 --model <模型 id>（例如 MiniMax-M4）"
  [[ -z "$base_url" ]] || die "--endpoint 模式下不要用 --base-url"
  [[ "$endpoint_url" =~ ^https?:// ]] || die "--endpoint 必须以 http:// 或 https:// 开头"
elif [[ -n "$ep_model$ep_fast$ep_name$ep_id" ]]; then
  die "--model / --fast-model / --name / --id 只能和 --endpoint 一起用"
fi
if [[ -n "$remove_endpoint" && ! "$remove_endpoint" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]]; then
  die "终结点 id 不合法：$remove_endpoint"
fi

registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
if (( want_all == 1 )) || [[ ${#slugs[@]} -eq 0 ]]; then
  mapfile -t slugs < <(workspace_slugs)
fi
[[ ${#slugs[@]} -gt 0 ]] || die "注册表里没有工作区。"

masked() { # 只显示头尾，绝不回显完整密钥
  local v="$1"
  if (( ${#v} <= 12 )); then printf '****'; else printf '%s…%s' "${v:0:7}" "${v: -4}"; fi
}

write_config() { # slug → 输出一句人类可读的结果
  local slug="$1" data="$FLEET_DATA_ROOT/$1" cfg="$FLEET_DATA_ROOT/$1/.openmausbot/config.json" uidgid
  uidgid="$(image_uid_gid)"
  [[ -f "$cfg" ]] || die "缺少 $cfg（工作区还没初始化？）"
  python3 - "$cfg" "$data/.claude/settings.json" "$TEMPLATE" "$uidgid" \
    "$api_key" "$base_url" "$oauth_token" "$clear" "$no_settings" \
    "$endpoint_url" "$ep_model" "$ep_fast" "$ep_name" "$ep_id" "$remove_endpoint" "$data" <<'PY'
import json, os, re, sys, tempfile, uuid
from urllib.parse import urlsplit

(cfg_path, settings_path, template_path, uidgid, key, url, token, clear, no_settings,
 endpoint_url, ep_model, ep_fast, ep_name, ep_id, remove_endpoint, data_root) = sys.argv[1:17]
uid, gid = (int(x) for x in uidgid.split(":"))
clear = clear == "1"
no_settings = no_settings == "1"
MODEL_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,159}$")
INSTANCE_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")

def load(path, default):
    try:
        with open(path, encoding="utf-8") as fh:
            value = json.load(fh)
        return value if isinstance(value, dict) else default
    except FileNotFoundError:
        return default

def save(path, data, mode=0o600):
    folder = os.path.dirname(path) or "."
    os.makedirs(folder, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".tmp-")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
    os.chmod(tmp, mode)
    os.chown(tmp, uid, gid)
    os.replace(tmp, path)

def endpoint_address(raw):
    parts = urlsplit(raw.strip())
    if parts.scheme not in ("http", "https") or not parts.netloc or parts.username or parts.password or parts.query or parts.fragment:
        sys.exit("终结点 URL 不合法：只要 http(s)://主机/路径，不要带账号、? 或 #")
    return f"{parts.scheme}://{parts.netloc}{parts.path}".rstrip("/")

def is_endpoint(entry):
    if not isinstance(entry, dict) or entry.get("driver") != "claudeAgent":
        return False
    config = entry.get("config")
    return isinstance(config, dict) and isinstance(config.get("endpointModels"), list) and config.get("bedrock") is not True

cfg = load(cfg_path, None)
if cfg is None:
    sys.exit(f"config.json 读不出来：{cfg_path}")

anthropic = cfg.get("anthropic") or {}
notes = []
if clear:
    anthropic.pop("key", None)
    anthropic.pop("url", None)
    notes.append("已清除 config.json 里的 anthropic 凭据")
elif token:
    # OAuth token 与 API key 同时存在时 CLI 会按 API key 计费；订阅模式下先清掉 key。
    if anthropic.get("key"):
        anthropic.pop("key", None)
        notes.append("已移除 config.json 的 anthropic.key（订阅令牌与 API key 不共存）")
    anthropic.pop("url", None)
    notes.append("已写入 Claude 订阅 OAuth 令牌（settings.json 的 env.CLAUDE_CODE_OAUTH_TOKEN）")
elif key and not endpoint_url:
    anthropic["key"] = key
    if url:
        anthropic["url"] = url.rstrip("/")
    notes.append("已写入 config.json 的 anthropic.key" + (" / anthropic.url" if url else ""))
if anthropic:
    cfg["anthropic"] = anthropic
else:
    cfg.pop("anthropic", None)

if endpoint_url or remove_endpoint:
    instances = cfg.get("instances")
    if not isinstance(instances, dict):
        instances = {}
    if remove_endpoint:
        if not is_endpoint(instances.get(remove_endpoint)):
            sys.exit(f"没有这个自定义终结点：{remove_endpoint}")
        del instances[remove_endpoint]
        notes.append(f"已删除自定义终结点 {remove_endpoint}")
    else:
        address = endpoint_address(endpoint_url)
        if not MODEL_ID.match(ep_model):
            sys.exit(f"模型 id 不合法：{ep_model}")
        if ep_fast and not MODEL_ID.match(ep_fast):
            sys.exit(f"模型 id 不合法：{ep_fast}")
        if ep_id and not INSTANCE_ID.match(ep_id):
            sys.exit(f"实例 id 不合法：{ep_id}")
        # 同一个地址只留一个终结点：再配一次就更新它，不堆重复项。
        if ep_id:
            if is_endpoint(instances.get(ep_id)):
                target = ep_id
            elif ep_id in instances:
                sys.exit(f"{ep_id} 已被别的引擎占用，换一个 --id")
            else:
                target = ep_id
        else:
            target = next((iid for iid, entry in instances.items()
                           if is_endpoint(entry) and (entry.get("environment") or {}).get("ANTHROPIC_BASE_URL") == address), None)
            if target is None:
                target = "claude-" + str(uuid.uuid4())
        # 沿用默认 Claude 实例装好的 CLI，不带它的登录环境。
        cli = None
        for iid, entry in instances.items():
            if iid == target or not isinstance(entry, dict) or entry.get("driver") != "claudeAgent" or is_endpoint(entry):
                continue
            config = entry.get("config")
            value = config.get("cli") if isinstance(config, dict) else None
            if isinstance(value, str) and value:
                cli = value
                break
        models = list(dict.fromkeys(m for m in (ep_model, ep_fast) if m))
        environment = {"ANTHROPIC_BASE_URL": address}
        if address != "https://api.anthropic.com":
            environment["ANTHROPIC_AUTH_TOKEN"] = key
        environment["ANTHROPIC_API_KEY"] = key
        # 主模型和 opus/sonnet/haiku 都指向终结点自己的模型，CLI 的小任务用 fast-model（没给就用主模型）。
        environment["ANTHROPIC_MODEL"] = ep_model
        environment["ANTHROPIC_DEFAULT_OPUS_MODEL"] = ep_model
        environment["ANTHROPIC_DEFAULT_SONNET_MODEL"] = ep_model
        environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = ep_fast or ep_model
        if ep_fast:
            environment["ANTHROPIC_SMALL_FAST_MODEL"] = ep_fast
        existed = target in instances
        instances[target] = {
            "driver": "claudeAgent",
            "displayName": ep_name or urlsplit(address).netloc,
            "access": "custom",
            "config": {
                **({"cli": cli} if cli else {}),
                "configDir": f"/data/.openmausbot/providers/{target}",
                "requireApiKey": True,
                "endpointModels": models,
            },
            "environment": environment,
        }
        folder = os.path.join(data_root, ".openmausbot", "providers", target)
        os.makedirs(folder, mode=0o700, exist_ok=True)
        os.chown(folder, uid, gid)
        notes.append(("已更新" if existed else "已添加") + f"自定义终结点 {target}（{instances[target]['displayName']} → {address}，模型 {'、'.join(models)}）")
    cfg["instances"] = instances

save(cfg_path, cfg)

if not no_settings and not endpoint_url and not remove_endpoint:
    template = load(template_path, {})
    settings = load(settings_path, {})

    def merge(dst, src):
        for name, value in src.items():
            if name not in dst:
                dst[name] = value
            elif isinstance(dst[name], dict) and isinstance(value, dict):
                merge(dst[name], value)

    merge(settings, template)
    env = settings.get("env")
    if not isinstance(env, dict):
        env = {}
    if token:
        env["CLAUDE_CODE_OAUTH_TOKEN"] = token
    else:
        env.pop("CLAUDE_CODE_OAUTH_TOKEN", None)
    if env:
        settings["env"] = env
    elif "env" in settings and not settings["env"]:
        settings.pop("env")
    save(settings_path, settings)
    notes.append("已合并 Claude Code 设置：" + settings_path)

print("；".join(notes))
PY
}

restarted=()
for slug in "${slugs[@]}"; do
  [[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
  [[ -n "$(workspace_field "$slug" slug || true)" ]] || die "注册表里没有工作区 $slug（./list.sh）"
  [[ -d "$FLEET_DATA_ROOT/$slug/.openmausbot" ]] || die "缺少数据目录：$FLEET_DATA_ROOT/$slug/.openmausbot"

  say "== $slug =="
  note="$(write_config "$slug")"
  ok "$note"

  if ! container_running "omb-$slug"; then
    warn "$slug 的容器没在运行（状态 $(workspace_field "$slug" status)）；下次 resume 时生效。"
  elif (( no_restart == 1 )); then
    warn "$slug 未重启；配置在下次重启后生效（sudo ./resume.sh $slug）。"
  else
    say "  重启 omb-$slug 让 OpenMausBot 重新读取配置 …"
    if docker restart "omb-$slug" >/dev/null 2>&1 && wait_health "$slug" 240; then
      ok "$slug 已重启并健康"
      restarted+=("$slug")
    else
      warn "$slug 重启后未健康：sudo ./logs.sh $slug -n 60"
    fi
  fi
  say ""
done

say "配置完成。"
if [[ -n "$endpoint_url" ]]; then
  say "  认证：自定义终结点 $endpoint_url（token $(masked "$api_key")，模型 $ep_model${ep_fast:+ / $ep_fast}）"
  say "  页面：Settings → AI → 自定义终结点里会出现它；在模型选择器里选它的模型。"
elif [[ -n "$remove_endpoint" ]]; then
  say "  已删除终结点：$remove_endpoint（它的 CLI 配置目录还留在数据目录里，可手动删）"
elif [[ -n "$api_key" ]]; then
  say "  认证：ANTHROPIC_API_KEY（$(masked "$api_key")）$( [[ -n "$base_url" ]] && printf '，ANTHROPIC_BASE_URL=%s' "$base_url" )"
elif [[ -n "$oauth_token" ]]; then
  say "  认证：CLAUDE_CODE_OAUTH_TOKEN（$(masked "$oauth_token")，Claude 订阅）"
else
  say "  认证：已清除（回到未配置状态）"
fi
say "  提示：密钥只写进工作区数据目录（600），脚本不回显完整值，也不落日志。"
say "  验证：sudo ./claude/verify.sh ${slugs[*]} --live"
(( ${#restarted[@]} > 0 )) && say "  已重启：${restarted[*]}"
