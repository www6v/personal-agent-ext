#!/usr/bin/env bash
# 升级 OpenMausBot 镜像，并重建所有运行中的工作区（数据不动）。
# 用法：sudo ./upgrade.sh [--dry-run]
#
# 按 .env 的 FLEET_BUILD_MODE 刷新镜像：pull 重新拉取；npm/source 重新构建。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      say "将执行："
      say "  刷新镜像（模式 $(fleet_build_mode)）：$FLEET_IMAGE"
      while IFS= read -r slug; do
        [[ -n "$slug" ]] || continue
        [[ "$(workspace_field "$slug" status)" == "running" ]] && say "  重建 omb-$slug"
      done < <(workspace_slugs)
      exit 0 ;;
    -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

docker_ready || die "Docker 守护进程不可用"
say "== 1/2 刷新镜像（模式 $(fleet_build_mode)）=="
build_image
docker image inspect "$FLEET_IMAGE" >/dev/null 2>&1 || die "镜像不可用：$FLEET_IMAGE"
ok "镜像：$FLEET_IMAGE"

say ""
say "== 2/2 重建运行中的工作区 =="
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  [[ "$(workspace_field "$slug" status)" == "running" ]] || continue
  host="$(workspace_field "$slug" host)"
  say "  重建 omb-$slug …"
  workspace_up "$slug"
  if wait_health "$slug" 180; then
    ok "$slug 已在新镜像上运行"
  else
    warn "$slug 未健康：docker logs --tail 60 omb-$slug"
    continue
  fi
  if wait_https "$host" 60; then
    ok "https://$host 正常"
  else
    warn "https://$host 未应答"
  fi
done < <(workspace_slugs)
ok "升级完成。"