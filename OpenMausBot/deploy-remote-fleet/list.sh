#!/usr/bin/env bash
# 列出所有工作区与容器状态。
# 用法：sudo ./list.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

if ! registry_exists; then
  warn "还没有 fleet 注册表：$FLEET_REGISTRY（先运行 sudo ./deploy.sh）"
  exit 0
fi
say "domain: $(registry domain)"
printf '%-14s %-12s %-40s %-26s\n' "SLUG" "STATUS" "HOST" "CONTAINER"
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  host="$(workspace_field "$slug" host)"
  status="$(workspace_field "$slug" status)"
  state="$(docker inspect -f '{{.State.Status}}{{if .State.Health}} / {{.State.Health.Status}}{{end}}' "omb-$slug" 2>/dev/null || echo missing)"
  printf '%-14s %-12s %-40s %-26s\n' "$slug" "$status" "$host" "$state"
done < <(workspace_slugs)