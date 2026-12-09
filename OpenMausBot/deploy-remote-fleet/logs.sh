#!/usr/bin/env bash
# 查看某个工作区的容器日志。
# 用法：sudo ./logs.sh <slug> [-f] [-n 行数]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

if [[ $# -lt 1 ]]; then
  die "用法：sudo ./logs.sh <slug> [-f] [-n 200]"
fi
slug="$1"
shift
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
lines=200
follow=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -f|--follow) follow=(-f); shift ;;
    -n) lines="$2"; shift 2 ;;
    *) die "未知参数：$1" ;;
  esac
done
container_exists "omb-$slug" || die "容器 omb-$slug 不存在（./list.sh）"
exec docker logs --tail "$lines" "${follow[@]}" "omb-$slug"