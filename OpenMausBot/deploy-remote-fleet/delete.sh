#!/usr/bin/env bash
# 删除工作区。默认连同容器、数据目录、站点与注册记录一起删除，必须加 --yes。
# 用法：sudo ./delete.sh <slug> --yes
#       sudo ./delete.sh <slug> --yes --keep-data   # 只退役：保留数据目录与登记（retained）
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

[[ $# -ge 1 ]] || die "用法：sudo ./delete.sh <slug> --yes [--keep-data]"
slug="$1"
shift
has_yes=0
keep_data=0
for arg in "$@"; do
  case "$arg" in
    --yes) has_yes=1 ;;
    --keep-data) keep_data=1 ;;
    *) die "未知参数：$arg" ;;
  esac
done
if (( has_yes == 0 )); then
  warn "删除是不可逆的（除非加 --keep-data）。确认后请加 --yes。"
  die "已拒绝：sudo ./delete.sh $slug --yes"
fi
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
registry_exists || die "还没有 fleet 注册表（先 ./deploy.sh）"
[[ -n "$(workspace_field "$slug" slug || true)" ]] || die "注册表里没有工作区 $slug（./list.sh）"

say "== 删除 $slug =="
if container_exists "omb-$slug"; then
  docker rm -f "omb-$slug" >/dev/null
  ok "容器已删除"
fi
rm -f "$FLEET_CADDY_SITES/$slug.caddy"
if container_running "$CADDY_CONTAINER"; then
  caddy_reload
  ok "站点已撤销"
fi
rm -f "$FLEET_INSTANCES/$slug.env"

if (( keep_data == 1 )); then
  registry set-status "$slug" retained
  warn "已退役：数据 $FLEET_DATA_ROOT/$slug 与登记保留（status=retained），站点停用。"
  warn "彻底删除请再运行：sudo ./delete.sh $slug --yes"
else
  rm -rf "$FLEET_DATA_ROOT/$slug" "$FLEET_EDGE_ROOT/$slug"
  registry delete "$slug"
  ok "数据目录、socket 目录与注册记录已删除"
fi