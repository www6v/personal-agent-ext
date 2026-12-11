#!/usr/bin/env bash
# 给工作区安装 Claude Code（装进工作区数据目录里的 OpenMausBot 引擎前缀，持久化、随数据目录备份）。
#
# 为什么装在这里：OpenMausBot 的 Claude 引擎通过 `claude` CLI（claudeAgent driver）工作。
# 它把引擎装在 <数据目录>/.openmausbot/tools/npm，并把 config.json 的
# instances.claude.config.cli 指过去；本脚本用同样的位置和路径安装，装完即可被 OpenMausBot 使用，
# 且不依赖镜像里有没有 claude。
#
# 用法：sudo ./claude/install.sh [slug ...] [--all] [--version 2.1.337] [--registry URL] [--force] [--no-restart]
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

PKG="@anthropic-ai/claude-code"
PREFIX="/data/.openmausbot/tools/npm"      # 容器内路径（宿主上是 <数据目录>/.openmausbot/tools/npm）
CLI_PATH="$PREFIX/bin/claude"

version=""
registry="$FLEET_NPM_REGISTRY"
force=0
want_all=0
no_restart=0
slugs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) want_all=1; shift ;;
    --version) version="${2:?--version 需要版本号}"; shift 2 ;;
    --registry) registry="${2:?--registry 需要 URL}"; shift 2 ;;
    --force) force=1; shift ;;
    --no-restart) no_restart=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    -*) die "未知参数：$1" ;;
    *) slugs+=("$1"); shift ;;
  esac
done

registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
if (( want_all == 1 )) || [[ ${#slugs[@]} -eq 0 ]]; then
  mapfile -t slugs < <(workspace_slugs)
fi
[[ ${#slugs[@]} -gt 0 ]] || die "注册表里没有工作区。"

spec="$PKG"
[[ -n "$version" ]] && spec="$PKG@$version"

# 只在缺失时补 config.json 的 instances.claude.config.cli；打印 changed / added / unchanged / custom。
patch_config() {
  local cfg="$FLEET_DATA_ROOT/$1/.openmausbot/config.json" uidgid
  uidgid="$(image_uid_gid)"
  [[ -f "$cfg" ]] || { warn "缺少 $cfg，跳过（工作区还没初始化？）"; printf 'missing'; return 0; }
  python3 - "$cfg" "$CLI_PATH" "$uidgid" <<'PY'
import json, os, sys, tempfile
path, cli, uidgid = sys.argv[1:4]
uid, gid = (int(x) for x in uidgid.split(":"))
with open(path, encoding="utf-8") as fh:
    cfg = json.load(fh)
inst = cfg.get("instances")
if inst is None:
    print("builtin")   # 没有 instances 块：内置引擎列表本来就有 claude，无需写
    sys.exit(0)
entry = inst.get("claude")
added = entry is None
if added:
    entry = inst["claude"] = {"driver": "claudeAgent", "config": {}}
if entry.get("driver") not in (None, "", "claudeAgent"):
    print("custom")    # 用户把 claude 指到了别的 driver，不动
    sys.exit(0)
if not entry.get("driver"):
    entry["driver"] = "claudeAgent"
conf = entry.setdefault("config", {})
if conf.get("cli"):
    print("unchanged")
    sys.exit(0)
conf["cli"] = cli
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
os.chmod(tmp, 0o600)
os.chown(tmp, uid, gid)
os.replace(tmp, path)
print("added" if added else "changed")
PY
}

installed=()
patched=()

for slug in "${slugs[@]}"; do
  [[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
  [[ -n "$(workspace_field "$slug" slug || true)" ]] || die "注册表里没有工作区 $slug（./list.sh）"
  if ! container_running "omb-$slug"; then
    warn "$slug 的容器没在运行（状态 $(workspace_field "$slug" status)）；先 sudo ./resume.sh $slug，跳过。"
    continue
  fi

  current="$(docker exec -u maus "omb-$slug" sh -lc "$CLI_PATH --version 2>/dev/null" 2>/dev/null | head -n1 || true)"
  if (( force == 0 )) && [[ -n "$current" ]]; then
    if [[ -z "$version" || "$current" == *"$version"* ]]; then
      ok "$slug 已有 Claude Code：$current（--force 可重装/升级）"
      state="$(patch_config "$slug")"
      case "$state" in
        changed|added) patched+=("$slug") ;;
      esac
      continue
    fi
  fi

  say ""
  say "$slug：安装 $spec（registry ${registry:-npm 默认}）…"
  npm_env=()
  [[ -n "$registry" ]] && npm_env=(--env "npm_config_registry=$registry")
  docker exec -u maus "${npm_env[@]}" "omb-$slug" sh -lc \
    "mkdir -p '$PREFIX' && npm install -g --prefix '$PREFIX' --no-audit --no-fund --loglevel=error '$spec'" \
    || die "$slug 安装失败（容器内 npm 拉包失败？可加 --registry https://registry.npmjs.org 或检查网络）"
  current="$(docker exec -u maus "omb-$slug" sh -lc "$CLI_PATH --version 2>/dev/null" 2>/dev/null | head -n1 || true)"
  [[ -n "$current" ]] || die "$slug 安装完成后 $CLI_PATH 仍不可执行（npm 可能漏装了平台包，--force 重试一次）"
  ok "$slug 已安装：$current"
  installed+=("$slug")
  state="$(patch_config "$slug")"
  case "$state" in
    changed|added) patched+=("$slug") ;;
    custom) warn "config.json 里 claude 用的不是 claudeAgent driver，保持原样。" ;;
  esac
done

# 改了 config.json 的工作区需要重启，应用才会重新读 claude 的 CLI 路径。
if (( no_restart == 1 )); then
  (( ${#patched[@]} > 0 )) && warn "config.json 已修改；记得 sudo ./resume.sh <slug> 或 docker restart omb-<slug> 让它生效。"
elif (( ${#patched[@]} > 0 )); then
  say ""
  say "重启已修改配置的工作区，让 OpenMausBot 重新加载 …"
  for slug in "${patched[@]}"; do
    if docker restart "omb-$slug" >/dev/null 2>&1 && wait_health "$slug" 240; then
      ok "$slug 已重启并健康"
    else
      warn "$slug 重启后未健康：sudo ./logs.sh $slug -n 60"
    fi
  done
fi

say ""
say "完成：安装 ${#installed[@]} 个、补配置 ${#patched[@]} 个。"
say "下一步：sudo ./claude/configure.sh <slug> --api-key-file <密钥文件>   （或订阅登录：工作区 UI → Settings → AI → Claude）"
say "验证：  sudo ./claude/verify.sh <slug> --live"