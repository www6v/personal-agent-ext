#!/usr/bin/env bash
# 恢复被暂停（或启动失败）的工作区。
# 用法：sudo ./resume.sh <slug>
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

[[ $# -eq 1 ]] || die "用法：sudo ./resume.sh <slug>"
slug="$1"
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
registry_exists || die "还没有 fleet 注册表（先 ./deploy.sh）"
status="$(workspace_field "$slug" status)"
[[ -n "$status" ]] || die "注册表里没有工作区 $slug（./list.sh）"
[[ "$status" != "retained" ]] || die "工作区 $slug 已退役（retained），需要人工恢复数据后再登记"
container_running "$CADDY_CONTAINER" || die "Caddy 容器未运行：先运行 sudo ./deploy.sh"

host="$(workspace_field "$slug" host)"
say "启动 omb-$slug …"
workspace_up "$slug"
if ! wait_health "$slug" 240; then
  registry set-status "$slug" error
  warn "没有在 240 秒内健康起来；最近日志："
  docker logs --tail 60 "omb-$slug" 2>&1 || true
  die "恢复失败"
fi
registry set-status "$slug" running
write_site "$slug" running
caddy_reload
if wait_https "$host" 60; then
  ok "工作区 $slug 已恢复：https://$host"
else
  warn "容器健康，但 https://$host 暂未应答；用 ./status.sh 复查"
fi