#!/usr/bin/env bash
# 管理“登录用户”（谁能用邮箱登录工作区）。可以作用于一个、几个或全部工作区。
#
# 用法：
#   sudo ./multi-tenant/add-user.sh add <email> [--chat-only] [--tenant slug ...]
#   sudo ./multi-tenant/add-user.sh remove <email> [--tenant slug ...]
#   sudo ./multi-tenant/add-user.sh list [--tenant slug ...]
#
# 不带 --tenant 时作用于所有工作区；容器没在运行的会跳过并提示。
# 名单在 <数据目录>/.openmausbot/config.json 的 signIn.admins / signIn.members，
# 改完立即生效，不用重启。默认加为管理员（全权限），--chat-only 只给聊天和审批。
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

usage() {
  sed -n '2,10p' "$0" >&2
}

[[ $# -ge 1 ]] || { usage; exit 2; }
action="$1"; shift
case "$action" in
  add|remove|list) ;;
  -h|--help) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac

email=""
chat_only=0
slugs=()
if [[ "$action" != "list" ]]; then
  [[ $# -ge 1 ]] || { usage; exit 2; }
  email="$1"; shift
  if [[ "$email" != @* ]] && [[ ! "$email" =~ ^[^@[:space:]]+@[^@[:space:]]+$ ]]; then
    die "邮箱不合法：$email"
  fi
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --chat-only) chat_only=1; shift ;;
    --tenant) shift; while [[ $# -gt 0 && "$1" != --* ]]; do slugs+=("$1"); shift; done ;;
    *) die "未知参数：$1" ;;
  esac
done

registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
if (( ${#slugs[@]} == 0 )); then
  mapfile -t slugs < <(workspace_slugs)
fi
[[ ${#slugs[@]} -gt 0 ]] || die "注册表里没有工作区。"

fail=0
for slug in "${slugs[@]}"; do
  [[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
  [[ -n "$(workspace_field "$slug" slug || true)" ]] || die "注册表里没有工作区 $slug（./list.sh）"
  say "== $slug =="
  if ! container_running "omb-$slug"; then
    warn "$slug 的容器没在运行（先 sudo ./resume.sh $slug），跳过"
    fail=1
    continue
  fi
  case "$action" in
    list)
      docker exec -u maus "omb-$slug" openmausbot access list
      ;;
    add)
      if (( chat_only == 1 )); then
        docker exec -u maus "omb-$slug" openmausbot access add "$email" --chat-only
      else
        docker exec -u maus "omb-$slug" openmausbot access add "$email"
      fi
      ;;
    remove)
      docker exec -u maus "omb-$slug" openmausbot access remove "$email"
      ;;
  esac
done

if (( fail == 0 )); then
  ok "完成。"
else
  warn "有工作区被跳过（见上面的 !）。"
  exit 1
fi