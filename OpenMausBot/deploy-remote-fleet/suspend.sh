#!/usr/bin/env bash
# 暂停工作区：停止容器，保留数据、配置与域名；Caddy 显示暂停页。
# 用法：sudo ./suspend.sh <slug>
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

[[ $# -eq 1 ]] || die "用法：sudo ./suspend.sh <slug>"
slug="$1"
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
registry_exists || die "还没有 fleet 注册表（先 ./deploy.sh）"
status="$(workspace_field "$slug" status)"
[[ -n "$status" ]] || die "注册表里没有工作区 $slug（./list.sh）"
[[ "$status" == "running" ]] || die "工作区 $slug 状态是 $status，不能暂停"

if container_running "omb-$slug"; then
  docker stop "omb-$slug" >/dev/null
fi
registry set-status "$slug" suspended
write_site "$slug" suspended
caddy_reload
ok "工作区 $slug 已暂停（数据、环境、域名都保留；sudo ./resume.sh $slug 恢复）。"