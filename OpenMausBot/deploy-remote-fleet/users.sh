#!/usr/bin/env bash
# 管理工作区的登录名单（config.json 的 signIn.admins / members，立即生效）。
# 用法：sudo ./users.sh <slug> list
#       sudo ./users.sh <slug> add <email> [--chat-only]
#       sudo ./users.sh <slug> remove <email>
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

usage() {
  cat >&2 <<'USAGE'
用法：
  sudo ./users.sh <slug> list
  sudo ./users.sh <slug> add <email> [--chat-only]   允许该邮箱登录（--chat-only：只聊天和审批）
  sudo ./users.sh <slug> remove <email>               移除该邮箱
USAGE
}
[[ $# -ge 2 ]] || { usage; exit 2; }
slug="$1"; action="$2"; shift 2
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
registry_exists || die "还没有 fleet 注册表（先 ./deploy.sh）"
[[ -n "$(workspace_field "$slug" slug || true)" ]] || die "注册表里没有工作区 $slug（./list.sh）"
container_running "omb-$slug" || die "容器 omb-$slug 未运行（先 sudo ./resume.sh $slug）"

case "$action" in
  list)
    docker exec -u maus "omb-$slug" openmausbot access list
    ;;
  add|remove)
    [[ $# -ge 1 ]] || { usage; exit 2; }
    email="$1"; shift
    extra=()
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --chat-only) extra+=(--chat-only); shift ;;
        *) die "未知参数：$1" ;;
      esac
    done
    if [[ "$email" != @* ]] && [[ ! "$email" =~ ^[^@[:space:]]+@[^@[:space:]]+$ ]]; then
      die "邮箱不合法：$email"
    fi
    docker exec -u maus "omb-$slug" openmausbot access "$action" "$email" ${extra[@]+"${extra[@]}"}
    ;;
  *) usage; exit 2 ;;
esac